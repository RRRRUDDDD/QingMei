//! Section 5: Electronic Laws & Recite Cards IPC commands (6 commands).

use tauri::State;
use qingmei_shared::{
    ApiErrorDto, LawSearchHit, LawSearchQuery, LawVersionInfo, ReciteCardItem, ReciteGraspStats,
    UpdateReciteCardStatusRequest,
};

use crate::state::AppState;

#[tauri::command(rename_all = "snake_case")]
pub async fn law_check_version(state: State<'_, AppState>) -> Result<LawVersionInfo, ApiErrorDto> {
    state
        .client
        .laws_recite()
        .law_version()
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn law_sync_statutes(state: State<'_, AppState>) -> Result<LawVersionInfo, ApiErrorDto> {
    let version_info = state
        .client
        .laws_recite()
        .law_version()
        .await
        .map_err(ApiErrorDto::from)?;

    let (tree, articles) = state
        .client
        .laws_recite()
        .fetch_laws_bundle()
        .await
        .map_err(ApiErrorDto::from)?;

    let inserted = state
        .db
        .replace_statutes(&version_info.version, &articles)
        .map_err(ApiErrorDto::from)?;

    Ok(LawVersionInfo {
        version: version_info.version,
        updated_at: version_info
            .updated_at
            .or_else(|| Some(chrono::Utc::now().to_rfc3339())),
        total_laws: tree.len() as u32,
        total_articles: inserted as u32,
    })
}

#[tauri::command(rename_all = "snake_case")]
pub async fn law_search_offline(
    state: State<'_, AppState>,
    query: LawSearchQuery,
) -> Result<Vec<LawSearchHit>, ApiErrorDto> {
    state.db.search_statutes(&query).map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn law_recite_stats(state: State<'_, AppState>) -> Result<ReciteGraspStats, ApiErrorDto> {
    state
        .client
        .laws_recite()
        .recite_stats()
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn law_recite_cards(
    state: State<'_, AppState>,
    subject_id: Option<String>,
) -> Result<Vec<ReciteCardItem>, ApiErrorDto> {
    state
        .client
        .laws_recite()
        .recite_cards(subject_id.as_deref().unwrap_or(""))
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn law_mark_recite_card(
    state: State<'_, AppState>,
    request: UpdateReciteCardStatusRequest,
) -> Result<(), ApiErrorDto> {
    state
        .client
        .laws_recite()
        .update_recite_card(&request)
        .await
        .map_err(Into::into)
}
