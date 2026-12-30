//! Common UI components for shell, navigation, modals, CBT controls, and rich text (owned by Worker C).

use leptos::prelude::*;

#[component]
pub fn SyncBadgePlaceholder() -> impl IntoView {
    view! { <span class="zhuma-sync-badge">"已同步"</span> }
}
