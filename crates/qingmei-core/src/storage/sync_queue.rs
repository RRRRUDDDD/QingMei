use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use chrono::Utc;
use qingmei_shared::{
    OfflineDraftItem, PracticeReport, SaveAnswerRequest, SubmitPracticeRequest, SyncQueueSummary,
    SyncState,
};

use crate::client::QingMeiClient;
use crate::error::{QingMeiError, QingMeiResult};
use crate::storage::repository::QingMeiDatabase;

const PAPER_SUBMIT_SENTINEL: &str = "__PAPER_SUBMIT__";
const MAX_BACKOFF_MS: i64 = 60_000;
/// Far-future backoff (1 year) for permanently malformed/dead-letter JSON drafts
/// so automatic flush loops do not spin on unparseable rows while keeping them inspectable.
const DEAD_LETTER_BACKOFF_MS: i64 = 365 * 24 * 60 * 60 * 1000;

/// Computes exponential retry backoff in milliseconds: `min(1000 * 2^retry_count, 60_000)`.
pub fn compute_backoff_ms(retry_count: u32) -> i64 {
    let shift = retry_count.min(10);
    let delay = 1_000i64.saturating_mul(1i64 << shift);
    delay.min(MAX_BACKOFF_MS)
}

struct SyncingGuard {
    flag: Arc<AtomicBool>,
}

impl Drop for SyncingGuard {
    fn drop(&mut self) {
        self.flag.store(false, Ordering::SeqCst);
    }
}

/// Coordinates offline exercise draft persistence and ordered idempotent replay on reconnect.
#[derive(Clone)]
pub struct SyncEngine {
    db: QingMeiDatabase,
    client: Arc<QingMeiClient>,
    is_syncing: Arc<AtomicBool>,
}

impl SyncEngine {
    pub fn new(db: QingMeiDatabase, client: Arc<QingMeiClient>) -> Self {
        // Recover any drafts left stuck in `'syncing'` from a prior crash or cancelled future.
        let _ = db.reset_stale_syncing_drafts();
        Self {
            db,
            client,
            is_syncing: Arc::new(AtomicBool::new(false)),
        }
    }

