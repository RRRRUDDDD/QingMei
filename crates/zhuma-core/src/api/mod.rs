//! Pure-Rust domain API modules for Zhuma (non-mall learning modules only).
//!
//! Each domain module exposes a lightweight borrowed handle (`<'a>`) constructed
//! from [`crate::client::ZhumaClient`]. Stage 2 workers implement the live
//! endpoint bindings inside each file independently without merge conflicts.

pub mod courses;
pub mod exercise;
pub mod laws_recite;
pub mod personal_bank;
pub mod question_bank;
pub mod quiz_news;
pub mod session;
pub mod study_center;
