//! Shared UI components owned by Worker C:
//! navigation shell, offline sync badge, modal, rich text + material highlighting,
//! CBT answer sheet, and pure-Rust QR display.

pub mod answer_sheet;
pub mod modal;
pub mod nav;
pub mod qr_display;
pub mod rich_text;
pub mod sync_badge;

pub use answer_sheet::{AnswerSheet, AnswerSheetItem};
pub use modal::Modal;
pub use nav::AppShell;
pub use qr_display::QrDisplay;
pub use rich_text::{sanitize_html, HighlightableMaterial, RichText};
pub use sync_badge::SyncBadge;
