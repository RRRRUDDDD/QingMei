//! Shared Tauri managed application state (`AppState`), delegating directly to
//! `Arc<qingmei_service::QingMeiService>` so `src-tauri` shares the single source of truth
//! for encrypted session storage, WAL-safe database migration, caching, and business logic.

use std::path::PathBuf;
use std::sync::Arc;

use qingmei_core::{QingMeiDatabase, QingMeiResult, SyncEngine};
use qingmei_service::QingMeiService;

/// Global managed state shared across all 86 Tauri IPC commands and background sync tasks.
pub struct AppState {
    pub service: Arc<QingMeiService>,
}

impl AppState {
    /// Initializes the underlying [`QingMeiService`] (secure session store, HTTP client,
    /// WAL-safe `zhuma.db` -> `qingmei.db` migration, SQLite database, and offline sync engine).
    pub fn initialize(app_data_dir: PathBuf) -> QingMeiResult<Self> {
        let service = Arc::new(QingMeiService::initialize(app_data_dir)?);
        Ok(Self { service })
    }

    pub fn db(&self) -> &QingMeiDatabase {
        &self.service.state().db
    }

    pub fn sync_engine(&self) -> &SyncEngine {
        &self.service.state().sync_engine
    }

    /// Directory where cached PDF lesson handouts / wares are stored locally.
    pub fn wares_dir(&self) -> PathBuf {
        self.service.state().wares_dir()
    }
}
