//! Async HTTP client (`reqwest` + `rustls-tls`), `ApiEnvelope<T>`, session stores,
//! automatic platform headers, and dynamic `accept-s` signing session lifecycle.

use std::path::PathBuf;
use std::sync::{Arc, RwLock};
use std::time::Duration;

use chrono::Utc;
use reqwest::header::{HeaderMap, HeaderName, HeaderValue, CONTENT_TYPE};
use reqwest::Method;
use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use serde_json::Value;
use tokio::sync::Mutex;
use qingmei_shared::{AuthSessionInfo, BusinessType};

use crate::api::{
    courses::CoursesApi, exercise::ExerciseApi, laws_recite::LawsReciteApi,
    personal_bank::PersonalBankApi, question_bank::QuestionBankApi, quiz_news::QuizNewsApi,
    session::SessionApi, study_center::StudyCenterApi,
};
use crate::error::{QingMeiError, QingMeiResult};
use crate::signer::{
    canonicalize_query_pairs, generate_device_id, should_sign_path, sign_request, SigningSession,
};

pub const MAIN_API_BASE: &str = "https://www.zhumavip.com/java-api";
pub const CDN_API_BASE: &str = "https://online-web-api-cdn.zhumavip.com";

pub const HEADER_APPNAME: &str = "zhuma";
pub const HEADER_CHANNEL: &str = "zhumaWeb";
pub const HEADER_CLIENTTYPE: &str = "web";
pub const HEADER_OS: &str = "web";

/// Target backend host for an API request.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ApiHost {
    Main,
    Cdn,
}

impl ApiHost {
    pub const fn base_url(self) -> &'static str {
        match self {
            Self::Main => MAIN_API_BASE,
            Self::Cdn => CDN_API_BASE,
        }
    }
}

/// Persisted session credentials managed by [`SessionStore`].
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SessionCredentials {
    pub mtoken: String,
    pub stoken: String,
    pub x_sld: String,
    pub business_type: BusinessType,
    pub user_id: Option<String>,
    pub nickname: Option<String>,
    pub avatar_url: Option<String>,
    pub masked_phone: Option<String>,
}

impl SessionCredentials {
    pub fn to_public_info(&self) -> AuthSessionInfo {
        AuthSessionInfo {
            is_authenticated: !self.mtoken.is_empty(),
            user_id: self.user_id.clone(),
            nickname: self.nickname.clone(),
            avatar_url: self.avatar_url.clone(),
            masked_phone: self.masked_phone.clone(),
            business_type: self.business_type,
            device_id: Some(self.x_sld.clone()),
        }
    }
}

/// Abstraction for secure credential persistence (Memory, File, Windows Keyring, Android SecureStore).
pub trait SessionStore: Send + Sync {
    fn load(&self) -> QingMeiResult<Option<SessionCredentials>>;
    fn save(&self, creds: &SessionCredentials) -> QingMeiResult<()>;
    fn clear(&self) -> QingMeiResult<()>;
}

/// In-memory session store for tests and ephemeral sessions.
#[derive(Debug, Default)]
pub struct MemorySessionStore {
    inner: RwLock<Option<SessionCredentials>>,
}

impl MemorySessionStore {
    pub fn new(initial: Option<SessionCredentials>) -> Self {
        Self {
            inner: RwLock::new(initial),
        }
    }
}

impl SessionStore for MemorySessionStore {
    fn load(&self) -> QingMeiResult<Option<SessionCredentials>> {
        let guard = self
            .inner
            .read()
            .map_err(|e| QingMeiError::Storage(format!("session lock poisoned: {e}")))?;
        Ok(guard.clone())
    }

    fn save(&self, creds: &SessionCredentials) -> QingMeiResult<()> {
        let mut guard = self
            .inner
            .write()
            .map_err(|e| QingMeiError::Storage(format!("session lock poisoned: {e}")))?;
        *guard = Some(creds.clone());
        Ok(())
    }

    fn clear(&self) -> QingMeiResult<()> {
        let mut guard = self
            .inner
            .write()
            .map_err(|e| QingMeiError::Storage(format!("session lock poisoned: {e}")))?;
        *guard = None;
        Ok(())
    }
}

/// JSON file-backed session store (used by `qingmei-cli`).
#[derive(Debug, Clone)]
pub struct FileSessionStore {
    path: PathBuf,
}

impl FileSessionStore {
    pub fn new(path: impl Into<PathBuf>) -> Self {
        Self { path: path.into() }
    }

    pub fn path(&self) -> &PathBuf {
        &self.path
    }
}

