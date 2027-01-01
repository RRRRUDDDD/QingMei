//! Section 9: Local Preferences & Offline Cache IPC commands (4 commands).

use qingmei_shared::{ApiErrorDto, CacheStats, ClientPreferences};
use tauri::State;

use crate::state::AppState;

#[tauri::command(rename_all = "snake_case")]
pub async fn prefs_get(state: State<'_, AppState>) -> Result<ClientPreferences, ApiErrorDto> {
    state.service.prefs_get()
}

#[tauri::command(rename_all = "snake_case")]
pub async fn prefs_save(
    state: State<'_, AppState>,
    prefs: ClientPreferences,
) -> Result<(), ApiErrorDto> {
    state.service.prefs_save(&prefs)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn cache_get_stats(state: State<'_, AppState>) -> Result<CacheStats, ApiErrorDto> {
    state.service.cache_get_stats_async().await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn cache_clear(state: State<'_, AppState>) -> Result<CacheStats, ApiErrorDto> {
    state.service.cache_clear_async().await
}
