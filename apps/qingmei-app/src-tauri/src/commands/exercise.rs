//! Section 3: Exercise & Offline Sync IPC commands (8 commands).

use qingmei_shared::{
    AiSubjectiveScoreRequest, AiSubjectiveScoreResult, ApiErrorDto, BusinessType, ExercisePaper,
    OfflineDraftItem, PracticeReport, PracticeSettings, SaveAnswerRequest, SubmitPracticeRequest,
    SyncQueueSummary,
};
use tauri::{AppHandle, Emitter, State};

use crate::state::AppState;

pub const SYNC_STATUS_CHANGED_EVENT: &str = "sync-status-changed";

#[tauri::command(rename_all = "snake_case")]
pub async fn exercise_get_paper(
    state: State<'_, AppState>,
    business_type: BusinessType,
    paper_or_catalog_id: String,
    settings: PracticeSettings,
) -> Result<ExercisePaper, ApiErrorDto> {
    state
        .service
        .exercise_get_paper(business_type, &paper_or_catalog_id, &settings)
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exercise_save_answer(
    app: AppHandle,
    state: State<'_, AppState>,
    request: SaveAnswerRequest,
) -> Result<SyncQueueSummary, ApiErrorDto> {
    let summary = state.service.exercise_save_answer(&request).await?;
    let _ = app.emit(SYNC_STATUS_CHANGED_EVENT, &summary);
    Ok(summary)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exercise_submit_paper(
    app: AppHandle,
    state: State<'_, AppState>,
    request: SubmitPracticeRequest,
) -> Result<PracticeReport, ApiErrorDto> {
    let res = state.service.exercise_submit_paper(&request).await;
    if let Ok(summary) = state.service.sync_get_summary() {
        let _ = app.emit(SYNC_STATUS_CHANGED_EVENT, &summary);
    }
    res
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exercise_get_report(
    state: State<'_, AppState>,
    record_id: String,
) -> Result<PracticeReport, ApiErrorDto> {
    state.service.exercise_get_report(&record_id).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exercise_ai_score(
    state: State<'_, AppState>,
    request: AiSubjectiveScoreRequest,
) -> Result<AiSubjectiveScoreResult, ApiErrorDto> {
    state.service.exercise_ai_score(&request).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn sync_get_summary(state: State<'_, AppState>) -> Result<SyncQueueSummary, ApiErrorDto> {
    state.service.sync_get_summary()
}

#[tauri::command(rename_all = "snake_case")]
pub async fn sync_list_pending(
    state: State<'_, AppState>,
) -> Result<Vec<OfflineDraftItem>, ApiErrorDto> {
    state.service.sync_list_pending()
}

#[tauri::command(rename_all = "snake_case")]
pub async fn sync_flush_now(
    app: AppHandle,
    state: State<'_, AppState>,
) -> Result<SyncQueueSummary, ApiErrorDto> {
    let summary = state.service.sync_flush_now().await?;
    let _ = app.emit(SYNC_STATUS_CHANGED_EVENT, &summary);
    Ok(summary)
}
