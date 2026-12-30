use std::path::Path;
use std::sync::{Arc, Mutex};

use chrono::Utc;
use rusqlite::{params, Connection, OptionalExtension};
use zhuma_shared::{
    CacheStats, ClientPreferences, LawArticle, LawSearchHit, LawSearchQuery, OfflineDraftItem,
    SyncQueueSummary, SyncState,
};

use crate::error::{ZhumaError, ZhumaResult};
use crate::storage::migrations::run_migrations;

/// Thread-safe handle to the local Zhuma SQLite database (bundled SQLite + FTS5).
#[derive(Clone)]
pub struct ZhumaDatabase {
    conn: Arc<Mutex<Connection>>,
    db_path: Option<String>,
}

impl std::fmt::Debug for ZhumaDatabase {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("ZhumaDatabase")
            .field("db_path", &self.db_path)
            .finish()
    }
}

impl ZhumaDatabase {
    /// Opens or creates a persistent SQLite database at `path` and runs migrations.
    pub fn open(path: impl AsRef<Path>) -> ZhumaResult<Self> {
        let path_ref = path.as_ref();
        if let Some(parent) = path_ref.parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent)?;
            }
        }
        let conn = Connection::open(path_ref)?;
        run_migrations(&conn)?;
        Ok(Self {
            conn: Arc::new(Mutex::new(conn)),
            db_path: Some(path_ref.to_string_lossy().into_owned()),
        })
    }

    /// Opens an ephemeral in-memory SQLite database (useful for unit tests).
    pub fn open_in_memory() -> ZhumaResult<Self> {
        let conn = Connection::open_in_memory()?;
        run_migrations(&conn)?;
        Ok(Self {
            conn: Arc::new(Mutex::new(conn)),
            db_path: None,
        })
    }

    pub(crate) fn with_conn<T>(
        &self,
        f: impl FnOnce(&Connection) -> ZhumaResult<T>,
    ) -> ZhumaResult<T> {
        let guard = self
            .conn
            .lock()
            .map_err(|e| ZhumaError::Storage(format!("database mutex poisoned: {e}")))?;
        f(&guard)
    }

    /// Loads saved local client preferences, returning defaults if none are stored yet.
    pub fn get_preferences(&self) -> ZhumaResult<ClientPreferences> {
        self.with_conn(|conn| {
            let payload: Option<String> = conn
                .query_row(
                    "SELECT json_payload FROM local_preferences WHERE id = 1",
                    [],
                    |row| row.get(0),
                )
                .optional()?;
            match payload {
                Some(raw) => Ok(serde_json::from_str(&raw)?),
                None => Ok(ClientPreferences::default()),
            }
        })
    }

    /// Persists local client preferences atomically.
    pub fn save_preferences(&self, prefs: &ClientPreferences) -> ZhumaResult<()> {
        let payload = serde_json::to_string(prefs)?;
        let now = Utc::now().timestamp_millis();
        self.with_conn(|conn| {
            conn.execute(
                "INSERT OR REPLACE INTO local_preferences (id, json_payload, updated_at) VALUES (1, ?1, ?2)",
                params![payload, now],
            )?;
            Ok(())
        })
    }

    /// Stores a generic JSON entity in the local cache (`cached_entities`).
    pub fn put_cached_json(
        &self,
        namespace: &str,
        entity_key: &str,
        json_payload: &str,
    ) -> ZhumaResult<()> {
        let now = Utc::now().timestamp_millis();
        self.with_conn(|conn| {
            conn.execute(
                "INSERT OR REPLACE INTO cached_entities (namespace, entity_key, json_payload, updated_at) VALUES (?1, ?2, ?3, ?4)",
                params![namespace, entity_key, json_payload, now],
            )?;
            Ok(())
        })
    }

    /// Loads a generic JSON entity from the local cache.
    pub fn get_cached_json(
        &self,
        namespace: &str,
        entity_key: &str,
    ) -> ZhumaResult<Option<String>> {
        self.with_conn(|conn| {
            let payload = conn
                .query_row(
                    "SELECT json_payload FROM cached_entities WHERE namespace = ?1 AND entity_key = ?2",
                    params![namespace, entity_key],
                    |row| row.get(0),
                )
                .optional()?;
            Ok(payload)
        })
    }

    /// Replaces the local statute catalog and rebuilds the FTS5 index (implemented in Stage 2).
    pub fn replace_statutes(&self, version: &str, articles: &[LawArticle]) -> ZhumaResult<usize> {
        let _ = (version, articles);
        Err(ZhumaError::Storage(
            "replace_statutes full FTS5 indexing will be implemented in Stage 2".into(),
        ))
    }

    /// Runs a multi-keyword FTS5 search against local statutes (implemented in Stage 2).
    pub fn search_statutes(&self, query: &LawSearchQuery) -> ZhumaResult<Vec<LawSearchHit>> {
        let _ = query;
        Err(ZhumaError::Storage(
            "search_statutes FTS5 query will be implemented in Stage 2".into(),
        ))
    }

    /// Upserts an offline answer draft into the sync queue (merging by paper/question/submit flag).
    pub fn upsert_offline_draft(&self, draft: &OfflineDraftItem) -> ZhumaResult<i64> {
        let now = if draft.updated_at > 0 {
            draft.updated_at
        } else {
            Utc::now().timestamp_millis()
        };
        let state_str = sync_state_to_str(draft.sync_state);
        self.with_conn(|conn| {
            conn.execute(
                r#"
                INSERT INTO offline_answer_drafts (
                    paper_id, question_id, question_type, answer_payload,
                    elapsed_ms, is_final_submit, updated_at, sync_state, retry_count, last_error
                ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
                ON CONFLICT(paper_id, question_id, is_final_submit) DO UPDATE SET
                    question_type = excluded.question_type,
                    answer_payload = excluded.answer_payload,
                    elapsed_ms = excluded.elapsed_ms,
                    updated_at = excluded.updated_at,
                    sync_state = excluded.sync_state,
                    retry_count = excluded.retry_count,
                    last_error = excluded.last_error
                "#,
                params![
                    draft.paper_id,
                    draft.question_id,
                    draft.question_type,
                    draft.answer_payload,
                    draft.elapsed_ms,
                    i32::from(draft.is_final_submit),
                    now,
                    state_str,
                    draft.retry_count,
                    draft.last_error,
                ],
            )?;
            let id: i64 = conn.query_row(
                "SELECT id FROM offline_answer_drafts WHERE paper_id = ?1 AND question_id = ?2 AND is_final_submit = ?3",
                params![draft.paper_id, draft.question_id, i32::from(draft.is_final_submit)],
                |row| row.get(0),
            )?;
            Ok(id)
        })
    }

    /// Lists pending or failed offline drafts ordered oldest-first for idempotent replay.
    pub fn list_pending_drafts(&self) -> ZhumaResult<Vec<OfflineDraftItem>> {
        self.with_conn(|conn| {
            let mut stmt = conn.prepare(
                r#"
                SELECT id, paper_id, question_id, question_type, answer_payload,
                       elapsed_ms, is_final_submit, updated_at, sync_state, retry_count, last_error
                FROM offline_answer_drafts
                WHERE sync_state IN ('pending', 'failed')
                ORDER BY updated_at ASC, id ASC
                "#,
            )?;
            let rows = stmt.query_map([], |row| {
                let state_raw: String = row.get(8)?;
                Ok(OfflineDraftItem {
                    id: row.get(0)?,
                    paper_id: row.get(1)?,
                    question_id: row.get(2)?,
                    question_type: row.get(3)?,
                    answer_payload: row.get(4)?,
                    elapsed_ms: row.get(5)?,
                    is_final_submit: row.get::<_, i32>(6)? != 0,
                    updated_at: row.get(7)?,
                    sync_state: str_to_sync_state(&state_raw),
                    retry_count: row.get(9)?,
                    last_error: row.get(10)?,
                })
            })?;
            let mut items = Vec::new();
            for row in rows {
                items.push(row?);
            }
            Ok(items)
        })
    }

    /// Updates a draft's sync state and optional error message.
    pub fn mark_draft_state(
        &self,
        draft_id: i64,
        state: SyncState,
        last_error: Option<&str>,
    ) -> ZhumaResult<()> {
        let state_str = sync_state_to_str(state);
        self.with_conn(|conn| {
            conn.execute(
                r#"
                UPDATE offline_answer_drafts
                SET sync_state = ?2,
                    retry_count = CASE WHEN ?2 = 'failed' THEN retry_count + 1 ELSE retry_count END,
                    last_error = ?3
                WHERE id = ?1
                "#,
                params![draft_id, state_str, last_error],
            )?;
            Ok(())
        })
    }

    /// Returns a summary of pending/failed drafts for the UI sync badge.
    pub fn sync_queue_summary(&self, is_syncing: bool) -> ZhumaResult<SyncQueueSummary> {
        self.with_conn(|conn| {
            let pending_count: u32 = conn.query_row(
                "SELECT COUNT(*) FROM offline_answer_drafts WHERE sync_state = 'pending'",
                [],
                |r| r.get(0),
            )?;
            let failed_count: u32 = conn.query_row(
                "SELECT COUNT(*) FROM offline_answer_drafts WHERE sync_state = 'failed'",
                [],
                |r| r.get(0),
            )?;
            let last_error: Option<String> = conn
                .query_row(
                    "SELECT last_error FROM offline_answer_drafts WHERE last_error IS NOT NULL ORDER BY updated_at DESC LIMIT 1",
                    [],
                    |r| r.get(0),
                )
                .optional()?;
            let last_synced_at: Option<i64> = conn
                .query_row(
                    "SELECT value FROM schema_meta WHERE key = 'last_synced_at'",
                    [],
                    |r| r.get::<_, String>(0),
                )
                .optional()?
                .and_then(|s| s.parse::<i64>().ok());

            Ok(SyncQueueSummary {
                pending_count,
                failed_count,
                is_syncing,
                last_synced_at,
                last_error,
            })
        })
    }

    /// Computes local cache statistics for the client settings view.
    pub fn cache_stats(&self) -> ZhumaResult<CacheStats> {
        let db_size_bytes = self
            .db_path
            .as_deref()
            .and_then(|p| std::fs::metadata(p).ok())
            .map(|m| m.len())
            .unwrap_or(0);

        self.with_conn(|conn| {
            let statute_version: Option<String> = conn
                .query_row(
                    "SELECT value FROM schema_meta WHERE key = 'statute_version'",
                    [],
                    |r| r.get(0),
                )
                .optional()?;
            let statute_article_count: u64 =
                conn.query_row("SELECT COUNT(*) FROM statutes", [], |r| r.get(0))?;
            let cached_question_count: u64 = conn.query_row(
                "SELECT COUNT(*) FROM cached_entities WHERE namespace = 'question'",
                [],
                |r| r.get(0),
            )?;
            let cached_ware_count: u64 =
                conn.query_row("SELECT COUNT(*) FROM cached_wares", [], |r| r.get(0))?;

            Ok(CacheStats {
                statute_version,
                statute_article_count,
                cached_question_count,
                cached_ware_count,
                db_size_bytes,
            })
        })
    }
}

fn sync_state_to_str(state: SyncState) -> &'static str {
    match state {
        SyncState::Synced => "synced",
        SyncState::Pending => "pending",
        SyncState::Syncing => "syncing",
        SyncState::Failed => "failed",
    }
}

fn str_to_sync_state(raw: &str) -> SyncState {
    match raw {
        "synced" => SyncState::Synced,
        "syncing" => SyncState::Syncing,
        "failed" => SyncState::Failed,
        _ => SyncState::Pending,
    }
}
