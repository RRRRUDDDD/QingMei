use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use zhuma_shared::{OfflineDraftItem, SaveAnswerRequest, SyncQueueSummary, SyncState};

use crate::client::ZhumaClient;
use crate::error::ZhumaResult;
use crate::storage::repository::ZhumaDatabase;

/// Coordinates offline exercise draft persistence and ordered idempotent replay on reconnect.
#[derive(Clone)]
pub struct SyncEngine {
    db: ZhumaDatabase,
    client: Arc<ZhumaClient>,
    is_syncing: Arc<AtomicBool>,
}

impl SyncEngine {
    pub fn new(db: ZhumaDatabase, client: Arc<ZhumaClient>) -> Self {
        Self {
            db,
            client,
            is_syncing: Arc::new(AtomicBool::new(false)),
        }
    }

    /// Saves an answer draft locally first, marking it `Pending` for replay.
    pub fn enqueue_answer_draft(&self, request: &SaveAnswerRequest) -> ZhumaResult<i64> {
        let payload = serde_json::to_string(request)?;
        let item = OfflineDraftItem {
            id: 0,
            paper_id: request.paper_id.clone(),
            question_id: request.item.question_id.clone(),
            question_type: None,
            answer_payload: payload,
            elapsed_ms: request.item.elapsed_ms,
            is_final_submit: false,
            updated_at: chrono::Utc::now().timestamp_millis(),
            sync_state: SyncState::Pending,
            retry_count: 0,
            last_error: None,
        };
        self.db.upsert_offline_draft(&item)
    }

    /// Returns the current sync queue summary for UI badges.
    pub fn summary(&self) -> ZhumaResult<SyncQueueSummary> {
        self.db
            .sync_queue_summary(self.is_syncing.load(Ordering::SeqCst))
    }

    /// Lists all pending or failed drafts currently queued locally.
    pub fn list_pending(&self) -> ZhumaResult<Vec<OfflineDraftItem>> {
        self.db.list_pending_drafts()
    }

    /// Flushes queued offline drafts in chronological order (full online replay wired in Stage 2).
    pub async fn flush_pending(&self) -> ZhumaResult<SyncQueueSummary> {
        if self
            .is_syncing
            .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
            .is_err()
        {
            return self.summary();
        }

        let _ = &self.client;
        // Stage 2 Worker A wires ordered replay through `self.client.exercise()` with backoff.
        self.is_syncing.store(false, Ordering::SeqCst);
        self.summary()
    }
}
