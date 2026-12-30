//! Shared framework-agnostic application state (`AppState`).

use std::collections::VecDeque;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use qingmei_core::{QingMeiClient, QingMeiDatabase, QingMeiResult, SyncEngine};
use qingmei_shared::SyncQueueSummary;

use crate::secure_store::SecureSessionStore;

const MAX_QUEUED_SYNC_EVENTS: usize = 32;

/// Global managed state shared across all 86 business methods and background sync tasks.
pub struct AppState {
    pub client: Arc<QingMeiClient>,
    pub db: QingMeiDatabase,
    pub sync_engine: SyncEngine,
    pub app_data_dir: PathBuf,
    pub db_path: PathBuf,
    pub http_download: reqwest::Client,
    sync_events: Mutex<VecDeque<SyncQueueSummary>>,
}

impl AppState {
    /// Initializes persistent secure storage, HTTP client, SQLite database (with automatic
    /// migration from legacy `zhuma.db` to `qingmei.db`), and offline sync engine.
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
        let http_download = reqwest::Client::builder()
            .gzip(true)
            .user_agent("QingMeiClient/0.1")
            .build()?;

        Ok(Self {
            client,
            db,
            sync_engine,
            app_data_dir,
            db_path,
            http_download,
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

/// Copies legacy `zhuma.db` (plus optional WAL/SHM sidecars) to `qingmei.db` on first run
/// when `qingmei.db` does not yet exist, preserving historical offline drafts, prefs, and laws.
pub fn migrate_legacy_database_if_needed(
    legacy_db_path: &Path,
    new_db_path: &Path,
) -> QingMeiResult<bool> {
    if new_db_path.exists() || !legacy_db_path.exists() {
        return Ok(false);
    }

    std::fs::copy(legacy_db_path, new_db_path)?;
    for suffix in ["-wal", "-shm"] {
        let legacy_sidecar = PathBuf::from(format!("{}{suffix}", legacy_db_path.display()));
        let new_sidecar = PathBuf::from(format!("{}{suffix}", new_db_path.display()));
        if legacy_sidecar.exists() && !new_sidecar.exists() {
            let _ = std::fs::copy(&legacy_sidecar, &new_sidecar);
        }
    }

    tracing::info!(
        from = %legacy_db_path.display(),
        to = %new_db_path.display(),
        "migrated legacy zhuma.db to qingmei.db"
    );
    Ok(true)
}
