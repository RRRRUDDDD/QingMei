//! Pure-Rust core SDK for Zhuma (protocol signing, auth, domain APIs, SQLite + FTS5, sync engine).

pub mod api;
pub mod auth;
pub mod client;
pub mod error;
pub mod signer;
pub mod storage;

pub use client::{
    ApiEnvelope, FileSessionStore, MemorySessionStore, SessionCredentials, SessionStore,
    ZhumaClient,
};
pub use error::{RiskControlChallenge, ZhumaError, ZhumaResult};
pub use storage::{SyncEngine, ZhumaDatabase};
