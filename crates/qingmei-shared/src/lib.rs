//! Shared pure-Rust DTOs for the Zhuma / QingMei multi-platform client.
//!
//! This crate intentionally contains **zero** native-only dependencies so it
//! compiles cleanly for Windows, Android (`aarch64-linux-android`), macOS/Linux,
//! and `wasm32-unknown-unknown` (Flutter FFI, Tauri v2 / Leptos UI, and CLI).

pub mod common;
pub mod course;
pub mod flex;
pub mod law;
pub mod question;
pub mod study;

pub use common::*;
pub use course::*;
pub use law::*;
pub use question::*;
pub use study::*;