    /// Saves an answer draft locally first, marking it `Pending` for replay.
    ///
    /// Coalesces repeated updates per `(paper_id, question_id[#sub_question_id], is_final_submit = false)`
    /// so multiple sub-questions under the same subjective question never overwrite each other.
    pub fn enqueue_answer_draft(&self, request: &SaveAnswerRequest) -> QingMeiResult<i64> {
        let payload = serde_json::to_string(request)?;
        let coalesce_question_key = match request
            .item
            .sub_question_id
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            Some(sub_id) => format!("{}#{}", request.item.question_id, sub_id),
            None => request.item.question_id.clone(),
        };
        let item = OfflineDraftItem {
            id: 0,
            paper_id: request.paper_id.clone(),
            question_id: coalesce_question_key,
            question_type: None,
            answer_payload: payload,
            elapsed_ms: request.item.elapsed_ms,
            is_final_submit: false,
            updated_at: Utc::now().timestamp_millis(),
            sync_state: SyncState::Pending,
            retry_count: 0,
            last_error: None,
        };
        self.db.upsert_offline_draft(&item)
    }

    /// Saves a final paper submission locally first, marking it `Pending` for replay.
    ///
    /// Coalesces repeated submission attempts per `(paper_id, "__PAPER_SUBMIT__", is_final_submit = true)`.
    pub fn enqueue_submit_paper(&self, request: &SubmitPracticeRequest) -> QingMeiResult<i64> {
        let payload = serde_json::to_string(request)?;
        let item = OfflineDraftItem {
            id: 0,
            paper_id: request.paper_id.clone(),
            question_id: PAPER_SUBMIT_SENTINEL.to_owned(),
            question_type: None,
            answer_payload: payload,
            elapsed_ms: (request.elapsed_secs as i64).saturating_mul(1000),
            is_final_submit: true,
            updated_at: Utc::now().timestamp_millis(),
            sync_state: SyncState::Pending,
            retry_count: 0,
            last_error: None,
        };
        self.db.upsert_offline_draft(&item)
    }

    /// Persists an answer draft atomically to SQLite, attempts immediate online save,
    /// and seamlessly falls back to `Pending` on network/timeout failure.
    pub async fn save_answer_with_fallback(
        &self,
        request: &SaveAnswerRequest,
    ) -> QingMeiResult<SyncQueueSummary> {
        let draft_id = self.enqueue_answer_draft(request)?;
        match self.client.exercise().save_answer(request).await {
            Ok(()) => {
                let now = Utc::now().timestamp_millis();
                self.db
                    .mark_draft_state(draft_id, SyncState::Synced, None)?;
                self.db.set_last_synced_at(now)?;
                self.summary()
            }
            Err(QingMeiError::Network(err)) => {
                let msg = QingMeiError::Network(err).user_message();
                self.db
                    .mark_draft_state(draft_id, SyncState::Pending, Some(&msg))?;
                self.summary()
            }
            Err(QingMeiError::SessionExpired(msg)) => {
                self.db
                    .mark_draft_state(draft_id, SyncState::Pending, Some(&msg))?;
                Err(QingMeiError::SessionExpired(msg))
            }
            Err(err) => {
                let msg = err.user_message();
                let next_retry = Utc::now().timestamp_millis() + compute_backoff_ms(0);
                self.db.mark_draft_state_with_backoff(
                    draft_id,
                    SyncState::Failed,
                    Some(&msg),
                    next_retry,
                )?;
                self.summary()
            }
        }
    }

    /// Persists a paper submission atomically to SQLite, attempts immediate online submit,
    /// and returns `Ok(None)` (leaving it queued as `Pending`) on network/timeout failure.
    pub async fn submit_paper_with_fallback(
        &self,
        request: &SubmitPracticeRequest,
    ) -> QingMeiResult<Option<PracticeReport>> {
        let draft_id = self.enqueue_submit_paper(request)?;
        match self.client.exercise().submit_practice(request).await {
            Ok(report) => {
                let now = Utc::now().timestamp_millis();
                self.db.mark_paper_drafts_synced(&request.paper_id)?;
                self.db.set_last_synced_at(now)?;
                Ok(Some(report))
            }
            Err(QingMeiError::Network(err)) => {
                let msg = QingMeiError::Network(err).user_message();
                self.db
                    .mark_draft_state(draft_id, SyncState::Pending, Some(&msg))?;
                Ok(None)
            }
            Err(QingMeiError::SessionExpired(msg)) => {
                self.db
                    .mark_draft_state(draft_id, SyncState::Pending, Some(&msg))?;
                Err(QingMeiError::SessionExpired(msg))
            }
            Err(err) => {
                let msg = err.user_message();
                let next_retry = Utc::now().timestamp_millis() + compute_backoff_ms(0);
                self.db.mark_draft_state_with_backoff(
                    draft_id,
                    SyncState::Failed,
                    Some(&msg),
                    next_retry,
                )?;
                Err(err)
            }
        }
    }

    /// Returns the current sync queue summary for UI badges.
    pub fn summary(&self) -> QingMeiResult<SyncQueueSummary> {
        self.db
            .sync_queue_summary(self.is_syncing.load(Ordering::SeqCst))
    }

    /// Lists all pending or failed drafts currently queued locally.
    pub fn list_pending(&self) -> QingMeiResult<Vec<OfflineDraftItem>> {
        self.db.list_pending_drafts()
    }

    /// Flushes eligible queued offline drafts in chronological order, honoring exponential backoff.
    ///
    /// Stops immediately on [`QingMeiError::SessionExpired`] without dropping any drafts.
    pub async fn flush_pending(&self) -> QingMeiResult<SyncQueueSummary> {
        self.flush_internal(false).await
    }

    /// Flushes all pending/failed drafts immediately, bypassing backoff timers (e.g. manual retry).
    pub async fn flush_pending_now(&self) -> QingMeiResult<SyncQueueSummary> {
        self.flush_internal(true).await
    }

    async fn flush_internal(&self, ignore_backoff: bool) -> QingMeiResult<SyncQueueSummary> {
        if self
            .is_syncing
            .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
            .is_err()
        {
            return self.summary();
        }
        let _guard = SyncingGuard {
            flag: self.is_syncing.clone(),
        };

        // Reset any stale `'syncing'` drafts left behind by a cancelled future or crash before replaying.
        self.db.reset_stale_syncing_drafts()?;

        let now = Utc::now().timestamp_millis();
        let drafts = if ignore_backoff {
            self.db.list_pending_drafts()?
        } else {
            self.db.list_eligible_drafts(now)?
        };

        for draft in drafts {
            self.db
                .mark_draft_state(draft.id, SyncState::Syncing, draft.last_error.as_deref())?;

            let replay_res: QingMeiResult<()> = if draft.is_final_submit {
                match serde_json::from_str::<SubmitPracticeRequest>(&draft.answer_payload) {
                    Ok(req) => self
                        .client
                        .exercise()
                        .submit_practice(&req)
                        .await
                        .map(|_| ()),
                    Err(parse_err) => {
                        let msg = format!("离线交卷草稿数据损坏，无法解析: {parse_err}");
                        let dead_letter_at = Utc::now()
                            .timestamp_millis()
                            .saturating_add(DEAD_LETTER_BACKOFF_MS);
                        self.db.mark_draft_state_with_backoff(
                            draft.id,
                            SyncState::Failed,
                            Some(&msg),
                            dead_letter_at,
                        )?;
                        continue;
                    }
                }
            } else {
                match serde_json::from_str::<SaveAnswerRequest>(&draft.answer_payload) {
                    Ok(req) => self.client.exercise().save_answer(&req).await,
                    Err(parse_err) => {
                        let msg = format!("离线答题草稿数据损坏，无法解析: {parse_err}");
                        let dead_letter_at = Utc::now()
                            .timestamp_millis()
                            .saturating_add(DEAD_LETTER_BACKOFF_MS);
                        self.db.mark_draft_state_with_backoff(
                            draft.id,
                            SyncState::Failed,
                            Some(&msg),
                            dead_letter_at,
                        )?;
                        continue;
                    }
                }
            };

            match replay_res {
                Ok(()) => {
                    let synced_at = Utc::now().timestamp_millis();
                    if draft.is_final_submit {
                        // A successful final submission supersedes all earlier drafts for the same paper.
                        self.db.mark_paper_drafts_synced(&draft.paper_id)?;
                    } else {
                        self.db
                            .mark_draft_state(draft.id, SyncState::Synced, None)?;
                    }
                    self.db.set_last_synced_at(synced_at)?;
                }
                Err(QingMeiError::SessionExpired(msg)) => {
                    // Never drop drafts on SessionExpired; restore to Pending and halt replay.
                    self.db
                        .mark_draft_state(draft.id, SyncState::Pending, Some(&msg))?;
                    return Err(QingMeiError::SessionExpired(msg));
                }
                Err(QingMeiError::Network(err)) => {
                    let msg = QingMeiError::Network(err).user_message();
                    let next_retry =
                        Utc::now().timestamp_millis() + compute_backoff_ms(draft.retry_count);
                    self.db.mark_draft_state_with_backoff(
                        draft.id,
                        SyncState::Failed,
                        Some(&msg),
                        next_retry,
                    )?;
                    // Network is unreachable; stop attempting remaining items in this pass.
                    break;
                }
                Err(err) => {
                    let msg = err.user_message();
                    let next_retry =
                        Utc::now().timestamp_millis() + compute_backoff_ms(draft.retry_count);
                    self.db.mark_draft_state_with_backoff(
                        draft.id,
                        SyncState::Failed,
                        Some(&msg),
                        next_retry,
                    )?;
                }
            }
        }

        drop(_guard);
        self.summary()
    }
}
