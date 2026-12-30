//! Dual-platform encrypted session credential storage implementing [`qingmei_core::SessionStore`].
//!
//! - **Windows (`cfg(target_os = "windows")`)**: Encrypts credentials with Windows DPAPI
//!   (`CryptProtectData` / `CryptUnprotectData`) and writes atomically to `session.enc` in the
//!   application data directory — zero plaintext secrets ever touch disk. Supports seamless
//!   decryption fallback for legacy `zhuma-pure-client-dpapi-v1` blobs.
//! - **Android / non-Windows (`cfg(not(target_os = "windows"))`)**: Encrypts credentials using
//!   pure-Rust AES-256-GCM authenticated encryption with a 256-bit device-local key persisted in
//!   app-private storage with `0600` file permissions and atomic replacement.

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

use qingmei_core::{QingMeiError, QingMeiResult, SessionCredentials, SessionStore};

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
pub fn atomic_write_restricted(dest: &Path, data: &[u8]) -> QingMeiResult<()> {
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

    use qingmei_core::{QingMeiError, QingMeiResult};
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{
        CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
    };

    const ENTROPY: &[u8] = b"qingmei-pure-client-dpapi-v1";
    const LEGACY_ENTROPY: &[u8] = b"zhuma-pure-client-dpapi-v1";

    struct LocalFreeGuard(*mut u8);

    impl Drop for LocalFreeGuard {
        fn drop(&mut self) {
            if !self.0.is_null() {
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
        let slice = unsafe { std::slice::from_raw_parts(output.pbData, output.cbData as usize) };
        Ok(slice.to_vec())
    }

    fn unprotect_with_entropy(ciphertext: &[u8], entropy_bytes: &[u8]) -> QingMeiResult<Vec<u8>> {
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
        let slice = unsafe { std::slice::from_raw_parts(output.pbData, output.cbData as usize) };
        Ok(slice.to_vec())
    }

    pub fn unprotect(ciphertext: &[u8]) -> QingMeiResult<Vec<u8>> {
        unprotect_with_entropy(ciphertext, ENTROPY)
            .or_else(|_| unprotect_with_entropy(ciphertext, LEGACY_ENTROPY))
    }
}

/// Pure-Rust AES-256-GCM authenticated encryption store used on Android / non-Windows.
#[cfg_attr(target_os = "windows", allow(dead_code))]
pub(crate) mod aes_store {
    use std::fs;
    use std::path::Path;

    use aes_gcm::aead::rand_core::RngCore;
    use aes_gcm::aead::{Aead, KeyInit, OsRng};
    use aes_gcm::{Aes256Gcm, Key, Nonce};
    use qingmei_core::{QingMeiError, QingMeiResult};

    use super::atomic_write_restricted;

    const KEY_FILENAME: &str = ".session.key";
    const MAGIC_HEADER: &[u8; 6] = b"QMENC1";
    const LEGACY_MAGIC_HEADER: &[u8; 6] = b"ZMENC1";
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
        if blob.len() <= header_len
            || (&blob[..MAGIC_HEADER.len()] != MAGIC_HEADER
                && &blob[..LEGACY_MAGIC_HEADER.len()] != LEGACY_MAGIC_HEADER)
        {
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
}