impl SessionStore for FileSessionStore {
    fn load(&self) -> QingMeiResult<Option<SessionCredentials>> {
        if !self.path.exists() {
            return Ok(None);
        }
        let raw = std::fs::read_to_string(&self.path)?;
        let creds = serde_json::from_str(&raw)?;
        Ok(Some(creds))
    }

    fn save(&self, creds: &SessionCredentials) -> QingMeiResult<()> {
        if let Some(parent) = self.path.parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent)?;
            }
        }
        let payload = serde_json::to_string_pretty(creds)?;
        std::fs::write(&self.path, payload)?;
        Ok(())
    }

    fn clear(&self) -> QingMeiResult<()> {
        if self.path.exists() {
            std::fs::remove_file(&self.path)?;
        }
        Ok(())
    }
}

/// Flexible API response `code` (Zhuma sends integer `200`/`30007`/`30028` or string `"000000"`).
#[derive(Debug, Clone, Deserialize, Serialize, PartialEq, Eq)]
#[serde(untagged)]
pub enum ApiCode {
    Int(i64),
    Str(String),
}

impl ApiCode {
    pub fn is_ok(&self) -> bool {
        match self {
            Self::Int(200 | 0) => true,
            Self::Str(s) => matches!(s.as_str(), "200" | "0" | "000000"),
            _ => false,
        }
    }

    pub fn as_i64(&self) -> Option<i64> {
        match self {
            Self::Int(n) => Some(*n),
            Self::Str(s) => s.parse::<i64>().ok(),
        }
    }

    pub fn as_display(&self) -> String {
        match self {
            Self::Int(n) => n.to_string(),
            Self::Str(s) => s.clone(),
        }
    }
}

/// Unified Zhuma JSON response envelope (`{ status, code, msg, traceId, data, notifyInfo }`).
///
/// Per `docs/protocol-spec.md` §1.3, live success returns `status: 0, code: 200`,
/// so [`ApiEnvelope::is_ok`] inspects `code` (`200 | 0 | "000000"`), never `status == 200`.
#[derive(Debug, Clone, Deserialize)]
pub struct ApiEnvelope<T> {
    #[serde(default)]
    pub status: i32,
    pub code: Option<ApiCode>,
    pub msg: Option<String>,
    #[serde(rename = "traceId")]
    pub trace_id: Option<String>,
    pub data: Option<T>,
    #[serde(rename = "notifyInfo")]
    pub notify_info: Option<Value>,
}

impl<T> ApiEnvelope<T> {
    pub fn is_ok(&self) -> bool {
        self.code.as_ref().is_some_and(ApiCode::is_ok)
    }

    pub fn code_i64(&self) -> Option<i64> {
        self.code.as_ref().and_then(ApiCode::as_i64)
    }

    pub fn code_string(&self) -> Option<String> {
        self.code.as_ref().map(ApiCode::as_display)
    }

    pub fn is_session_expired(&self) -> bool {
        matches!(self.code_i64(), Some(30007 | 30008)) || matches!(self.status, 30007 | 30008)
    }

    pub fn is_signing_session_retryable(&self) -> bool {
        let code_num = self.code_i64();
        let msg = self.msg.as_deref().unwrap_or("");
        if code_num == Some(410) || self.status == 410 {
            return true;
        }
        (code_num == Some(408) || self.status == 408)
            && msg.contains("SESSION_EXPIRED")
            && !msg.contains("SIGN_ERROR")
    }
}

#[derive(Debug, Clone)]
struct CachedSigningSession {
    token: String,
    session: SigningSession,
}

/// Core async HTTP client for all Zhuma non-mall APIs.
pub struct QingMeiClient {
    http: reqwest::Client,
    store: Arc<dyn SessionStore>,
    device_id: RwLock<String>,
    signing_cache: Mutex<Option<CachedSigningSession>>,
    sgn_cooldown_until_ms: Mutex<i64>,
    main_base_url: String,
    cdn_base_url: String,
}

impl QingMeiClient {
    /// Creates a new client targeting the live Zhuma `java-api` and `online-web-api-cdn` hosts.
    pub fn new(store: Arc<dyn SessionStore>) -> QingMeiResult<Self> {
        Self::with_base_urls(store, MAIN_API_BASE, CDN_API_BASE)
    }

