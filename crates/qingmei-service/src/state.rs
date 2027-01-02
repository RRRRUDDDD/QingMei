//! Shared framework-agnostic application state (`AppState`).

use std::collections::VecDeque;
use std::ffi::{OsStr, OsString};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

use qingmei_core::{QingMeiClient, QingMeiDatabase, QingMeiResult, SyncEngine};
use qingmei_shared::SyncQueueSummary;

use crate::secure_store::SecureSessionStore;

const MAX_QUEUED_SYNC_EVENTS: usize = 32;
static MIGRATION_TMP_SEQ: AtomicU64 = AtomicU64::new(0);

/// Global managed state shared across all 125 business methods and background sync tasks.
pub struct AppState {
    pub client: Arc<QingMeiClient>,
    pub db: QingMeiDatabase,
    pub sync_engine: SyncEngine,
    pub app_data_dir: PathBuf,
    pub db_path: PathBuf,
    sync_events: Mutex<VecDeque<SyncQueueSummary>>,
}

impl AppState {
    /// Initializes persistent secure storage, HTTP client, SQLite database (with automatic
    /// WAL-safe migration from legacy `zhuma.db` to `qingmei.db`), and offline sync engine.
    pub fn initialize(app_data_dir: PathBuf) -> QingMeiResult<Self> {
        std::fs::create_dir_all(&app_data_dir)?;
        let secure_dir = app_data_dir.join("secure");
        let db_path = app_data_dir.join("qingmei.db");
        let legacy_db_path = app_data_dir.join("zhuma.db");

        migrate_legacy_database_if_needed(&legacy_db_path, &db_path)?;

        let session_store = Arc::new(SecureSessionStore::new(secure_dir));
        let client = Arc::new(QingMeiClient::new(session_store)?);
        let db = QingMeiDatabase::open(&db_path)?;
        let sync_engine = SyncEngine::new(db.clone(), Arc::clone(&client));

        Ok(Self {
            client,
            db,
            sync_engine,
            app_data_dir,
            db_path,
            sync_events: Mutex::new(VecDeque::new()),
        })
    }

    /// Directory where cached PDF lesson handouts / wares are stored locally.
    pub fn wares_dir(&self) -> PathBuf {
        self.app_data_dir.join("wares")
    }

    /// Records a sync status summary change for consumers polling FFI events.
    pub fn push_sync_event(&self, summary: SyncQueueSummary) {
        if let Ok(mut guard) = self.sync_events.lock() {
            if guard.back() == Some(&summary) {
                return;
            }
            if guard.len() >= MAX_QUEUED_SYNC_EVENTS {
                guard.pop_front();
            }
            guard.push_back(summary);
        }
    }

    /// Pops the oldest pending sync status summary event, if any.
    pub fn take_sync_event(&self) -> Option<SyncQueueSummary> {
        self.sync_events.lock().ok().and_then(|mut g| g.pop_front())
    }
}

struct TempPathGuard {
    path: PathBuf,
    disarmed: bool,
}

