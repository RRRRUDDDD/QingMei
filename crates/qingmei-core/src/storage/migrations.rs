use rusqlite::Connection;

use crate::error::QingMeiResult;

const SCHEMA_V1: &str = r#"
CREATE TABLE IF NOT EXISTS schema_meta (
    key TEXT PRIMARY KEY NOT NULL,
    value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS local_preferences (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    json_payload TEXT NOT NULL,
    updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS statutes (
    id TEXT PRIMARY KEY NOT NULL,
    law_id TEXT NOT NULL,
    law_title TEXT NOT NULL,
    chapter_title TEXT,
    article_no TEXT NOT NULL,
    title TEXT,
    content TEXT NOT NULL,
    content_html TEXT,
    sort_order INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_statutes_law_id_order
    ON statutes (law_id, sort_order);

CREATE VIRTUAL TABLE IF NOT EXISTS statutes_fts USING fts5(
    article_id UNINDEXED,
    law_title,
    chapter_title,
    article_no,
    content,
    tokenize = 'unicode61'
);

CREATE TABLE IF NOT EXISTS cached_entities (
    namespace TEXT NOT NULL,
    entity_key TEXT NOT NULL,
    json_payload TEXT NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY (namespace, entity_key)
);

CREATE TABLE IF NOT EXISTS cached_wares (
    ware_id TEXT PRIMARY KEY NOT NULL,
    lesson_id TEXT NOT NULL,
    title TEXT NOT NULL,
    file_url TEXT NOT NULL,
    local_path TEXT NOT NULL,
    updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS offline_answer_drafts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    paper_id TEXT NOT NULL,
    question_id TEXT NOT NULL,
    question_type TEXT,
    answer_payload TEXT NOT NULL,
    elapsed_ms INTEGER NOT NULL DEFAULT 0,
    is_final_submit INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL,
    sync_state TEXT NOT NULL DEFAULT 'pending',
    retry_count INTEGER NOT NULL DEFAULT 0,
    last_error TEXT,
    next_retry_at INTEGER NOT NULL DEFAULT 0,
    UNIQUE(paper_id, question_id, is_final_submit)
);

CREATE INDEX IF NOT EXISTS idx_offline_drafts_state_updated
    ON offline_answer_drafts (sync_state, updated_at);

CREATE INDEX IF NOT EXISTS idx_offline_drafts_eligible
    ON offline_answer_drafts (sync_state, next_retry_at, updated_at);
"#;

/// Applies all idempotent SQLite schema migrations (including FTS5 tables) inside a transaction.
pub fn run_migrations(conn: &Connection) -> QingMeiResult<()> {
    conn.execute_batch(
        "PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON;",
    )?;

    let tx = conn.unchecked_transaction()?;
    tx.execute_batch(SCHEMA_V1)?;

    // Idempotent V2 migration: add `next_retry_at` to existing V1 databases if absent.
    let has_next_retry_at = {
        let mut stmt = tx.prepare("PRAGMA table_info(offline_answer_drafts)")?;
        let cols: Vec<String> = stmt
            .query_map([], |row| row.get::<_, String>(1))?
            .collect::<Result<Vec<_>, _>>()?;
        cols.iter().any(|c| c == "next_retry_at")
    };
    if !has_next_retry_at {
        tx.execute(
            "ALTER TABLE offline_answer_drafts ADD COLUMN next_retry_at INTEGER NOT NULL DEFAULT 0",
            [],
        )?;
    }

    // Idempotent V3 migration: composite index for `list_eligible_drafts`.
    tx.execute(
        "CREATE INDEX IF NOT EXISTS idx_offline_drafts_eligible ON offline_answer_drafts (sync_state, next_retry_at, updated_at)",
        [],
    )?;

    tx.execute(
        "INSERT OR REPLACE INTO schema_meta (key, value) VALUES ('schema_version', '3')",
        [],
    )?;
    tx.commit()?;
    Ok(())
}
