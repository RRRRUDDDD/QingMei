//! Section 5: Electronic Laws & Recite Cards IPC commands (6 commands).

use qingmei_shared::{
    ApiErrorDto, LawSearchHit, LawSearchQuery, LawVersionInfo, ReciteCardItem, ReciteGraspStats,
    UpdateReciteCardStatusRequest,
};
use tauri::State;

use crate::state::AppState;

#[tauri::command(rename_all = "snake_case")]
pub async fn law_check_version(state: State<'_, AppState>) -> Result<LawVersionInfo, ApiErrorDto> {
    state.service.law_check_version().await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn law_sync_statutes(state: State<'_, AppState>) -> Result<LawVersionInfo, ApiErrorDto> {
    state.service.law_sync_statutes().await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn law_search_offline(
    state: State<'_, AppState>,
    query: LawSearchQuery,
) -> Result<Vec<LawSearchHit>, ApiErrorDto> {
    state.service.law_search_offline_async(query).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn law_recite_stats(state: State<'_, AppState>) -> Result<ReciteGraspStats, ApiErrorDto> {
    state.service.law_recite_stats().await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn law_recite_cards(
    state: State<'_, AppState>,
    subject_id: Option<String>,
) -> Result<Vec<ReciteCardItem>, ApiErrorDto> {
    state
        .service
        .law_recite_cards(subject_id.as_deref())
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn law_mark_recite_card(
    state: State<'_, AppState>,
    request: UpdateReciteCardStatusRequest,
) -> Result<(), ApiErrorDto> {
    state.service.law_mark_recite_card(&request).await
}
