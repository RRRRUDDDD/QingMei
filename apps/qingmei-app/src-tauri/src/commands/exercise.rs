//! Section 3: Exercise & Offline Sync IPC commands (8 commands).

use tauri::{AppHandle, Emitter, State};
use qingmei_core::QingMeiError;
use qingmei_shared::{
    AiSubjectiveScoreRequest, AiSubjectiveScoreResult, ApiErrorDto, BusinessType, ExercisePaper,
    OfflineDraftItem, PracticeReport, PracticeSettings, SaveAnswerRequest, SubmitPracticeRequest,
    SyncQueueSummary,
};

use crate::state::AppState;

pub const SYNC_STATUS_CHANGED_EVENT: &str = "sync-status-changed";

#[tauri::command(rename_all = "snake_case")]
pub async fn exercise_get_paper(
    state: State<'_, AppState>,
    business_type: BusinessType,
    paper_or_catalog_id: String,
    settings: PracticeSettings,
) -> Result<ExercisePaper, ApiErrorDto> {
    let cache_key = format!("{}:{}", business_type.id(), paper_or_catalog_id);
    match state
        .client
        .exercise()
        .load_paper(business_type, &paper_or_catalog_id, &settings)
        .await
    {
        Ok(paper) => {
            if let Ok(json) = serde_json::to_string(&paper) {
                let _ = state.db.put_cached_json("question", &cache_key, &json);
            }
            Ok(paper)
        }
        Err(QingMeiError::Network(net_err)) => {
            if let Ok(Some(cached)) = state.db.get_cached_json("question", &cache_key) {
                if let Ok(paper) = serde_json::from_str::<ExercisePaper>(&cached) {
                    return Ok(paper);
                }
            }
            Err(QingMeiError::Network(net_err).into())
        }
        Err(err) => Err(err.into()),
    }
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exercise_save_answer(
    app: AppHandle,
    state: State<'_, AppState>,
    request: SaveAnswerRequest,
) -> Result<SyncQueueSummary, ApiErrorDto> {
    let summary = state
        .sync_engine
        .save_answer_with_fallback(&request)
        .await
        .map_err(ApiErrorDto::from)?;
    let _ = app.emit(SYNC_STATUS_CHANGED_EVENT, &summary);
    Ok(summary)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exercise_submit_paper(
    app: AppHandle,
    state: State<'_, AppState>,
    request: SubmitPracticeRequest,
) -> Result<PracticeReport, ApiErrorDto> {
    let maybe_report = state
        .sync_engine
        .submit_paper_with_fallback(&request)
        .await
        .map_err(ApiErrorDto::from)?;

    if let Ok(summary) = state.sync_engine.summary() {
        let _ = app.emit(SYNC_STATUS_CHANGED_EVENT, &summary);
    }

    match maybe_report {
        Some(report) => Ok(report),
        None => Err(ApiErrorDto {
            code: "OFFLINE_QUEUED".into(),
            message: "当前处于离线状态，交卷请求已安全暂存本地队列，联网后将自动回放提交。".into(),
            ..ApiErrorDto::default()
        }),
    }
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exercise_get_report(
    state: State<'_, AppState>,
    record_id: String,
) -> Result<PracticeReport, ApiErrorDto> {
    state
        .client
        .exercise()
        .practice_report(&record_id)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exercise_ai_score(
    state: State<'_, AppState>,
    request: AiSubjectiveScoreRequest,
) -> Result<AiSubjectiveScoreResult, ApiErrorDto> {
    state
        .client
        .exercise()
        .ai_score_subjective(&request)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn sync_get_summary(state: State<'_, AppState>) -> Result<SyncQueueSummary, ApiErrorDto> {
    state.sync_engine.summary().map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn sync_list_pending(
    state: State<'_, AppState>,
) -> Result<Vec<OfflineDraftItem>, ApiErrorDto> {
    state.sync_engine.list_pending().map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn sync_flush_now(
    app: AppHandle,
    state: State<'_, AppState>,
) -> Result<SyncQueueSummary, ApiErrorDto> {
    let summary = state
        .sync_engine
        .flush_pending_now()
        .await
        .map_err(ApiErrorDto::from)?;
    let _ = app.emit(SYNC_STATUS_CHANGED_EVENT, &summary);
    Ok(summary)
}
