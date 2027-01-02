//! Dual-platform encrypted session credential storage implementing [`qingmei_core::SessionStore`].
//!
//! - **Windows (`cfg(target_os = "windows")`)**: Encrypts credentials with Windows DPAPI
//!   (`CryptProtectData` / `CryptUnprotectData`) and writes atomically to `session.enc` in the
//!   application data directory — zero plaintext secrets ever touch disk. Supports seamless
//!   decryption fallback for legacy `zhuma-pure-client-dpapi-v1` blobs.
//! - **Android / non-Windows (`cfg(not(target_os = "windows"))`)**: Encrypts credentials using
//!   pure-Rust AES-256-GCM authenticated encryption (`QMENC1`, backward-compatible with legacy
//!   `ZMENC1` blobs) with a 256-bit device-local key persisted in app-private storage with `0600`
//!   file permissions and atomic replacement.
//!
//! **Extension point**: On Android / macOS / Linux desktop, `.session.key` can be wrapped by
//! Android Keystore / OS Keychain via a future key-wrapping provider without breaking the on-disk
//! `QMENC1` envelope format.

use std::ffi::{OsStr, OsString};
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Mutex;

use qingmei_core::{QingMeiError, QingMeiResult, SessionCredentials, SessionStore};

const SESSION_FILENAME: &str = "session.enc";
static TMP_FILE_COUNTER: AtomicU64 = AtomicU64::new(0);

/// Best-effort volatile memory scrub for sensitive credential/key buffers.
fn zeroize_bytes(buf: &mut [u8]) {
    for byte in buf.iter_mut() {
        // SAFETY: `byte` is a valid, aligned, mutable reference to an initialized `u8`.
        unsafe { std::ptr::write_volatile(byte, 0) };
    }
    std::sync::atomic::compiler_fence(Ordering::SeqCst);
}

struct ZeroizeVec(Vec<u8>);

impl ZeroizeVec {
    fn as_slice(&self) -> &[u8] {
        &self.0
    }
}

impl Drop for ZeroizeVec {
    fn drop(&mut self) {
        zeroize_bytes(&mut self.0);
    }
}

struct TempFileGuard {
    path: PathBuf,
    disarmed: bool,
}

impl TempFileGuard {
    fn new(path: PathBuf) -> Self {
        Self {
            path,
            disarmed: false,
        }
    }

    fn disarm(&mut self) {
        self.disarmed = true;
    }
}

impl Drop for TempFileGuard {
    fn drop(&mut self) {
        if !self.disarmed {
            let _ = fs::remove_file(&self.path);
        }
    }
}

/// Platform-native encrypted [`SessionStore`].
pub struct SecureSessionStore {
    storage_dir: PathBuf,
    io_lock: Mutex<()>,
}

impl std::fmt::Debug for SecureSessionStore {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("SecureSessionStore")
            .field("storage_dir", &self.storage_dir)
            .finish()
    }
}

impl SecureSessionStore {
    pub fn new(storage_dir: impl Into<PathBuf>) -> Self {
        Self {
            storage_dir: storage_dir.into(),
            io_lock: Mutex::new(()),
        }
    }

    pub fn session_file_path(&self) -> PathBuf {
        self.storage_dir.join(SESSION_FILENAME)
    }

    fn encrypt_bytes(&self, plaintext: &[u8]) -> QingMeiResult<Vec<u8>> {
        #[cfg(target_os = "windows")]
        {
            dpapi::protect(plaintext)
        }
        #[cfg(not(target_os = "windows"))]
        {
            aes_store::encrypt(&self.storage_dir, plaintext)
        }
    }

    fn decrypt_bytes(&self, ciphertext: &[u8]) -> QingMeiResult<Vec<u8>> {
        #[cfg(target_os = "windows")]
        {
            dpapi::unprotect(ciphertext)
        }
        #[cfg(not(target_os = "windows"))]
        {
            aes_store::decrypt(&self.storage_dir, ciphertext)
        }
    }
}

