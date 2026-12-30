//! Section 9: Local Preferences & Offline Cache IPC commands (4 commands).

use std::time::Duration;

use tauri::State;
use zhuma_core::ZhumaResult;
use zhuma_shared::{ApiErrorDto, CacheStats, ClientPreferences};

use crate::state::AppState;

fn wares_disk_bytes(state: &AppState) -> u64 {
    let dir = state.wares_dir();
    let Ok(entries) = std::fs::read_dir(dir) else {
        return 0;
    };
    entries
        .flatten()
        .filter_map(|e| e.metadata().ok())
        .filter(|m| m.is_file())
        .map(|m| m.len())
        .sum()
}

pub(crate) fn compute_cache_stats(state: &AppState) -> ZhumaResult<CacheStats> {
    let mut stats = state.db.cache_stats()?;
    stats.db_size_bytes = stats.db_size_bytes.saturating_add(wares_disk_bytes(state));
    Ok(stats)
}

pub(crate) fn clear_local_cache(state: &AppState) -> ZhumaResult<CacheStats> {
    // Remove downloaded handout files while preserving offline answer drafts & local preferences.
    let wares_dir = state.wares_dir();
    if wares_dir.exists() {
        let _ = std::fs::remove_dir_all(&wares_dir);
    }

    let conn = rusqlite::Connection::open(&state.db_path)?;
    let _ = conn.busy_timeout(Duration::from_secs(5));
    conn.execute_batch("DELETE FROM cached_entities; DELETE FROM cached_wares;")?;

    compute_cache_stats(state)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn prefs_get(state: State<'_, AppState>) -> Result<ClientPreferences, ApiErrorDto> {
    state.db.get_preferences().map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn prefs_save(
    state: State<'_, AppState>,
    prefs: ClientPreferences,
) -> Result<(), ApiErrorDto> {
    state.db.save_preferences(&prefs).map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn cache_get_stats(state: State<'_, AppState>) -> Result<CacheStats, ApiErrorDto> {
    compute_cache_stats(&state).map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn cache_clear(state: State<'_, AppState>) -> Result<CacheStats, ApiErrorDto> {
    clear_local_cache(&state).map_err(Into::into)
}
