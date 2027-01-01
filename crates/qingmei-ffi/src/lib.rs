//! C-ABI dynamic library (`qingmei_ffi.dll` on Windows, `libqingmei_ffi.so` on Android)
//! exposing the QingMei Rust service layer to Flutter via 4 minimal, panic-safe C functions:
//!
//! - `qingmei_ffi_init(app_data_dir: *const c_char) -> *mut c_char`
//! - `qingmei_ffi_invoke(method: *const c_char, params_json: *const c_char) -> *mut c_char`
//! - `qingmei_ffi_take_sync_event() -> *mut c_char`
//! - `qingmei_ffi_free_string(ptr: *mut c_char)`

#![allow(clippy::result_large_err)]

use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::path::PathBuf;
use std::sync::{Arc, OnceLock, RwLock};

use qingmei_service::QingMeiService;
use qingmei_shared::ApiErrorDto;
use serde::Serialize;
use serde_json::Value;
use tokio::runtime::Runtime;
use tracing_subscriber::EnvFilter;

struct ServiceHandle {
    service: Arc<QingMeiService>,
    sync_task: tokio::task::JoinHandle<()>,
}

struct FfiHost {
    runtime: Runtime,
    handle: RwLock<Option<ServiceHandle>>,
}

static HOST: OnceLock<Result<FfiHost, String>> = OnceLock::new();

#[derive(Serialize)]
struct FfiResponse<T: Serialize> {
    ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    data: Option<T>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<ApiErrorDto>,
}

fn init_tracing_once() {
    let filter = EnvFilter::try_from_default_env().unwrap_or_else(|_| {
        EnvFilter::new("qingmei_ffi=info,qingmei_service=info,qingmei_core=info")
    });
    let _ = tracing_subscriber::fmt().with_env_filter(filter).try_init();
}

fn get_host() -> Result<&'static FfiHost, ApiErrorDto> {
    let init = HOST.get_or_init(|| {
        init_tracing_once();
        tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .thread_name("qingmei-ffi-rt")
            .build()
            .map(|runtime| FfiHost {
                runtime,
                handle: RwLock::new(None),
            })
            .map_err(|e| format!("failed to build Tokio runtime: {e}"))
    });

    init.as_ref().map_err(|msg| ApiErrorDto {
        code: "RUNTIME_INIT_ERROR".into(),
        message: msg.clone(),
        ..ApiErrorDto::default()
    })
}

fn to_c_string_ptr(json: String) -> *mut c_char {
    match CString::new(json) {
        Ok(cs) => cs.into_raw(),
        Err(_) => {
            let fallback = r#"{"ok":false,"error":{"code":"FFI_NUL_ERROR","message":"response contained interior NUL byte","sessionExpired":false,"riskControlRequired":false}}"#;
            CString::new(fallback).expect("valid fallback").into_raw()
        }
    }
}

fn ok_ptr<T: Serialize>(data: T) -> *mut c_char {
    let resp = FfiResponse {
        ok: true,
        data: Some(data),
        error: None,
    };
    let json = serde_json::to_string(&resp).unwrap_or_else(|e| {
        format!(
            r#"{{"ok":false,"error":{{"code":"SERIALIZATION_ERROR","message":{},"sessionExpired":false,"riskControlRequired":false}}}}"#,
            serde_json::to_string(&e.to_string())
                .unwrap_or_else(|_| "\"serialization error\"".into())
        )
    });
    to_c_string_ptr(json)
}

fn err_ptr(error: ApiErrorDto) -> *mut c_char {
    let resp = FfiResponse::<Value> {
        ok: false,
        data: None,
        error: Some(error),
    };
    let json = serde_json::to_string(&resp).unwrap_or_else(|_| {
        r#"{"ok":false,"error":{"code":"INTERNAL_ERROR","message":"failed to encode error","sessionExpired":false,"riskControlRequired":false}}"#.to_owned()
    });
    to_c_string_ptr(json)
}

unsafe fn read_c_str(ptr: *const c_char, field: &str) -> Result<String, ApiErrorDto> {
    if ptr.is_null() {
        return Err(ApiErrorDto {
            code: "INVALID_FFI_ARGUMENT".into(),
            message: format!("null pointer passed for `{field}`"),
            ..ApiErrorDto::default()
        });
    }
    CStr::from_ptr(ptr)
        .to_str()
        .map(str::to_owned)
        .map_err(|e| ApiErrorDto {
            code: "INVALID_UTF8".into(),
            message: format!("invalid UTF-8 in `{field}`: {e}"),
            ..ApiErrorDto::default()
        })
}

