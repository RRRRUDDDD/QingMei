//! Local SQLite storage, FTS5 statute search, offline caches, and draft sync engine.

pub mod migrations;
pub mod repository;
pub mod sync_queue;

pub use repository::ZhumaDatabase;
pub use sync_queue::SyncEngine;