    /// Creates a client with custom base URLs (primarily for local integration tests).
    pub fn with_base_urls(
        store: Arc<dyn SessionStore>,
        main_base_url: impl Into<String>,
        cdn_base_url: impl Into<String>,
    ) -> QingMeiResult<Self> {
        let http = reqwest::Client::builder()
            .gzip(true)
            .connect_timeout(Duration::from_secs(10))
            .timeout(Duration::from_secs(20))
            .user_agent("Mozilla/5.0 (Windows NT 10.0; Win64; x64) QingMeiClient/0.1")
            .build()?;

        let device_id = store
            .load()?
            .map(|c| c.x_sld)
            .filter(|s| !s.is_empty())
            .unwrap_or_else(generate_device_id);

        Ok(Self {
            http,
            store,
            device_id: RwLock::new(device_id),
            signing_cache: Mutex::new(None),
            sgn_cooldown_until_ms: Mutex::new(0),
            main_base_url: main_base_url.into().trim_end_matches('/').to_owned(),
            cdn_base_url: cdn_base_url.into().trim_end_matches('/').to_owned(),
        })
    }

    pub fn device_id(&self) -> String {
        self.device_id
            .read()
            .map(|g| g.clone())
            .unwrap_or_else(|_| generate_device_id())
    }

    pub fn session_store(&self) -> &Arc<dyn SessionStore> {
        &self.store
    }

