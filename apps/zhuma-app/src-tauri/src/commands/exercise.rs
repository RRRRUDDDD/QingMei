//! Section 3: Exercise & Offline Sync IPC commands (8 commands).

use tauri::{AppHandle, Emitter, State};
use zhuma_core::ZhumaError;
use zhuma_shared::{
    AiSubjectiveScoreRequest, AiSubjectiveScoreResult, ApiErrorDto, BusinessType, ExercisePaper,
    OfflineDraftItem, PracticeReport, PracticeSettings, SaveAnswerRequest, SubmitPracticeRequest,
    SyncQueueSummary, SyncState,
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
        Err(ZhumaError::Network(net_err)) => {
            if let Ok(Some(cached)) = state.db.get_cached_json("question", &cache_key) {
                if let Ok(paper) = serde_json::from_str::<ExercisePaper>(&cached) {
                    return Ok(paper);
                }
            }
            Err(ZhumaError::Network(net_err).into())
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
    let draft_id = state
        .sync_engine
        .enqueue_answer_draft(&request)
        .map_err(ApiErrorDto::from)?;

    match state.client.exercise().save_answer(&request).await {
        Ok(()) => {
            let _ = state.db.mark_draft_state(draft_id, SyncState::Synced, None);
        }
        Err(err) => {
            // Keep locally queued as Pending for background replay without dropping the draft.
            tracing::debug!(
                draft_id,
                error = %err,
                "online save_answer deferred to offline sync queue"
            );
        }
    }

    let summary = state.sync_engine.summary().map_err(ApiErrorDto::from)?;
    let _ = app.emit(SYNC_STATUS_CHANGED_EVENT, &summary);
    Ok(summary)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exercise_submit_paper(
    app: AppHandle,
    state: State<'_, AppState>,
    request: SubmitPracticeRequest,
) -> Result<PracticeReport, ApiErrorDto> {
    match state.client.exercise().submit_practice(&request).await {
        Ok(report) => Ok(report),
        Err(ZhumaError::Network(net_err)) => {
            if let Ok(payload) = serde_json::to_string(&request) {
                let draft = OfflineDraftItem {
                    id: 0,
                    paper_id: request.paper_id.clone(),
                    question_id: "__final_submit__".into(),
                    question_type: None,
                    answer_payload: payload,
                    elapsed_ms: (request.elapsed_secs as i64).saturating_mul(1000),
                    is_final_submit: true,
                    updated_at: chrono::Utc::now().timestamp_millis(),
                    sync_state: SyncState::Pending,
                    retry_count: 0,
                    last_error: Some(net_err.to_string()),
                };
                if state.db.upsert_offline_draft(&draft).is_ok() {
                    if let Ok(summary) = state.sync_engine.summary() {
                        let _ = app.emit(SYNC_STATUS_CHANGED_EVENT, &summary);
                    }
                }
            }
            Err(ZhumaError::Network(net_err).into())
        }
        Err(err) => Err(err.into()),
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
        .flush_pending()
        .await
        .map_err(ApiErrorDto::from)?;
    let _ = app.emit(SYNC_STATUS_CHANGED_EVENT, &summary);
    Ok(summary)
}
