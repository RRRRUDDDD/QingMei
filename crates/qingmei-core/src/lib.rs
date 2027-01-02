//! Pure-Rust core SDK for Zhuma (protocol signing, auth, domain APIs, SQLite + FTS5, sync engine).

pub mod api;
pub mod auth;
pub mod client;
pub mod error;
pub mod html_sanitize;
pub mod signer;
pub mod storage;
pub mod video_cipher;

pub use client::{
    ApiEnvelope, FileSessionStore, MemorySessionStore, QingMeiClient, SessionCredentials,
    SessionStore,
};
pub use error::{QingMeiError, QingMeiResult, RiskControlChallenge};
pub use html_sanitize::sanitize_html;
pub use storage::{QingMeiDatabase, SyncEngine};