impl SessionStore for SecureSessionStore {
    fn load(&self) -> QingMeiResult<Option<SessionCredentials>> {
        let _guard = self
            .io_lock
            .lock()
            .map_err(|e| QingMeiError::Storage(format!("secure store lock poisoned: {e}")))?;
        let path = self.session_file_path();
        if !path.exists() {
            return Ok(None);
        }
        let ciphertext = fs::read(&path)?;
        if ciphertext.is_empty() {
            return Ok(None);
        }
        let plaintext = ZeroizeVec(self.decrypt_bytes(&ciphertext)?);
        let creds: SessionCredentials = serde_json::from_slice(plaintext.as_slice())?;
        Ok(Some(creds))
    }

    fn save(&self, creds: &SessionCredentials) -> QingMeiResult<()> {
        let _guard = self
            .io_lock
            .lock()
            .map_err(|e| QingMeiError::Storage(format!("secure store lock poisoned: {e}")))?;
        fs::create_dir_all(&self.storage_dir)?;
        let plaintext = ZeroizeVec(serde_json::to_vec(creds)?);
        let ciphertext = self.encrypt_bytes(plaintext.as_slice())?;
        atomic_write_restricted(&self.session_file_path(), &ciphertext)?;
        Ok(())
    }

    fn clear(&self) -> QingMeiResult<()> {
        let _guard = self
            .io_lock
            .lock()
            .map_err(|e| QingMeiError::Storage(format!("secure store lock poisoned: {e}")))?;
        let path = self.session_file_path();
        if path.exists() {
            fs::remove_file(&path)?;
        }
        Ok(())
    }
}

/// Atomically writes `data` to `dest` via a unique sibling temp file (`create_new(true)` +
/// PID + `AtomicU64` suffix + drop cleanup guard), applying `0600` permissions on Unix.
pub fn atomic_write_restricted(dest: &Path, data: &[u8]) -> QingMeiResult<()> {
    if let Some(parent) = dest.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }

    let base_name = dest
        .file_name()
        .unwrap_or_else(|| OsStr::new("session.enc"));
    let pid = std::process::id();

    let (tmp_path, mut file) = loop {
        let seq = TMP_FILE_COUNTER.fetch_add(1, Ordering::Relaxed);
        let mut tmp_name = OsString::from(".");
        tmp_name.push(base_name);
        tmp_name.push(format!(".tmp.{pid}.{seq}"));
        let candidate = dest.with_file_name(tmp_name);

        let mut opts = OpenOptions::new();
        opts.create_new(true).write(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            opts.mode(0o600);
        }
        match opts.open(&candidate) {
            Ok(f) => break (candidate, f),
            Err(err) if err.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(err) => return Err(err.into()),
        }
    };

    let mut guard = TempFileGuard::new(tmp_path.clone());
    file.write_all(data)?;
    file.sync_all()?;
    drop(file);

    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&tmp_path, fs::Permissions::from_mode(0o600))?;
    }

    fs::rename(&tmp_path, dest)?;
    guard.disarm();
    Ok(())
}

#[cfg(target_os = "windows")]
mod dpapi {
    use std::ptr;

    use qingmei_core::{QingMeiError, QingMeiResult};
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{
        CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
    };

    use super::zeroize_bytes;

    const ENTROPY: &[u8] = b"qingmei-pure-client-dpapi-v1";
    const LEGACY_ENTROPY: &[u8] = b"zhuma-pure-client-dpapi-v1";

    struct LocalFreeGuard {
        ptr: *mut u8,
        zeroize_len: usize,
    }

    impl LocalFreeGuard {
        fn new(ptr: *mut u8, zeroize_len: usize) -> Self {
            Self { ptr, zeroize_len }
        }
    }

    impl Drop for LocalFreeGuard {
        fn drop(&mut self) {
            if !self.ptr.is_null() {
                if self.zeroize_len > 0 {
                    // SAFETY: `self.ptr` was allocated by DPAPI with at least `self.zeroize_len` bytes.
                    let buf = unsafe { std::slice::from_raw_parts_mut(self.ptr, self.zeroize_len) };
                    zeroize_bytes(buf);
                }
                // SAFETY: `self.ptr` was allocated by `CryptProtectData` / `CryptUnprotectData`
                // and must be released with `LocalFree`.
                unsafe {
                    LocalFree(self.ptr.cast());
                }
            }
        }
    }

