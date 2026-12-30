//! Dual-platform encrypted session credential storage implementing [`qingmei_core::SessionStore`].
//!
//! - **Windows (`cfg(target_os = "windows")`)**: Encrypts credentials with Windows DPAPI
//!   (`CryptProtectData` / `CryptUnprotectData`) and writes atomically to `session.enc` in the
//!   application data directory — zero plaintext secrets ever touch disk.
//! - **Android / non-Windows (`cfg(not(target_os = "windows"))`)**: Encrypts credentials using
//!   pure-Rust AES-256-GCM authenticated encryption with a 256-bit device-local key persisted in
//!   app-private storage with `0600` file permissions and atomic replacement.

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use qingmei_core::{SessionCredentials, SessionStore, QingMeiError, QingMeiResult};

const SESSION_FILENAME: &str = "session.enc";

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
        let plaintext = self.decrypt_bytes(&ciphertext)?;
        let creds: SessionCredentials = serde_json::from_slice(&plaintext)?;
        Ok(Some(creds))
    }

    fn save(&self, creds: &SessionCredentials) -> QingMeiResult<()> {
        let _guard = self
            .io_lock
            .lock()
            .map_err(|e| QingMeiError::Storage(format!("secure store lock poisoned: {e}")))?;
        fs::create_dir_all(&self.storage_dir)?;
        let plaintext = serde_json::to_vec(creds)?;
        let ciphertext = self.encrypt_bytes(&plaintext)?;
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

/// Atomically writes `data` to `dest` via a sibling temp file, applying `0600` permissions on Unix.
pub(crate) fn atomic_write_restricted(dest: &Path, data: &[u8]) -> QingMeiResult<()> {
    if let Some(parent) = dest.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }

    let file_name = dest
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("session.enc");
    let tmp_path = dest.with_file_name(format!(".{file_name}.tmp.{}", std::process::id()));

    {
        let mut opts = OpenOptions::new();
        opts.create(true).write(true).truncate(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            opts.mode(0o600);
        }
        let mut file = opts.open(&tmp_path)?;
        file.write_all(data)?;
        file.sync_all()?;
    }

    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&tmp_path, fs::Permissions::from_mode(0o600))?;
    }

    fs::rename(&tmp_path, dest)?;
    Ok(())
}

#[cfg(target_os = "windows")]
mod dpapi {
    use std::ptr;

    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{
        CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
    };
    use qingmei_core::{QingMeiError, QingMeiResult};

    const ENTROPY: &[u8] = b"qingmei-pure-client-dpapi-v1";

    struct LocalFreeGuard(*mut u8);

    impl Drop for LocalFreeGuard {
        fn drop(&mut self) {
            if !self.0.is_null() {
                // SAFETY: `self.0` was allocated by `CryptProtectData` / `CryptUnprotectData`
                // and must be released with `LocalFree`.
                unsafe {
                    LocalFree(self.0.cast());
                }
            }
        }
    }

    pub fn protect(plaintext: &[u8]) -> QingMeiResult<Vec<u8>> {
        let input = CRYPT_INTEGER_BLOB {
            cbData: u32::try_from(plaintext.len())
                .map_err(|_| QingMeiError::Storage("session payload too large for DPAPI".into()))?,
            pbData: plaintext.as_ptr().cast_mut(),
        };
        let entropy = CRYPT_INTEGER_BLOB {
            cbData: ENTROPY.len() as u32,
            pbData: ENTROPY.as_ptr().cast_mut(),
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

        let _guard = LocalFreeGuard(output.pbData);
        // SAFETY: On success `output.pbData` is valid for `output.cbData` bytes.
        let slice = unsafe { std::slice::from_raw_parts(output.pbData, output.cbData as usize) };
        Ok(slice.to_vec())
    }

    pub fn unprotect(ciphertext: &[u8]) -> QingMeiResult<Vec<u8>> {
        let input = CRYPT_INTEGER_BLOB {
            cbData: u32::try_from(ciphertext.len())
                .map_err(|_| QingMeiError::Storage("ciphertext too large for DPAPI".into()))?,
            pbData: ciphertext.as_ptr().cast_mut(),
        };
        let entropy = CRYPT_INTEGER_BLOB {
            cbData: ENTROPY.len() as u32,
            pbData: ENTROPY.as_ptr().cast_mut(),
        };
        let mut output = CRYPT_INTEGER_BLOB {
            cbData: 0,
            pbData: ptr::null_mut(),
        };

        // SAFETY: `input` and `entropy` point to valid slices; `output.pbData` is freed via guard.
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

        let _guard = LocalFreeGuard(output.pbData);
        // SAFETY: On success `output.pbData` is valid for `output.cbData` bytes.
        let slice = unsafe { std::slice::from_raw_parts(output.pbData, output.cbData as usize) };
        Ok(slice.to_vec())
    }
}

/// Pure-Rust AES-256-GCM authenticated encryption store used on Android / non-Windows
/// (and directly unit-tested on all targets).
#[cfg_attr(target_os = "windows", allow(dead_code))]
pub(crate) mod aes_store {
    use std::fs;
    use std::path::Path;