impl TempPathGuard {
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

impl Drop for TempPathGuard {
    fn drop(&mut self) {
        if !self.disarmed {
            let _ = std::fs::remove_file(&self.path);
        }
    }
}

fn append_os_suffix(path: &Path, suffix: &str) -> PathBuf {
    let mut os = OsString::from(path.as_os_str());
    os.push(suffix);
    PathBuf::from(os)
}

fn unique_migration_tmp_path(dest: &Path) -> PathBuf {
    let seq = MIGRATION_TMP_SEQ.fetch_add(1, Ordering::Relaxed);
    let base_name = dest.file_name().unwrap_or_else(|| OsStr::new("qingmei.db"));
    let mut tmp_name = OsString::from(".");
    tmp_name.push(base_name);
    tmp_name.push(format!(".migrate.{}.{seq}.tmp", std::process::id()));
    dest.with_file_name(tmp_name)
}

/// Migrates legacy `zhuma.db` to `qingmei.db` on first run in a WAL-safe, atomic manner.
///
/// Opens the legacy database to flush/truncate any pending WAL frames (`PRAGMA wal_checkpoint(TRUNCATE)`),
/// snapshots the consistent database via `VACUUM INTO` into a unique sibling temporary file
/// (falling back to checkpointed copy with `OsString` path handling for non-UTF-8 paths),
/// and atomically renames the temporary file to `new_db_path`.
pub fn migrate_legacy_database_if_needed(
    legacy_db_path: &Path,
    new_db_path: &Path,
) -> QingMeiResult<bool> {
    if new_db_path.exists() || !legacy_db_path.exists() {
        return Ok(false);
    }

    if let Some(parent) = new_db_path.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)?;
        }
    }

    let tmp_path = unique_migration_tmp_path(new_db_path);
    let mut guard = TempPathGuard::new(tmp_path.clone());

    {
        let legacy_db = QingMeiDatabase::open(legacy_db_path)?;
        let _ = legacy_db.checkpoint_truncate();

        if tmp_path.to_str().is_some() {
            legacy_db.vacuum_into(&tmp_path)?;
        } else {
            // Non-UTF-8 path fallback: checkpoint already flushed committed WAL frames into
            // the main DB file; copy main file after closing connection and handle any residual
            // WAL sidecar with loss-free `OsString` suffixing.
            drop(legacy_db);
            std::fs::copy(legacy_db_path, &tmp_path)?;
            let legacy_wal = append_os_suffix(legacy_db_path, "-wal");
            if legacy_wal
                .metadata()
                .is_ok_and(|meta| meta.is_file() && meta.len() > 0)
            {
                let new_wal = append_os_suffix(new_db_path, "-wal");
                if !new_wal.exists() {
                    std::fs::copy(&legacy_wal, &new_wal)?;
                }
            }
        }
    }

    std::fs::rename(&tmp_path, new_db_path)?;
    guard.disarm();

    tracing::info!(
        from = %legacy_db_path.display(),
        to = %new_db_path.display(),
        "migrated legacy zhuma.db to qingmei.db (WAL-safe)"
    );
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use qingmei_shared::{BusinessType, CbtTheme, ClientPreferences};

    #[test]
    fn migrate_legacy_database_preserves_active_wal_transactions_and_cleans_temp() {
        let dir = tempfile::tempdir().expect("tempdir");
        let legacy_path = dir.path().join("zhuma.db");
        let new_path = dir.path().join("qingmei.db");

        // Keep `old_db` open while writing so WAL holds live committed frames before migration.
        let old_db = QingMeiDatabase::open(&legacy_path).expect("open legacy db");
        let prefs = ClientPreferences {
            cbt_theme: CbtTheme::Theme3,
            default_business_type: BusinessType::Fashuo,
            ..ClientPreferences::default()
        };
        old_db.save_preferences(&prefs).expect("save prefs");
        old_db
            .put_cached_json("question", "k1", r#"{"wal":true}"#)
            .expect("put cached json in WAL");

        let migrated = migrate_legacy_database_if_needed(&legacy_path, &new_path)
            .expect("WAL-safe migration should succeed");
        assert!(migrated);
        drop(old_db);

        // Verify no leftover `.migrate.*.tmp` files exist in the directory.
        let leftover_tmp: Vec<_> = std::fs::read_dir(dir.path())
            .expect("read_dir")
            .flatten()
            .filter(|e| e.file_name().to_string_lossy().contains(".migrate."))
            .collect();
        assert!(leftover_tmp.is_empty(), "migration temp file leaked");

        // Verify all data written into WAL is intact in `qingmei.db`.
        let new_db = QingMeiDatabase::open(&new_path).expect("open migrated db");
        let loaded_prefs = new_db.get_preferences().expect("load prefs");
        assert_eq!(loaded_prefs.cbt_theme, CbtTheme::Theme3);
        assert_eq!(loaded_prefs.default_business_type, BusinessType::Fashuo);
        assert_eq!(
            new_db
                .get_cached_json("question", "k1")
                .expect("read cached"),
            Some(r#"{"wal":true}"#.to_owned())
        );

        // Second call is a no-op because `qingmei.db` already exists.
        assert!(!migrate_legacy_database_if_needed(&legacy_path, &new_path).unwrap());
    }
}