/// Initializes (or re-initializes) the QingMei Rust service using `app_data_dir`.
///
/// Returns a heap-allocated JSON envelope (`{"ok":true,"data":{"initialized":true}}` or error).
/// Caller MUST free the returned pointer with [`qingmei_ffi_free_string`].
///
/// # Safety
/// `app_data_dir` must be a valid NUL-terminated UTF-8 C string.
#[no_mangle]
pub unsafe extern "C" fn qingmei_ffi_init(app_data_dir: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        let dir_str = match read_c_str(app_data_dir, "app_data_dir") {
            Ok(s) => s,
            Err(e) => return err_ptr(e),
        };
        let trimmed_dir = dir_str.trim();
        if trimmed_dir.is_empty() {
            return err_ptr(ApiErrorDto {
                code: "INVALID_FFI_ARGUMENT".into(),
                message: "empty `app_data_dir` passed to qingmei_ffi_init".into(),
                ..ApiErrorDto::default()
            });
        }

        let host = match get_host() {
            Ok(h) => h,
            Err(e) => return err_ptr(e),
        };

        let service = match QingMeiService::initialize(PathBuf::from(trimmed_dir)) {
            Ok(s) => Arc::new(s),
            Err(e) => return err_ptr(ApiErrorDto::from(e)),
        };

        match host.handle.write() {
            Ok(mut guard) => {
                if let Some(prev) = guard.take() {
                    prev.sync_task.abort();
                }
                let sync_task = {
                    let _enter = host.runtime.enter();
                    service.spawn_background_sync()
                };
                *guard = Some(ServiceHandle { service, sync_task });
            }
            Err(e) => {
                return err_ptr(ApiErrorDto {
                    code: "LOCK_POISONED".into(),
                    message: format!("service lock poisoned: {e}"),
                    ..ApiErrorDto::default()
                });
            }
        }

        ok_ptr(serde_json::json!({
            "initialized": true,
            "methodCount": qingmei_service::SUPPORTED_METHODS.len(),
        }))
    });

    match result {
        Ok(ptr) => ptr,
        Err(_) => err_ptr(ApiErrorDto {
            code: "FFI_PANIC".into(),
            message: "Rust panicked inside qingmei_ffi_init".into(),
            ..ApiErrorDto::default()
        }),
    }
}

/// Invokes any of the 125 QingMei business methods synchronously on the internal Tokio runtime.
///
/// Designed to be called from a dedicated Dart background Isolate so Flutter's UI thread never blocks.
/// Caller MUST free the returned pointer with [`qingmei_ffi_free_string`].
///
/// # Safety
/// `method` and `params_json` must be valid NUL-terminated UTF-8 C strings (`params_json` may be null for `{}`).
#[no_mangle]
pub unsafe extern "C" fn qingmei_ffi_invoke(
    method: *const c_char,
    params_json: *const c_char,
) -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        let method_str = match read_c_str(method, "method") {
            Ok(s) => s,
            Err(e) => return err_ptr(e),
        };
        let params_str = if params_json.is_null() {
            "{}".to_owned()
        } else {
            match read_c_str(params_json, "params_json") {
                Ok(s) => s,
                Err(e) => return err_ptr(e),
            }
        };

        let host = match get_host() {
            Ok(h) => h,
            Err(e) => return err_ptr(e),
        };

        let service = match host.handle.read() {
            Ok(guard) => match guard.as_ref() {
                Some(handle) => Arc::clone(&handle.service),
                None => {
                    return err_ptr(ApiErrorDto {
                        code: "NOT_INITIALIZED".into(),
                        message: "qingmei_ffi_init must be called before qingmei_ffi_invoke".into(),
                        ..ApiErrorDto::default()
                    });
                }
            },
            Err(e) => {
                return err_ptr(ApiErrorDto {
                    code: "LOCK_POISONED".into(),
                    message: format!("service lock poisoned: {e}"),
                    ..ApiErrorDto::default()
                });
            }
        };

        match host
            .runtime
            .block_on(service.dispatch_json(&method_str, &params_str))
        {
            Ok(value) => ok_ptr(value),
            Err(err) => err_ptr(err),
        }
    });

    match result {
        Ok(ptr) => ptr,
        Err(_) => err_ptr(ApiErrorDto {
            code: "FFI_PANIC".into(),
            message: "Rust panicked inside qingmei_ffi_invoke".into(),
            ..ApiErrorDto::default()
        }),
    }
}

/// Polls the next queued `SyncQueueSummary` JSON event emitted by offline saves or background sync.
///
/// Returns `NULL` if no event is currently queued. When non-NULL, caller MUST free with
/// [`qingmei_ffi_free_string`].
///
/// # Safety
/// Safe to call from any thread after [`qingmei_ffi_init`].
#[no_mangle]
pub unsafe extern "C" fn qingmei_ffi_take_sync_event() -> *mut c_char {
    let result = std::panic::catch_unwind(|| {
        let Some(Ok(host)) = HOST.get() else {
            return std::ptr::null_mut();
        };
        let Ok(guard) = host.handle.read() else {
            return std::ptr::null_mut();
        };
        let Some(handle) = guard.as_ref() else {
            return std::ptr::null_mut();
        };
        match handle.service.take_sync_event() {
            Some(summary) => match serde_json::to_string(&summary) {
                Ok(json) => CString::new(json)
                    .map(CString::into_raw)
                    .unwrap_or(std::ptr::null_mut()),
                Err(_) => std::ptr::null_mut(),
            },
            None => std::ptr::null_mut(),
        }
    });

    result.unwrap_or(std::ptr::null_mut())
}