    use aes_gcm::aead::rand_core::RngCore;
    use aes_gcm::aead::{Aead, KeyInit, OsRng};
    use aes_gcm::{Aes256Gcm, Key, Nonce};
    #[cfg(test)]
    use qingmei_core::{SessionCredentials, SessionStore};
    use qingmei_core::{QingMeiError, QingMeiResult};

    use super::atomic_write_restricted;
    #[cfg(test)]
    use super::SESSION_FILENAME;

    const KEY_FILENAME: &str = ".session.key";
    const MAGIC_HEADER: &[u8; 6] = b"ZMENC1";
    const NONCE_LEN: usize = 12;
    const KEY_LEN: usize = 32;

    fn load_or_create_key(storage_dir: &Path) -> QingMeiResult<[u8; KEY_LEN]> {
        fs::create_dir_all(storage_dir)?;
        let key_path = storage_dir.join(KEY_FILENAME);
        if key_path.exists() {
            let bytes = fs::read(&key_path)?;
            if bytes.len() == KEY_LEN {
                let mut key = [0u8; KEY_LEN];
                key.copy_from_slice(&bytes);
                return Ok(key);
            }
        }
        let mut key = [0u8; KEY_LEN];
        OsRng.fill_bytes(&mut key);
        atomic_write_restricted(&key_path, &key)?;
        Ok(key)
    }

    pub fn encrypt(storage_dir: &Path, plaintext: &[u8]) -> QingMeiResult<Vec<u8>> {
        let key_bytes = load_or_create_key(storage_dir)?;
        let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(&key_bytes));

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
        if blob.len() <= header_len || &blob[..MAGIC_HEADER.len()] != MAGIC_HEADER {
            return Err(QingMeiError::Storage(
                "invalid encrypted session header".into(),
            ));
        }

        let key_path = storage_dir.join(KEY_FILENAME);
        let key_bytes = fs::read(&key_path)?;
        if key_bytes.len() != KEY_LEN {
            return Err(QingMeiError::Storage("invalid session encryption key".into()));
        }

        let cipher = Aes256Gcm::new(Key::<Aes256Gcm>::from_slice(&key_bytes));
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
            self.storage_dir.join(SESSION_FILENAME)
        }
    }

    #[cfg(test)]
    impl SessionStore for AesSessionStore {
        fn load(&self) -> QingMeiResult<Option<SessionCredentials>> {
            let path = self.session_file_path();
            if !path.exists() {
                return Ok(None);
            }
            let raw = fs::read(&path)?;
            let plain = decrypt(&self.storage_dir, &raw)?;
            Ok(Some(serde_json::from_slice(&plain)?))
        }

        fn save(&self, creds: &SessionCredentials) -> QingMeiResult<()> {
            let plain = serde_json::to_vec(creds)?;
            let enc = encrypt(&self.storage_dir, &plain)?;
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

        // Overwrite atomically with updated credentials.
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
    fn aes_gcm_store_roundtrip_no_plaintext_and_tamper_detection() {
        let dir = tempfile::tempdir().expect("tempdir");
        let store = aes_store::AesSessionStore::new(dir.path());
        assert_eq!(store.load().expect("initial load"), None);

        let creds = sample_credentials();
        store.save(&creds).expect("save aes credentials");

        let mut disk_bytes = fs::read(store.session_file_path()).expect("read aes ciphertext");
        assert!(!contains_subsequence(&disk_bytes, creds.mtoken.as_bytes()));
        assert!(!contains_subsequence(&disk_bytes, creds.stoken.as_bytes()));

        let loaded = store.load().expect("load aes credentials");
        assert_eq!(loaded, Some(creds));

        // Flip a byte in the ciphertext and verify GCM authentication rejects tampering.
        let last = disk_bytes.len() - 1;
        disk_bytes[last] ^= 0xFF;
        fs::write(store.session_file_path(), &disk_bytes).expect("write tampered bytes");
        assert!(
            store.load().is_err(),
            "AES-256-GCM must reject tampered session ciphertext"
        );

        store.clear().expect("clear aes store");
        assert_eq!(store.load().expect("after clear"), None);
    }
}