    pub(super) fn protect_with_entropy(
        plaintext: &[u8],
        entropy_bytes: &[u8],
    ) -> QingMeiResult<Vec<u8>> {
        let input = CRYPT_INTEGER_BLOB {
            cbData: u32::try_from(plaintext.len())
                .map_err(|_| QingMeiError::Storage("session payload too large for DPAPI".into()))?,
            pbData: plaintext.as_ptr().cast_mut(),
        };
        let entropy = CRYPT_INTEGER_BLOB {
            cbData: entropy_bytes.len() as u32,
            pbData: entropy_bytes.as_ptr().cast_mut(),
        };
        let mut output = CRYPT_INTEGER_BLOB {
            cbData: 0,
            pbData: ptr::null_mut(),
        };

        // SAFETY: `input` and `entropy` point to valid byte slices for the duration of the call,
        // and `output` receives a Windows-allocated buffer released by `LocalFreeGuard`.
        let ok = unsafe {
            CryptProtectData(
                &input,
                ptr::null(),
                &entropy,
                ptr::null_mut(),
                ptr::null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut output,
            )
        };
        if ok == 0 {
            return Err(QingMeiError::Storage(format!(
                "Windows DPAPI CryptProtectData failed: {}",
                std::io::Error::last_os_error()
            )));
        }

        let _guard = LocalFreeGuard::new(output.pbData, 0);
        if output.pbData.is_null() || output.cbData == 0 {
            return Ok(Vec::new());
        }
        // SAFETY: Non-null pointer and positive `cbData` validated above.
        let slice = unsafe { std::slice::from_raw_parts(output.pbData, output.cbData as usize) };
        Ok(slice.to_vec())
    }

    pub fn protect(plaintext: &[u8]) -> QingMeiResult<Vec<u8>> {
        protect_with_entropy(plaintext, ENTROPY)
    }

    pub(super) fn unprotect_with_entropy(
        ciphertext: &[u8],
        entropy_bytes: &[u8],
    ) -> QingMeiResult<Vec<u8>> {
        let input = CRYPT_INTEGER_BLOB {
            cbData: u32::try_from(ciphertext.len())
                .map_err(|_| QingMeiError::Storage("ciphertext too large for DPAPI".into()))?,
            pbData: ciphertext.as_ptr().cast_mut(),
        };
        let entropy = CRYPT_INTEGER_BLOB {
            cbData: entropy_bytes.len() as u32,
            pbData: entropy_bytes.as_ptr().cast_mut(),
        };
        let mut output = CRYPT_INTEGER_BLOB {
            cbData: 0,
            pbData: ptr::null_mut(),
        };

        // SAFETY: `input` and `entropy` point to valid slices; `output.pbData` is zeroized and freed via guard.
        let ok = unsafe {
            CryptUnprotectData(
                &input,
                ptr::null_mut(),
                &entropy,
                ptr::null_mut(),
                ptr::null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut output,
            )
        };
        if ok == 0 {
            return Err(QingMeiError::Storage(format!(
                "Windows DPAPI CryptUnprotectData failed: {}",
                std::io::Error::last_os_error()
            )));
        }

        let _guard = LocalFreeGuard::new(output.pbData, output.cbData as usize);
        if output.pbData.is_null() || output.cbData == 0 {
            return Ok(Vec::new());
        }
        // SAFETY: Non-null pointer and positive `cbData` validated above.
        let slice = unsafe { std::slice::from_raw_parts(output.pbData, output.cbData as usize) };
        Ok(slice.to_vec())
    }

    pub fn unprotect(ciphertext: &[u8]) -> QingMeiResult<Vec<u8>> {
        unprotect_with_entropy(ciphertext, ENTROPY)
            .or_else(|_| unprotect_with_entropy(ciphertext, LEGACY_ENTROPY))
    }

    #[cfg(test)]
    pub(super) fn protect_legacy(plaintext: &[u8]) -> QingMeiResult<Vec<u8>> {
        protect_with_entropy(plaintext, LEGACY_ENTROPY)
    }
}