/// Frees a C string previously returned by `qingmei_ffi_*`.
///
/// # Safety
/// `ptr` must either be NULL or a pointer previously returned by this library and not yet freed.
#[no_mangle]
pub unsafe extern "C" fn qingmei_ffi_free_string(ptr: *mut c_char) {
    if ptr.is_null() {
        return;
    }
    let _ = std::panic::catch_unwind(|| {
        let _ = CString::from_raw(ptr);
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use qingmei_shared::{ClientPreferences, UiThemeMode};

    fn take_and_free(ptr: *mut c_char) -> String {
        assert!(!ptr.is_null());
        unsafe {
            let s = CStr::from_ptr(ptr)
                .to_str()
                .expect("utf8")
                .to_owned();
            qingmei_ffi_free_string(ptr);
            s
        }
    }

    #[test]
    fn c_abi_rejects_empty_and_null_data_dir_with_invalid_ffi_argument() {
        let null_raw = unsafe { take_and_free(qingmei_ffi_init(std::ptr::null())) };
        let null_val: Value = serde_json::from_str(&null_raw).unwrap();
        assert_eq!(null_val["ok"], false);
        assert_eq!(null_val["error"]["code"], "INVALID_FFI_ARGUMENT");

        let empty_c = CString::new("   ").unwrap();
        let empty_raw = unsafe { take_and_free(qingmei_ffi_init(empty_c.as_ptr())) };
        let empty_val: Value = serde_json::from_str(&empty_raw).unwrap();
        assert_eq!(empty_val["ok"], false);
        assert_eq!(empty_val["error"]["code"], "INVALID_FFI_ARGUMENT");
    }

    #[test]
    fn c_abi_init_invoke_prefs_and_sync_event_roundtrip() {
        let dir = tempfile::tempdir().expect("tempdir");
        let dir_c = CString::new(dir.path().to_string_lossy().as_ref()).unwrap();

        let init_raw = unsafe { take_and_free(qingmei_ffi_init(dir_c.as_ptr())) };
        let init_val: Value = serde_json::from_str(&init_raw).unwrap();
        assert_eq!(init_val["ok"], true);
        assert_eq!(
            init_val["data"]["methodCount"],
            qingmei_service::SUPPORTED_METHODS.len()
        );

        let method_get = CString::new("prefs_get").unwrap();
        let empty = CString::new("{}").unwrap();
        let get_raw =
            unsafe { take_and_free(qingmei_ffi_invoke(method_get.as_ptr(), empty.as_ptr())) };
        let get_val: Value = serde_json::from_str(&get_raw).unwrap();
        assert_eq!(get_val["ok"], true);
        let mut prefs: ClientPreferences = serde_json::from_value(get_val["data"].clone()).unwrap();
        assert_eq!(prefs.ui_theme_mode, UiThemeMode::System);

        prefs.ui_theme_mode = UiThemeMode::Light;
        prefs.sidebar_collapsed = true;
        let method_save = CString::new("prefs_save").unwrap();
        let save_params =
            CString::new(serde_json::json!({ "prefs": prefs }).to_string()).unwrap();
        let save_raw = unsafe {
            take_and_free(qingmei_ffi_invoke(
                method_save.as_ptr(),
                save_params.as_ptr(),
            ))
        };
        let save_val: Value = serde_json::from_str(&save_raw).unwrap();
        assert_eq!(save_val["ok"], true);

        let reload_raw =
            unsafe { take_and_free(qingmei_ffi_invoke(method_get.as_ptr(), empty.as_ptr())) };
        let reload_val: Value = serde_json::from_str(&reload_raw).unwrap();
        let reloaded: ClientPreferences =
            serde_json::from_value(reload_val["data"].clone()).unwrap();
        assert_eq!(reloaded.ui_theme_mode, UiThemeMode::Light);
        assert!(reloaded.sidebar_collapsed);

        // Re-initializing replaces the combined ServiceHandle atomically.
        let reinit_raw = unsafe { take_and_free(qingmei_ffi_init(dir_c.as_ptr())) };
        let reinit_val: Value = serde_json::from_str(&reinit_raw).unwrap();
        assert_eq!(reinit_val["ok"], true);

        // Unknown method returns structured error envelope
        let bad_method = CString::new("invalid_cmd").unwrap();
        let bad_raw =
            unsafe { take_and_free(qingmei_ffi_invoke(bad_method.as_ptr(), empty.as_ptr())) };
        let bad_val: Value = serde_json::from_str(&bad_raw).unwrap();
        assert_eq!(bad_val["ok"], false);
        assert_eq!(bad_val["error"]["code"], "UNKNOWN_METHOD");

        // No sync event initially -> NULL
        let ev = unsafe { qingmei_ffi_take_sync_event() };
        assert!(ev.is_null());
    }
}
