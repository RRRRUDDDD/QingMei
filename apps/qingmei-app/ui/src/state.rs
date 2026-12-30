//! Shared reactive application state provided at the root of `qingmei-ui`.
//!
//! Frozen contract so Worker C (Shell / Question / CBT / Laws) and Worker D
//! (Courses / TCPlayer / Study Center / Quiz / Experience / News) read and
//! update global state seamlessly via `use_context::<AppContext>()`.

use leptos::prelude::*;
use qingmei_shared::{AuthSessionInfo, BusinessType, ClientPreferences, SyncQueueSummary};

#[derive(Debug, Clone, Copy)]
pub struct AppContext {
    pub business_type: RwSignal<BusinessType>,
    pub auth: RwSignal<Option<AuthSessionInfo>>,
    pub sync_summary: RwSignal<SyncQueueSummary>,
    pub prefs: RwSignal<ClientPreferences>,
    pub toast: RwSignal<Option<String>>,
}

impl AppContext {
    pub fn new() -> Self {
        Self {
            business_type: RwSignal::new(BusinessType::Fakao),
            auth: RwSignal::new(None),
            sync_summary: RwSignal::new(SyncQueueSummary::default()),
            prefs: RwSignal::new(ClientPreferences::default()),
            toast: RwSignal::new(None),
        }
    }

    pub fn notify(&self, message: impl Into<String>) {
        self.toast.set(Some(message.into()));
    }

    pub fn clear_toast(&self) {
        self.toast.set(None);
    }
}

impl Default for AppContext {
    fn default() -> Self {
        Self::new()
    }
}
