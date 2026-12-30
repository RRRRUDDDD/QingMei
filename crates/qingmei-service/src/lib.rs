//! Framework-agnostic Rust service orchestration layer for QingMei.
//!
//! Exposes all 86 business methods, cross-platform encrypted session storage
//! (Windows DPAPI + AES-256-GCM on Android/Unix), automatic legacy `zhuma.db` -> `qingmei.db`
//! migration, background offline draft sync, and a unified JSON-RPC dispatcher (`dispatch_json`)
//! consumed by `qingmei-ffi` (Flutter) and any other native shell.

pub mod secure_store;
pub mod service;
pub mod state;

pub use secure_store::SecureSessionStore;
pub use service::{QingMeiService, SUPPORTED_METHODS};
pub use state::AppState;
