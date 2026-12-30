//! Shared Tauri managed application state (`AppState`).

use std::path::PathBuf;
use std::sync::Arc;

use qingmei_core::{SyncEngine, QingMeiClient, QingMeiDatabase, QingMeiResult};

use crate::secure_store::SecureSessionStore;

/// Global managed state shared across all 86 Tauri IPC commands and background sync tasks.
pub struct AppState {
    pub client: Arc<QingMeiClient>,
    pub db: QingMeiDatabase,
    pub sync_engine: SyncEngine,
    pub app_data_dir: PathBuf,
    pub db_path: PathBuf,
    pub http_download: reqwest::Client,
}

impl AppState {
    /// Initializes persistent secure storage, HTTP client, SQLite database, and offline sync engine.
    pub fn initialize(app_data_dir: PathBuf) -> QingMeiResult<Self> {
        std::fs::create_dir_all(&app_data_dir)?;
        let secure_dir = app_data_dir.join("secure");
        let db_path = app_data_dir.join("qingmei.db");
        let legacy_db_path = app_data_dir.join("zhuma.db");
        if !db_path.exists() && legacy_db_path.exists() {
            let _ = std::fs::copy(&legacy_db_path, &db_path);
        }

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
        })
    }

    /// Directory where cached PDF lesson handouts / wares are stored locally.
    pub fn wares_dir(&self) -> PathBuf {
        self.app_data_dir.join("wares")
    }
}