    pub fn session(&self) -> SessionApi<'_> {
        SessionApi::new(self)
    }

    pub fn question_bank(&self) -> QuestionBankApi<'_> {
        QuestionBankApi::new(self)
    }

    pub fn exercise(&self) -> ExerciseApi<'_> {
        ExerciseApi::new(self)
    }

    pub fn personal_bank(&self) -> PersonalBankApi<'_> {
        PersonalBankApi::new(self)
    }

    pub fn laws_recite(&self) -> LawsReciteApi<'_> {
        LawsReciteApi::new(self)
    }

    pub fn courses(&self) -> CoursesApi<'_> {
        CoursesApi::new(self)
    }

    pub fn study_center(&self) -> StudyCenterApi<'_> {
        StudyCenterApi::new(self)
    }

    pub fn quiz_news(&self) -> QuizNewsApi<'_> {
        QuizNewsApi::new(self)
    }

    fn base_url(&self, host: ApiHost) -> &str {
        match host {
            ApiHost::Main => &self.main_base_url,
            ApiHost::Cdn => &self.cdn_base_url,
        }
    }

    /// Clears the in-memory dynamic signing session cache.
    pub async fn clear_signing_session(&self) {
        let mut guard = self.signing_cache.lock().await;
        *guard = None;
    }

    /// Revokes the active dynamic signing session (`POST /api/x/sgn/revoke`) on a best-effort basis.
    pub async fn revoke_signing_session(&self) {
        let maybe_cached = {
            let mut guard = self.signing_cache.lock().await;
            guard.take()
        };
        if let Some(cached) = maybe_cached {
            let body = serde_json::json!({ "sessionId": cached.session.s_id });
            let url = format!("{}/api/x/sgn/revoke", self.main_base_url);
            let mut headers = self.base_platform_headers(Some(&cached.token));
            headers.insert(
                CONTENT_TYPE,
                HeaderValue::from_static("application/json;charset=UTF-8"),
            );
            let _ = self
                .http
                .post(url)
                .headers(headers)
                .timeout(std::time::Duration::from_secs(5))
                .body(body.to_string())
                .send()
                .await;
        }
    }

    /// Obtains or refreshes the dynamic signing session from `POST /java-api/api/x/sgn/issue`.
    async fn ensure_signing_session(
        &self,
        token: &str,
        force_refresh: bool,
    ) -> QingMeiResult<SigningSession> {
        let now_ms = Utc::now().timestamp_millis();
        {
            let guard = self.signing_cache.lock().await;
            if !force_refresh {
                if let Some(cached) = guard.as_ref() {
                    if cached.token == token && !cached.session.needs_renewal(now_ms) {
                        return Ok(cached.session.clone());
                    }
                }
            }
        }

        let cooldown_until = *self.sgn_cooldown_until_ms.lock().await;
        if now_ms < cooldown_until {
            return Err(QingMeiError::Sign(format!(
                "signing session issue rate-limited; retry after {} ms",
                cooldown_until - now_ms
            )));
        }

        let url = format!("{}/api/x/sgn/issue", self.main_base_url);
        let mut headers = self.base_platform_headers(Some(token));
        headers.insert(
            CONTENT_TYPE,
            HeaderValue::from_static("application/json;charset=UTF-8"),
        );

        let resp = self
            .http
            .post(url)
            .headers(headers)
            .body(r#"{"clientType":"web"}"#)
            .send()
            .await?;

        if resp.status().as_u16() == 429 {
            let retry_secs = resp
                .headers()
                .get("retry-after")
                .and_then(|v| v.to_str().ok())
                .and_then(|s| s.parse::<i64>().ok())
                .unwrap_or(30);
            *self.sgn_cooldown_until_ms.lock().await =
                Utc::now().timestamp_millis() + retry_secs * 1000;
            return Err(QingMeiError::Sign(format!(
                "signing session issue returned 429 (cooldown {retry_secs}s)"
            )));
        }

        let envelope: ApiEnvelope<SigningSession> = resp.json().await?;
        if envelope.is_session_expired() {
            let _ = self.store.clear();
            return Err(QingMeiError::SessionExpired(envelope.msg.unwrap_or_else(
                || "session expired while issuing signing key".into(),
            )));
        }
        if !envelope.is_ok() {
            return Err(QingMeiError::Api {
                status: envelope.status,
                code: envelope.code_string(),
                message: envelope
                    .msg
                    .unwrap_or_else(|| "failed to issue signing session".into()),
                trace_id: envelope.trace_id,
            });
        }

        let session = envelope
            .data
            .ok_or_else(|| QingMeiError::Sign("empty data in /api/x/sgn/issue response".into()))?
            .with_local_timing(Utc::now().timestamp_millis());

        let mut guard = self.signing_cache.lock().await;
        *guard = Some(CachedSigningSession {
            token: token.to_owned(),
            session: session.clone(),
        });
        Ok(session)
    }

    fn base_platform_headers(&self, token: Option<&str>) -> HeaderMap {
        let mut headers = HeaderMap::new();
        headers.insert(
            HeaderName::from_static("appname"),
            HeaderValue::from_static(HEADER_APPNAME),
        );
        headers.insert(
            HeaderName::from_static("channel"),
            HeaderValue::from_static(HEADER_CHANNEL),
        );
        headers.insert(
            HeaderName::from_static("clienttype"),
            HeaderValue::from_static(HEADER_CLIENTTYPE),
        );
        headers.insert(
            HeaderName::from_static("os"),
            HeaderValue::from_static(HEADER_OS),
        );
        if let Some(tok) = token.filter(|t| !t.is_empty()) {
            if let Ok(val) = HeaderValue::from_str(tok) {
                headers.insert(HeaderName::from_static("token"), val.clone());
                headers.insert(HeaderName::from_static("mtoken"), val.clone());
                headers.insert(HeaderName::from_static("stoken"), val);
            }
        }
        headers
    }

    /// Sends a request and returns the raw [`ApiEnvelope<T>`], handling signing & one-shot `410`/`408` retry.
    pub async fn request_envelope<T: DeserializeOwned>(
        &self,
        host: ApiHost,
        method: Method,
        api_path: &str,
        query: &[(&str, String)],
        body: Option<&Value>,
        extra_headers: &[(&str, &str)],
    ) -> QingMeiResult<ApiEnvelope<T>> {
        let creds = self.store.load()?;
        let token = creds
            .as_ref()
            .map(|c| c.mtoken.as_str())
            .filter(|t| !t.is_empty());

        let should_sign = token.is_some() && should_sign_path(api_path);
        let body_str = body.map(serde_json::to_string).transpose()?;
        let body_bytes = body_str.as_deref().unwrap_or("").as_bytes();
        let encoded_query = canonicalize_query_pairs(query);
        let full_url = if encoded_query.is_empty() {
            format!("{}{}", self.base_url(host), api_path)
        } else {
            format!("{}{}?{}", self.base_url(host), api_path, encoded_query)
        };

        for attempt in 0..2 {
            let mut headers = self.base_platform_headers(token);
            if body_str.is_some() {
                headers.insert(
                    CONTENT_TYPE,
                    HeaderValue::from_static("application/json;charset=UTF-8"),
                );
            }
            for (k, v) in extra_headers {
                let name = HeaderName::from_bytes(k.as_bytes()).map_err(|e| {
                    QingMeiError::InvalidInput(format!("invalid header name {k}: {e}"))
                })?;
                let val = HeaderValue::from_str(v).map_err(|e| {
                    QingMeiError::InvalidInput(format!("invalid header value for {k}: {e}"))
                })?;
                headers.insert(name, val);
            }

            if let Some(tok) = token.filter(|_| should_sign) {
                let session = self.ensure_signing_session(tok, attempt > 0).await?;
                let meta = sign_request(
                    &session,
                    method.as_str(),
                    api_path,
                    &encoded_query,
                    body_bytes,
                    Utc::now().timestamp_millis(),
                )?;
                headers.insert(
                    HeaderName::from_static("x-sld"),
                    HeaderValue::from_str(&meta.x_sld)
                        .map_err(|e| QingMeiError::Sign(e.to_string()))?,
                );
                headers.insert(
                    HeaderName::from_static("x-ts"),
                    HeaderValue::from_str(&meta.x_ts)
                        .map_err(|e| QingMeiError::Sign(e.to_string()))?,
                );
                headers.insert(
                    HeaderName::from_static("x-sn"),
                    HeaderValue::from_str(&meta.x_sn)
                        .map_err(|e| QingMeiError::Sign(e.to_string()))?,
                );
                headers.insert(
                    HeaderName::from_static("accept-s"),
                    HeaderValue::from_str(&meta.accept_s)
                        .map_err(|e| QingMeiError::Sign(e.to_string()))?,
                );
            }

            let mut req = self
                .http
                .request(method.clone(), &full_url)
                .headers(headers);
            if let Some(ref payload) = body_str {
                req = req.body(payload.clone());
            }

            let resp = req.send().await?;
            let http_status = resp.status();
            let raw_text = resp.text().await?;

            if should_sign && attempt == 0 && http_status.as_u16() == 410 {
                self.clear_signing_session().await;
                continue;
            }

            let envelope: ApiEnvelope<T> = match serde_json::from_str(&raw_text) {
                Ok(env) => env,
                Err(_) if !http_status.is_success() => {
                    return Err(QingMeiError::Api {
                        status: i32::from(http_status.as_u16()),
                        code: Some(http_status.as_u16().to_string()),
                        message: format!(
                            "服务端返回异常 HTTP 状态 {}，请稍后重试",
                            http_status.as_u16()
                        ),
                        trace_id: None,
                    });
                }
                Err(err) => return Err(QingMeiError::Serialization(err)),
            };
            if should_sign && attempt == 0 && envelope.is_signing_session_retryable() {
                self.clear_signing_session().await;
                continue;
            }

            return Ok(envelope);
        }

        Err(QingMeiError::Sign(
            "request signing retry budget exhausted".into(),
        ))
    }

    /// Sends a request and unwraps `ApiEnvelope<T>::data`, enforcing session & error mapping.
    pub async fn request_json<T: DeserializeOwned>(
        &self,
        host: ApiHost,
        method: Method,
        api_path: &str,
        query: &[(&str, String)],
        body: Option<&Value>,
        extra_headers: &[(&str, &str)],
    ) -> QingMeiResult<T> {
        let envelope: ApiEnvelope<T> = self
            .request_envelope(host, method, api_path, query, body, extra_headers)
            .await?;

        if envelope.is_session_expired() {
            self.clear_signing_session().await;
            let _ = self.store.clear();
            return Err(QingMeiError::SessionExpired(
                envelope
                    .msg
                    .unwrap_or_else(|| "session expired; please sign in again".into()),
            ));
        }

        if !envelope.is_ok() {
            return Err(QingMeiError::Api {
                status: envelope.status,
                code: envelope.code_string(),
                message: envelope.msg.unwrap_or_else(|| "unknown api error".into()),
                trace_id: envelope.trace_id,
            });
        }

        let code = envelope.code_string();
        let status = envelope.status;
        let trace_id = envelope.trace_id;
        envelope.data.ok_or_else(|| QingMeiError::Api {
            status,
            code,
            message: "api returned success envelope with null data".into(),
            trace_id,
        })
    }

    /// Convenience `GET` against `https://www.zhumavip.com/java-api`.
    pub async fn get_main<T: DeserializeOwned>(
        &self,
        api_path: &str,
        query: &[(&str, String)],
    ) -> QingMeiResult<T> {
        self.request_json(ApiHost::Main, Method::GET, api_path, query, None, &[])
            .await
    }

    /// Convenience `GET` against `https://online-web-api-cdn.zhumavip.com`.
    pub async fn get_cdn<T: DeserializeOwned>(
        &self,
        api_path: &str,
        query: &[(&str, String)],
    ) -> QingMeiResult<T> {
        self.request_json(ApiHost::Cdn, Method::GET, api_path, query, None, &[])
            .await
    }

    /// Convenience JSON `POST` against `https://www.zhumavip.com/java-api`.
    pub async fn post_main<T: DeserializeOwned>(
        &self,
        api_path: &str,
        body: &Value,
    ) -> QingMeiResult<T> {
        self.request_json(ApiHost::Main, Method::POST, api_path, &[], Some(body), &[])
            .await
    }
}
