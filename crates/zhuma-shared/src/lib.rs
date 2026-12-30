//! Shared pure-Rust DTOs for the Zhuma multi-platform client.
//!
//! This crate intentionally contains **zero** native-only dependencies so it
//! compiles cleanly for `x86_64-pc-windows-msvc`, `aarch64-linux-android`, and
//! `wasm32-unknown-unknown` (Leptos CSR frontend + Tauri v2 IPC boundary).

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