/// Pure-Rust AES-256-GCM authenticated encryption store used on Android / non-Windows
/// (and directly unit-tested on all targets).
///
/// NOTE: On Android/Unix, the 32-byte key is written atomically with `0o600` permissions inside
/// app-private storage. A future platform integration (Android Keystore / OS Keychain) can wrap
/// this key transparently without altering the `QMENC1`/`ZMENC1` ciphertext framing.
#[cfg_attr(target_os = "windows", allow(dead_code))]
pub(crate) mod aes_store {
    use std::fs;
    use std::path::Path;

    use aes_gcm::aead::rand_core::RngCore;
    use aes_gcm::aead::{Aead, KeyInit, OsRng};
    use aes_gcm::{Aes256Gcm, Key, Nonce};
    use qingmei_core::{QingMeiError, QingMeiResult};

    use super::{atomic_write_restricted, zeroize_bytes, ZeroizeVec};

    const KEY_FILENAME: &str = ".session.key";
    pub(super) const MAGIC_HEADER: &[u8; 6] = b"QMENC1";
    pub(super) const LEGACY_MAGIC_HEADER: &[u8; 6] = b"ZMENC1";
    const NONCE_LEN: usize = 12;
    const KEY_LEN: usize = 32;

    struct ZeroizeKey([u8; KEY_LEN]);

    impl Drop for ZeroizeKey {
        fn drop(&mut self) {
            zeroize_bytes(&mut self.0);
        }
    }

    fn load_or_create_key(storage_dir: &Path) -> QingMeiResult<ZeroizeKey> {
        fs::create_dir_all(storage_dir)?;
        let key_path = storage_dir.join(KEY_FILENAME);
        if key_path.exists() {
            let bytes = ZeroizeVec(fs::read(&key_path)?);
            if bytes.as_slice().len() == KEY_LEN {
                let mut key = ZeroizeKey([0u8; KEY_LEN]);
                key.0.copy_from_slice(bytes.as_slice());
                return Ok(key);
            }
        }
        let mut key = ZeroizeKey([0u8; KEY_LEN]);
        OsRng.fill_bytes(&mut key.0);
        atomic_write_restricted(&key_path, &key.0)?;
        Ok(key)
    }

    pub fn encrypt(storage_dir: &Path, plaintext: &[u8]) -> QingMeiResult<Vec<u8>> {
        let key_bytes = load_or_create_key(storage_dir)?;
        let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(&key_bytes.0));

        let mut nonce_bytes = [0u8; NONCE_LEN];
        OsRng.fill_bytes(&mut nonce_bytes);
        let nonce = Nonce::from_slice(&nonce_bytes);

        let ciphertext = cipher
            .encrypt(nonce, plaintext)
            .map_err(|e| QingMeiError::Storage(format!("AES-256-GCM encryption failed: {e}")))?;

        let mut out = Vec::with_capacity(MAGIC_HEADER.len() + NONCE_LEN + ciphertext.len());
        out.extend_from_slice(MAGIC_HEADER);
        out.extend_from_slice(&nonce_bytes);
        out.extend_from_slice(&ciphertext);
        Ok(out)
    }

    pub fn decrypt(storage_dir: &Path, blob: &[u8]) -> QingMeiResult<Vec<u8>> {
        let header_len = MAGIC_HEADER.len() + NONCE_LEN;
        if blob.len() <= header_len
            || (&blob[..MAGIC_HEADER.len()] != MAGIC_HEADER
                && &blob[..LEGACY_MAGIC_HEADER.len()] != LEGACY_MAGIC_HEADER)
        {
            return Err(QingMeiError::Storage(
                "invalid encrypted session header".into(),
            ));
        }

        let key_path = storage_dir.join(KEY_FILENAME);
        let key_bytes = ZeroizeVec(fs::read(&key_path)?);
        if key_bytes.as_slice().len() != KEY_LEN {
            return Err(QingMeiError::Storage(
                "invalid session encryption key".into(),
            ));
        }

        let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(key_bytes.as_slice()));
        let nonce = Nonce::from_slice(&blob[MAGIC_HEADER.len()..header_len]);
        let ciphertext = &blob[header_len..];

        cipher.decrypt(nonce, ciphertext).map_err(|_| {
            QingMeiError::Storage("AES-256-GCM authentication or decryption failed".into())
        })
    }

    #[cfg(test)]
    pub struct AesSessionStore {
        storage_dir: std::path::PathBuf,
    }

    #[cfg(test)]
    impl AesSessionStore {
        pub fn new(storage_dir: impl Into<std::path::PathBuf>) -> Self {
            Self {
                storage_dir: storage_dir.into(),
            }
        }

        pub fn session_file_path(&self) -> std::path::PathBuf {
            self.storage_dir.join(super::SESSION_FILENAME)
        }
    }

    #[cfg(test)]
    impl qingmei_core::SessionStore for AesSessionStore {
        fn load(&self) -> QingMeiResult<Option<qingmei_core::SessionCredentials>> {
            let path = self.session_file_path();
            if !path.exists() {
                return Ok(None);
            }
            let raw = fs::read(&path)?;
            let plain = ZeroizeVec(decrypt(&self.storage_dir, &raw)?);
            Ok(Some(serde_json::from_slice(plain.as_slice())?))
        }

        fn save(&self, creds: &qingmei_core::SessionCredentials) -> QingMeiResult<()> {
            let plain = ZeroizeVec(serde_json::to_vec(creds)?);
            let enc = encrypt(&self.storage_dir, plain.as_slice())?;
            atomic_write_restricted(&self.session_file_path(), &enc)
        }

        fn clear(&self) -> QingMeiResult<()> {
            let path = self.session_file_path();
            if path.exists() {
                fs::remove_file(&path)?;
            }
            Ok(())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use qingmei_shared::BusinessType;

    fn sample_credentials() -> SessionCredentials {
        SessionCredentials {
            mtoken: "mtoken_secret_9f8e7d6c5b4a3210abcdef1234567890".into(),
            stoken: "stoken_secret_0123456789abcdef9f8e7d6c5b4a3210".into(),
            x_sld: "device_id_1234567890abcdef12345678".into(),
            business_type: BusinessType::Fashuo,
            user_id: Some("900000000000001".into()),
            nickname: Some("TestCandidate".into()),
            avatar_url: None,
            masked_phone: Some("138****0000".into()),
        }
    }

    fn contains_subsequence(haystack: &[u8], needle: &[u8]) -> bool {
        !needle.is_empty() && haystack.windows(needle.len()).any(|w| w == needle)
    }

    #[test]
    fn secure_store_roundtrip_and_no_plaintext_on_disk() {
        let dir = tempfile::tempdir().expect("tempdir");
        let store = SecureSessionStore::new(dir.path());
        assert_eq!(store.load().expect("initial load"), None);

        let creds = sample_credentials();
        store.save(&creds).expect("save credentials");

        let disk_bytes = fs::read(store.session_file_path()).expect("read encrypted file");
        assert!(!disk_bytes.is_empty());
        assert!(
            !contains_subsequence(&disk_bytes, creds.mtoken.as_bytes()),
            "ciphertext on disk MUST NOT contain plaintext mtoken"
        );
        assert!(
            !contains_subsequence(&disk_bytes, creds.stoken.as_bytes()),
            "ciphertext on disk MUST NOT contain plaintext stoken"
        );
        assert!(
            !contains_subsequence(&disk_bytes, b"TestCandidate"),
            "ciphertext on disk MUST NOT contain plaintext profile JSON"
        );

        let loaded = store.load().expect("load credentials");
        assert_eq!(loaded, Some(creds.clone()));

        let mut updated = creds;
        updated.business_type = BusinessType::Fakao;
        updated.mtoken = "mtoken_rotated_fedcba9876543210".into();
        store.save(&updated).expect("overwrite credentials");
        assert_eq!(store.load().expect("reload updated"), Some(updated));

        store.clear().expect("clear credentials");
        assert_eq!(store.load().expect("load after clear"), None);
        assert!(!store.session_file_path().exists());
    }

    #[test]
    fn aes_gcm_store_roundtrip_qmenc1_zmenc1_interop_and_tamper_detection() {
        let dir = tempfile::tempdir().expect("tempdir");
        let store = aes_store::AesSessionStore::new(dir.path());
        assert_eq!(store.load().expect("initial load"), None);

        let creds = sample_credentials();
        store.save(&creds).expect("save aes credentials");

        let mut disk_bytes = fs::read(store.session_file_path()).expect("read aes ciphertext");
        assert_eq!(&disk_bytes[..6], aes_store::MAGIC_HEADER);
        assert!(!contains_subsequence(&disk_bytes, creds.mtoken.as_bytes()));
        assert!(!contains_subsequence(&disk_bytes, creds.stoken.as_bytes()));

        let loaded = store.load().expect("load aes credentials");
        assert_eq!(loaded, Some(creds.clone()));

        // Rewrite magic header to legacy `ZMENC1` and verify backward-compatible decryption.
        disk_bytes[..6].copy_from_slice(aes_store::LEGACY_MAGIC_HEADER);
        fs::write(store.session_file_path(), &disk_bytes).expect("write ZMENC1 blob");
        assert_eq!(
            store.load().expect("load legacy ZMENC1 credentials"),
            Some(creds)
        );

        // Unknown magic header must fail cleanly.
        let mut bad_magic = disk_bytes.clone();
        bad_magic[..6].copy_from_slice(b"BADENC");
        fs::write(store.session_file_path(), &bad_magic).expect("write bad magic");
        assert!(store.load().is_err());

        // Flip a byte in the ciphertext and verify GCM authentication rejects tampering.
        let last = disk_bytes.len() - 1;
        disk_bytes[last] ^= 0xFF;
        fs::write(store.session_file_path(), &disk_bytes).expect("write tampered bytes");
        assert!(
            store.load().is_err(),
            "AES-256-GCM must reject tampered session ciphertext"
        );

        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let key_mode = fs::metadata(dir.path().join(".session.key"))
                .expect("key metadata")
                .permissions()
                .mode()
                & 0o777;
            assert_eq!(key_mode, 0o600, ".session.key must have 0o600 permissions");
        }

        store.clear().expect("clear aes store");
        assert_eq!(store.load().expect("after clear"), None);
    }

    #[cfg(target_os = "windows")]
    #[test]
    fn dpapi_handles_empty_payload_and_legacy_entropy_fallback() {
        // Empty payload boundary must never trigger UB on zero-length / null slices.
        let enc_empty = dpapi::protect(&[]).expect("DPAPI protect empty payload");
        let dec_empty = dpapi::unprotect(&enc_empty).expect("DPAPI unprotect empty payload");
        assert!(dec_empty.is_empty());

        // Legacy `zhuma-pure-client-dpapi-v1` entropy blobs must decrypt via fallback.
        let secret = b"legacy-zhuma-session-payload";
        let legacy_blob = dpapi::protect_legacy(secret).expect("DPAPI legacy protect");
        let recovered = dpapi::unprotect(&legacy_blob).expect("DPAPI legacy unprotect");
        assert_eq!(recovered.as_slice(), secret);
    }

    #[test]
    fn atomic_write_restricted_supports_concurrent_writers_without_tmp_leaks() {
        use std::sync::Arc;
        use std::thread;

        let dir = tempfile::tempdir().expect("tempdir");
        let dest = Arc::new(dir.path().join("concurrent.bin"));

        let mut handles = Vec::new();
        for tid in 0..8usize {
            let dest = Arc::clone(&dest);
            handles.push(thread::spawn(move || {
                let payload = vec![b'A' + (tid as u8); 4096];
                for _ in 0..8 {
                    // On Windows, concurrent MoveFileExW onto the exact same path may transiently
                    // return PermissionDenied; what must never happen is temp-file collision,
                    // partial corruption, or leaked `.tmp` artifacts.
                    let _ = atomic_write_restricted(&dest, &payload);
                }
            }));
        }
        for h in handles {
            h.join().expect("writer thread panicked");
        }

        let final_bytes = fs::read(dest.as_path()).expect("final file exists");
        assert_eq!(final_bytes.len(), 4096);
        assert!(
            final_bytes.iter().all(|&b| b == final_bytes[0]),
            "file must never contain torn/interleaved bytes"
        );

        let leftover_tmp: Vec<_> = fs::read_dir(dir.path())
            .expect("read_dir")
            .flatten()
            .filter(|e| e.file_name().to_string_lossy().contains(".tmp."))
            .collect();
        assert!(
            leftover_tmp.is_empty(),
            "no leftover temp files should remain: {leftover_tmp:?}"
        );
    }
}
