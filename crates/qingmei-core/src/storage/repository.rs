use std::path::Path;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use chrono::Utc;
use qingmei_shared::{
    CacheStats, CatalogNode, ClientPreferences, ExercisePaper, LawArticle, LawSearchHit,
    LawSearchQuery, LawTreeNode, OfflineDraftItem, QuestionItem, ReciteCardItem, SyncQueueSummary,
    SyncState,
};
use rusqlite::{params, Connection, OptionalExtension};
use serde::de::DeserializeOwned;
use serde::Serialize;

use crate::error::{QingMeiError, QingMeiResult};
use crate::storage::migrations::run_migrations;

/// Namespace constants for `cached_entities`.
pub const NS_CATALOG: &str = "catalog";
pub const NS_QUESTION: &str = "question";
pub const NS_PAPER: &str = "paper";
pub const NS_PERSONAL_BANK: &str = "personal_bank";
pub const NS_RECITE_CARDS: &str = "recite_cards";
pub const NS_LAW_TREE: &str = "law_tree";

/// Thread-safe handle to the local Zhuma SQLite database (bundled SQLite + FTS5).
#[derive(Clone)]
pub struct QingMeiDatabase {
    conn: Arc<Mutex<Connection>>,
    db_path: Option<String>,
}

impl std::fmt::Debug for QingMeiDatabase {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("QingMeiDatabase")
            .field("db_path", &self.db_path)
            .finish()
    }
}

impl QingMeiDatabase {
    /// Opens or creates a persistent SQLite database at `path` and runs migrations.
    pub fn open(path: impl AsRef<Path>) -> QingMeiResult<Self> {
        let path_ref = path.as_ref();
        if let Some(parent) = path_ref.parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent)?;
            }
        }
        let conn = Connection::open(path_ref)?;
        conn.busy_timeout(Duration::from_secs(5))?;
        conn.execute_batch("PRAGMA busy_timeout = 5000; PRAGMA synchronous = NORMAL;")?;
        run_migrations(&conn)?;
        Ok(Self {
            conn: Arc::new(Mutex::new(conn)),
            db_path: Some(path_ref.to_string_lossy().into_owned()),
        })
    }

    /// Opens an ephemeral in-memory SQLite database (useful for unit tests).
    pub fn open_in_memory() -> QingMeiResult<Self> {
        let conn = Connection::open_in_memory()?;
        conn.busy_timeout(Duration::from_secs(5))?;
        conn.execute_batch("PRAGMA busy_timeout = 5000; PRAGMA synchronous = NORMAL;")?;
        run_migrations(&conn)?;
        Ok(Self {
            conn: Arc::new(Mutex::new(conn)),
            db_path: None,
        })
    }

    pub(crate) fn with_conn<T>(
        &self,
        f: impl FnOnce(&Connection) -> QingMeiResult<T>,
    ) -> QingMeiResult<T> {
        let guard = self
            .conn
            .lock()
            .map_err(|e| QingMeiError::Storage(format!("database mutex poisoned: {e}")))?;
        f(&guard)
    }

    pub(crate) fn with_conn_mut<T>(
        &self,
        f: impl FnOnce(&mut Connection) -> QingMeiResult<T>,
    ) -> QingMeiResult<T> {
        let mut guard = self
            .conn
            .lock()
            .map_err(|e| QingMeiError::Storage(format!("database mutex poisoned: {e}")))?;
        f(&mut guard)
    }

    /// Loads saved local client preferences, returning defaults if none are stored yet.
    pub fn get_preferences(&self) -> QingMeiResult<ClientPreferences> {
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
    pub fn save_preferences(&self, prefs: &ClientPreferences) -> QingMeiResult<()> {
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
    ) -> QingMeiResult<()> {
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
    ) -> QingMeiResult<Option<String>> {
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

    /// Removes a single cached JSON entry from `cached_entities`.
    pub fn delete_cached_json(&self, namespace: &str, entity_key: &str) -> QingMeiResult<()> {
        self.with_conn(|conn| {
            conn.execute(
                "DELETE FROM cached_entities WHERE namespace = ?1 AND entity_key = ?2",
                params![namespace, entity_key],
            )?;
            Ok(())
        })
    }

    /// Flushes and truncates the SQLite WAL journal into the main database file.
    pub fn checkpoint_truncate(&self) -> QingMeiResult<()> {
        self.with_conn(|conn| {
            conn.execute_batch("PRAGMA wal_checkpoint(TRUNCATE);")?;
            Ok(())
        })
    }

    /// Writes a self-contained, transactionally consistent snapshot of this database
    /// (including all committed WAL frames) to `dest` via SQLite `VACUUM INTO`.
    pub fn vacuum_into(&self, dest: &Path) -> QingMeiResult<()> {
        let dest_str = dest.to_str().ok_or_else(|| {
            QingMeiError::Storage("VACUUM INTO requires a valid UTF-8 destination path".into())
        })?;
        self.with_conn(|conn| {
            conn.execute("VACUUM INTO ?1", params![dest_str])?;
            Ok(())
        })
    }

    /// Stores a typed serializable value in `cached_entities`.
    pub fn put_cached_entity<T: Serialize>(
        &self,
        namespace: &str,
        entity_key: &str,
        value: &T,
    ) -> QingMeiResult<()> {
        let payload = serde_json::to_string(value)?;
        self.put_cached_json(namespace, entity_key, &payload)
    }

    /// Loads a typed deserializable value from `cached_entities`.
    pub fn get_cached_entity<T: DeserializeOwned>(
        &self,
        namespace: &str,
        entity_key: &str,
    ) -> QingMeiResult<Option<T>> {
        match self.get_cached_json(namespace, entity_key)? {
            Some(raw) => Ok(Some(serde_json::from_str(&raw)?)),
            None => Ok(None),
        }
    }

    /// Caches a catalog tree snapshot.
    pub fn cache_catalog(&self, cache_key: &str, nodes: &[CatalogNode]) -> QingMeiResult<()> {
        self.put_cached_entity(NS_CATALOG, cache_key, &nodes)
    }

    /// Retrieves a cached catalog tree snapshot.
    pub fn get_cached_catalog(&self, cache_key: &str) -> QingMeiResult<Option<Vec<CatalogNode>>> {
        self.get_cached_entity(NS_CATALOG, cache_key)
    }

    /// Caches a single question for offline review/export.
    pub fn cache_question(&self, question: &QuestionItem) -> QingMeiResult<()> {
        self.put_cached_entity(NS_QUESTION, &question.id, question)
    }

    /// Retrieves a cached question by ID.
    pub fn get_cached_question(&self, question_id: &str) -> QingMeiResult<Option<QuestionItem>> {
        self.get_cached_entity(NS_QUESTION, question_id)
    }

    /// Caches an exercise paper and indexes each of its questions atomically in a single transaction.
    pub fn cache_paper(&self, paper: &ExercisePaper) -> QingMeiResult<()> {
        let paper_payload = serde_json::to_string(paper)?;
        let mut question_payloads: Vec<(&str, String)> = Vec::with_capacity(paper.questions.len());
        for q in &paper.questions {
            question_payloads.push((q.id.as_str(), serde_json::to_string(q)?));
        }
        let now = Utc::now().timestamp_millis();

        self.with_conn_mut(|conn| {
            let tx = conn.transaction()?;
            {
                let mut stmt = tx.prepare_cached(
                    "INSERT OR REPLACE INTO cached_entities (namespace, entity_key, json_payload, updated_at) VALUES (?1, ?2, ?3, ?4)",
                )?;
                stmt.execute(params![NS_PAPER, paper.paper_id, paper_payload, now])?;
                for (qid, payload) in &question_payloads {
                    stmt.execute(params![NS_QUESTION, qid, payload, now])?;
                }
            }
            tx.commit()?;
            Ok(())
        })
    }

    /// Retrieves a cached exercise paper.
    pub fn get_cached_paper(&self, paper_id: &str) -> QingMeiResult<Option<ExercisePaper>> {
        self.get_cached_entity(NS_PAPER, paper_id)
    }

    /// Caches a batch of recite cards for a subject.
    pub fn cache_recite_cards(
        &self,
        subject_id: &str,
        cards: &[ReciteCardItem],
    ) -> QingMeiResult<()> {
        self.put_cached_entity(NS_RECITE_CARDS, subject_id, &cards)
    }

    /// Retrieves cached recite cards for a subject.
    pub fn get_cached_recite_cards(
        &self,
        subject_id: &str,
    ) -> QingMeiResult<Option<Vec<ReciteCardItem>>> {
        self.get_cached_entity(NS_RECITE_CARDS, subject_id)
    }

    /// Caches the hierarchical electronic statute catalog tree.
    pub fn cache_law_tree(&self, tree: &[LawTreeNode]) -> QingMeiResult<()> {
        self.put_cached_entity(NS_LAW_TREE, "root", &tree)
    }

    /// Retrieves the cached electronic statute catalog tree.
    pub fn get_cached_law_tree(&self) -> QingMeiResult<Option<Vec<LawTreeNode>>> {
        self.get_cached_entity(NS_LAW_TREE, "root")
    }

    /// Lists stored statute articles for a given `law_id` (optionally filtered by `chapter_title`).
    pub fn list_statutes_by_law(
        &self,
        law_id: &str,
        chapter_title: Option<&str>,
        offset: u32,
        limit: u32,
    ) -> QingMeiResult<Vec<LawArticle>> {
        let limit = if limit == 0 { 100 } else { limit.min(500) };
        let chapter_filter = chapter_title.map(str::trim).filter(|s| !s.is_empty());

        self.with_conn(|conn| {
            let mut articles = Vec::new();
            if let Some(ch) = chapter_filter {
                let mut stmt = conn.prepare(
                    r#"
                    SELECT id, law_id, law_title, chapter_title, article_no, title, content, content_html, sort_order
                    FROM statutes
                    WHERE law_id = ?1 AND (chapter_title = ?2 OR chapter_title LIKE ?3 ESCAPE '\')
                    ORDER BY sort_order ASC, id ASC
                    LIMIT ?4 OFFSET ?5
                    "#,
                )?;
                let escaped_ch = escape_like_pattern(ch);
                let like = format!("%{escaped_ch}%");
                let rows = stmt.query_map(params![law_id, ch, like, limit, offset], |row| {
                    Ok(LawArticle {
                        id: row.get(0)?,
                        law_id: row.get(1)?,
                        law_title: row.get(2)?,
                        chapter_title: row.get(3)?,
                        article_no: row.get(4)?,
                        title: row.get(5)?,
                        content: row.get(6)?,
                        content_html: row.get(7)?,
                        sort_order: row.get(8)?,
                    })
                })?;
                for r in rows {
                    articles.push(r?);
                }
            } else {
                let mut stmt = conn.prepare(
                    r#"
                    SELECT id, law_id, law_title, chapter_title, article_no, title, content, content_html, sort_order
                    FROM statutes
                    WHERE law_id = ?1
                    ORDER BY sort_order ASC, id ASC
                    LIMIT ?2 OFFSET ?3
                    "#,
                )?;
                let rows = stmt.query_map(params![law_id, limit, offset], |row| {
                    Ok(LawArticle {
                        id: row.get(0)?,
                        law_id: row.get(1)?,
                        law_title: row.get(2)?,
                        chapter_title: row.get(3)?,
                        article_no: row.get(4)?,
                        title: row.get(5)?,
                        content: row.get(6)?,
                        content_html: row.get(7)?,
                        sort_order: row.get(8)?,
                    })
                })?;
                for r in rows {
                    articles.push(r?);
                }
            }
            Ok(articles)
        })
    }

    /// Builds a fallback `Law -> Chapter` tree directly from local `statutes` rows when no
    /// cached `laws/listV2` tree is stored yet.
    pub fn build_fallback_law_tree(&self) -> QingMeiResult<Vec<LawTreeNode>> {
        self.with_conn(|conn| {
            let mut stmt = conn.prepare(
                r#"
                SELECT law_id, law_title, COALESCE(chapter_title, ''), COUNT(*)
                FROM statutes
                GROUP BY law_id, law_title, COALESCE(chapter_title, '')
                ORDER BY MIN(sort_order) ASC, law_id ASC
                "#,
            )?;
            let mut law_order: Vec<String> = Vec::new();
            let mut law_map: std::collections::HashMap<String, LawTreeNode> =
                std::collections::HashMap::new();
            let rows = stmt.query_map([], |row| {
                Ok((
                    row.get::<_, String>(0)?,
                    row.get::<_, String>(1)?,
                    row.get::<_, String>(2)?,
                    row.get::<_, u32>(3)?,
                ))
            })?;
            for r in rows {
                let (law_id, law_title, chapter_title, cnt) = r?;
                let entry = law_map.entry(law_id.clone()).or_insert_with(|| {
                    law_order.push(law_id.clone());
                    LawTreeNode {
                        id: law_id.clone(),
                        parent_id: None,
                        title: law_title,
                        category: Some("本地已同步法条".to_owned()),
                        node_type: 1,
                        article_count: 0,
                        children: Vec::new(),
                    }
                });
                entry.article_count += cnt;
                if !chapter_title.is_empty() {
                    let ch_id = format!("{}::{}", law_id, chapter_title);
                    entry.children.push(LawTreeNode {
                        id: ch_id,
                        parent_id: Some(law_id),
                        title: chapter_title,
                        category: entry.category.clone(),
                        node_type: 2,
                        article_count: cnt,
                        children: Vec::new(),
                    });
                }
            }
            Ok(law_order
                .into_iter()
                .filter_map(|id| law_map.remove(&id))
                .collect())
        })
    }

    /// Returns the stored local statute version string, if any.
    pub fn get_statute_version(&self) -> QingMeiResult<Option<String>> {
        self.with_conn(|conn| {
            let v = conn
                .query_row(
                    "SELECT value FROM schema_meta WHERE key = 'statute_version'",
                    [],
                    |r| r.get(0),
                )
                .optional()?;
            Ok(v)
        })
    }

    /// Returns `(statute_version, distinct_law_count, total_article_count)` from local SQLite.
    pub fn statute_summary(&self) -> QingMeiResult<(Option<String>, u32, u32)> {
        self.with_conn(|conn| {
            let version: Option<String> = conn
                .query_row(
                    "SELECT value FROM schema_meta WHERE key = 'statute_version'",
                    [],
                    |r| r.get(0),
                )
                .optional()?;
            let total_laws: u32 =
                conn.query_row("SELECT COUNT(DISTINCT law_id) FROM statutes", [], |r| {
                    r.get(0)
                })?;
            let total_articles: u32 =
                conn.query_row("SELECT COUNT(*) FROM statutes", [], |r| r.get(0))?;
            Ok((version, total_laws, total_articles))
        })
    }

    /// Records a downloaded PDF/handout ware in `cached_wares`.
    pub fn upsert_cached_ware(
        &self,
        ware_id: &str,
        lesson_id: &str,
        title: &str,
        file_url: &str,
        local_path: &str,
    ) -> QingMeiResult<()> {
        let now = Utc::now().timestamp_millis();
        self.with_conn(|conn| {
            conn.execute(
                r#"
                INSERT OR REPLACE INTO cached_wares (ware_id, lesson_id, title, file_url, local_path, updated_at)
                VALUES (?1, ?2, ?3, ?4, ?5, ?6)
                "#,
                params![ware_id, lesson_id, title, file_url, local_path, now],
            )?;
            Ok(())
        })
    }

    /// Returns the cached local file path for a ware if recorded and still present on disk.
    pub fn get_cached_ware_path(&self, ware_id: &str) -> QingMeiResult<Option<String>> {
        let maybe_path: Option<String> = self.with_conn(|conn| {
            let path = conn
                .query_row(
                    "SELECT local_path FROM cached_wares WHERE ware_id = ?1",
                    params![ware_id],
                    |r| r.get(0),
                )
                .optional()?;
            Ok(path)
        })?;
        Ok(maybe_path.filter(|p| Path::new(p).exists()))
    }

    /// Clears offline caches (`cached_entities`, `cached_wares` + disk files, and `statutes`),
    /// while preserving `local_preferences` and unsynced `offline_answer_drafts`.
    pub fn clear_cache(&self) -> QingMeiResult<CacheStats> {
        let ware_paths: Vec<String> = self.with_conn(|conn| {
            let mut stmt = conn.prepare("SELECT local_path FROM cached_wares")?;
            let rows = stmt
                .query_map([], |r| r.get::<_, String>(0))?
                .filter_map(Result::ok)
                .collect();
            Ok(rows)
        })?;

        for p in ware_paths {
            let _ = std::fs::remove_file(p);
        }

        self.with_conn_mut(|conn| {
            let tx = conn.transaction()?;
            tx.execute("DELETE FROM cached_entities", [])?;
            tx.execute("DELETE FROM cached_wares", [])?;
            tx.execute("DELETE FROM statutes", [])?;
            tx.execute("DELETE FROM statutes_fts", [])?;
            tx.execute(
                "DELETE FROM schema_meta WHERE key IN ('statute_version', 'statute_updated_at')",
                [],
            )?;
            tx.commit()?;
            Ok(())
        })?;

        self.cache_stats()
    }

    /// Replaces the local statute catalog and rebuilds the CJK-friendly SQLite FTS5 index atomically.
    ///
    /// Deduplicates articles by `id` (last entry wins) before insertion so `statutes_fts`
    /// never accumulates duplicate rows for the same `article_id`.
    pub fn replace_statutes(&self, version: &str, articles: &[LawArticle]) -> QingMeiResult<usize> {
        let mut last_index_by_id =
            std::collections::HashMap::<&str, usize>::with_capacity(articles.len());
        for (idx, art) in articles.iter().enumerate() {
            last_index_by_id.insert(art.id.as_str(), idx);
        }
        let deduped: Vec<&LawArticle> = articles
            .iter()
            .enumerate()
            .filter(|(idx, art)| last_index_by_id.get(art.id.as_str()) == Some(idx))
            .map(|(_, art)| art)
            .collect();

        let now = Utc::now().timestamp_millis().to_string();
        self.with_conn_mut(|conn| {
            let tx = conn.transaction()?;
            tx.execute("DELETE FROM statutes", [])?;
            tx.execute("DELETE FROM statutes_fts", [])?;

            {
                let mut insert_statute = tx.prepare(
                    r#"
                    INSERT OR REPLACE INTO statutes (
                        id, law_id, law_title, chapter_title, article_no,
                        title, content, content_html, sort_order
                    ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)
                    "#,
                )?;
                let mut insert_fts = tx.prepare(
                    r#"
                    INSERT INTO statutes_fts (article_id, law_title, chapter_title, article_no, content)
                    VALUES (?1, ?2, ?3, ?4, ?5)
                    "#,
                )?;

                for art in &deduped {
                    insert_statute.execute(params![
                        art.id,
                        art.law_id,
                        art.law_title,
                        art.chapter_title,
                        art.article_no,
                        art.title,
                        art.content,
                        art.content_html,
                        art.sort_order,
                    ])?;

                    let fts_law_title = segment_for_fts(&art.law_title);
                    let fts_chapter = art
                        .chapter_title
                        .as_deref()
                        .map(segment_for_fts)
                        .unwrap_or_default();
                    let fts_article_no = segment_for_fts(&art.article_no);
                    let fts_content = segment_for_fts(&art.content);

                    insert_fts.execute(params![
                        art.id,
                        fts_law_title,
                        fts_chapter,
                        fts_article_no,
                        fts_content,
                    ])?;
                }
            }

            tx.execute(
                "INSERT OR REPLACE INTO schema_meta (key, value) VALUES ('statute_version', ?1)",
                params![version],
            )?;
            tx.execute(
                "INSERT OR REPLACE INTO schema_meta (key, value) VALUES ('statute_updated_at', ?1)",
                params![now],
            )?;
            tx.commit()?;
            Ok(deduped.len())
        })
    }

    /// Runs a multi-keyword space-separated FTS5 search against local statutes with highlighted snippets.
    ///
    /// Supports CJK/Chinese phrases of any length (1, 2, 3+ chars) and alphanumeric tokens
    /// separated by ASCII or full-width spaces.
    pub fn search_statutes(&self, query: &LawSearchQuery) -> QingMeiResult<Vec<LawSearchHit>> {
        let limit = if query.limit == 0 { 50 } else { query.limit };
        let offset = query.offset;
        let terms: Vec<String> = query
            .keywords
            .split(|c: char| c.is_whitespace() || c == '\u{3000}')
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(str::to_owned)
            .collect();

        if terms.is_empty() {
            if let Some(ref law_id) = query.law_id {
                return self.with_conn(|conn| {
                    let mut stmt = conn.prepare(
                        r#"
                        SELECT id, law_id, law_title, chapter_title, article_no, content
                        FROM statutes
                        WHERE law_id = ?1
                        ORDER BY sort_order ASC, id ASC
                        LIMIT ?2 OFFSET ?3
                        "#,
                    )?;
                    let rows = stmt.query_map(params![law_id, limit, offset], |row| {
                        let content: String = row.get(5)?;
                        Ok(LawSearchHit {
                            article_id: row.get(0)?,
                            law_id: row.get(1)?,
                            law_title: row.get(2)?,
                            chapter_title: row.get(3)?,
                            article_no: row.get(4)?,
                            snippet_html: build_highlighted_snippet(&content, &[]),
                            content_html: highlight_terms_html(&content, &[])
                                .replace('\n', "<br/>"),
                            matched_terms: Vec::new(),
                            rank: 0.0,
                        })
                    })?;
                    let mut hits = Vec::new();
                    for row in rows {
                        hits.push(row?);
                    }
                    Ok(hits)
                });
            }
            return Ok(Vec::new());
        }

        let Some(fts_match) = build_fts_match_expression(&terms) else {
            return Ok(Vec::new());
        };

        self.with_conn(|conn| {
            let mut stmt = conn.prepare(
                r#"
                SELECT s.id, s.law_id, s.law_title, s.chapter_title, s.article_no, s.content,
                       bm25(statutes_fts) AS rank
                FROM statutes_fts
                INNER JOIN statutes s ON s.id = statutes_fts.article_id
                WHERE statutes_fts MATCH ?1
                  AND (?2 IS NULL OR s.law_id = ?2)
                ORDER BY rank ASC, s.sort_order ASC
                LIMIT ?3 OFFSET ?4
                "#,
            )?;

            let rows = stmt.query_map(params![fts_match, query.law_id, limit, offset], |row| {
                let article_id: String = row.get(0)?;
                let law_id: String = row.get(1)?;
                let law_title: String = row.get(2)?;
                let chapter_title: Option<String> = row.get(3)?;
                let article_no: String = row.get(4)?;
                let content: String = row.get(5)?;
                let rank: f64 = row.get(6)?;

                let snippet_html = build_highlighted_snippet(&content, &terms);
                let content_html = highlight_terms_html(&content, &terms).replace('\n', "<br/>");
                let matched_terms: Vec<String> = terms
                    .iter()
                    .filter(|term| {
                        contains_ci(&content, term)
                            || contains_ci(&law_title, term)
                            || contains_ci(&article_no, term)
                            || chapter_title
                                .as_deref()
                                .is_some_and(|c| contains_ci(c, term))
                    })
                    .cloned()
                    .collect();

                Ok(LawSearchHit {
                    article_id,
                    law_id,
                    law_title,
                    chapter_title,
                    article_no,
                    snippet_html,
                    content_html,
                    matched_terms,
                    rank,
                })
            })?;

            let mut hits = Vec::new();
            for row in rows {
                hits.push(row?);
            }
            Ok(hits)
        })
    }

    /// Upserts an offline answer draft into the sync queue (merging by paper/question/submit flag).
    pub fn upsert_offline_draft(&self, draft: &OfflineDraftItem) -> QingMeiResult<i64> {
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
                    elapsed_ms, is_final_submit, updated_at, sync_state, retry_count, last_error, next_retry_at
                ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, 0)
                ON CONFLICT(paper_id, question_id, is_final_submit) DO UPDATE SET
                    question_type = excluded.question_type,
                    answer_payload = excluded.answer_payload,
                    elapsed_ms = excluded.elapsed_ms,
                    updated_at = excluded.updated_at,
                    sync_state = excluded.sync_state,
                    retry_count = excluded.retry_count,
                    last_error = excluded.last_error,
                    next_retry_at = 0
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

    /// Lists pending or failed offline drafts ordered oldest-first (answer drafts before final submits).
    pub fn list_pending_drafts(&self) -> QingMeiResult<Vec<OfflineDraftItem>> {
        self.with_conn(|conn| {
            let mut stmt = conn.prepare(
                r#"
                SELECT id, paper_id, question_id, question_type, answer_payload,
                       elapsed_ms, is_final_submit, updated_at, sync_state, retry_count, last_error
                FROM offline_answer_drafts
                WHERE sync_state IN ('pending', 'failed')
                ORDER BY updated_at ASC, is_final_submit ASC, id ASC
                "#,
            )?;
            let rows = stmt.query_map([], map_draft_row)?;
            let mut items = Vec::new();
            for row in rows {
                items.push(row?);
            }
            Ok(items)
        })
    }

    /// Lists drafts ready to be replayed at `now_ms` (honoring exponential backoff `next_retry_at`).
    pub fn list_eligible_drafts(&self, now_ms: i64) -> QingMeiResult<Vec<OfflineDraftItem>> {
        self.with_conn(|conn| {
            let mut stmt = conn.prepare(
                r#"
                SELECT id, paper_id, question_id, question_type, answer_payload,
                       elapsed_ms, is_final_submit, updated_at, sync_state, retry_count, last_error
                FROM offline_answer_drafts
                WHERE sync_state IN ('pending', 'failed')
                  AND next_retry_at <= ?1
                ORDER BY updated_at ASC, is_final_submit ASC, id ASC
                "#,
            )?;
            let rows = stmt.query_map(params![now_ms], map_draft_row)?;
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
    ) -> QingMeiResult<()> {
        self.mark_draft_state_with_backoff(draft_id, state, last_error, 0)
    }

    /// Updates a draft's sync state, error message, and next retry epoch ms.
    pub fn mark_draft_state_with_backoff(
        &self,
        draft_id: i64,
        state: SyncState,
        last_error: Option<&str>,
        next_retry_at: i64,
    ) -> QingMeiResult<()> {
        let state_str = sync_state_to_str(state);
        self.with_conn(|conn| {
            conn.execute(
                r#"
                UPDATE offline_answer_drafts
                SET sync_state = ?2,
                    retry_count = CASE WHEN ?2 = 'failed' THEN retry_count + 1 ELSE retry_count END,
                    last_error = ?3,
                    next_retry_at = ?4
                WHERE id = ?1
                "#,
                params![draft_id, state_str, last_error, next_retry_at],
            )?;
            Ok(())
        })
    }

    /// Resets any stale `'syncing'` offline drafts back to `'pending'` (crash / future-cancellation recovery).
    pub fn reset_stale_syncing_drafts(&self) -> QingMeiResult<usize> {
        self.with_conn(|conn| {
            let changed = conn.execute(
                "UPDATE offline_answer_drafts SET sync_state = 'pending' WHERE sync_state = 'syncing'",
                [],
            )?;
            Ok(changed)
        })
    }

    /// Marks all drafts belonging to a paper as `Synced` (used after an immediate final submit succeeds).
    pub fn mark_paper_drafts_synced(&self, paper_id: &str) -> QingMeiResult<()> {
        self.with_conn(|conn| {
            conn.execute(
                r#"
                UPDATE offline_answer_drafts
                SET sync_state = 'synced', last_error = NULL, next_retry_at = 0
                WHERE paper_id = ?1
                "#,
                params![paper_id],
            )?;
            Ok(())
        })
    }

    /// Updates the `last_synced_at` metadata timestamp in `schema_meta`.
    pub fn set_last_synced_at(&self, timestamp_ms: i64) -> QingMeiResult<()> {
        self.with_conn(|conn| {
            conn.execute(
                "INSERT OR REPLACE INTO schema_meta (key, value) VALUES ('last_synced_at', ?1)",
                params![timestamp_ms.to_string()],
            )?;
            Ok(())
        })
    }

    /// Returns a summary of pending/failed drafts for the UI sync badge.
    pub fn sync_queue_summary(&self, is_syncing: bool) -> QingMeiResult<SyncQueueSummary> {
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
    pub fn cache_stats(&self) -> QingMeiResult<CacheStats> {
        let db_size_bytes = self
            .db_path
            .as_deref()
            .map(|p| {
                let main = std::fs::metadata(p).map(|m| m.len()).unwrap_or(0);
                let wal = std::fs::metadata(format!("{p}-wal"))
                    .map(|m| m.len())
                    .unwrap_or(0);
                let shm = std::fs::metadata(format!("{p}-shm"))
                    .map(|m| m.len())
                    .unwrap_or(0);
                main.saturating_add(wal).saturating_add(shm)
            })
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

fn map_draft_row(row: &rusqlite::Row<'_>) -> rusqlite::Result<OfflineDraftItem> {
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

/// Returns `true` for CJK / Han / Kana / Hangul ideographs that have no spaces between characters.
fn is_cjk_char(c: char) -> bool {
    matches!(
        c as u32,
        0x3400..=0x4DBF
            | 0x4E00..=0x9FFF
            | 0xF900..=0xFAFF
            | 0x20000..=0x2A6DF
            | 0x2A700..=0x2B73F
            | 0x2B740..=0x2B81F
            | 0x3040..=0x30FF
            | 0xAC00..=0xD7AF
    )
}

/// Segments text for SQLite FTS5 `unicode61` indexing so CJK characters are indexed
/// individually (enabling exact 1/2/N-character CJK phrase queries) while ASCII
/// words and numbers remain contiguous tokens.
pub(crate) fn segment_for_fts(input: &str) -> String {
    let mut out = String::with_capacity(input.len() * 2);
    let mut prev_was_alnum = false;
    for ch in input.chars() {
        if is_cjk_char(ch) {
            if !out.is_empty() && !out.ends_with(' ') {
                out.push(' ');
            }
            out.push(ch);
            out.push(' ');
            prev_was_alnum = false;
        } else if ch.is_alphanumeric() {
            if !prev_was_alnum && !out.is_empty() && !out.ends_with(' ') {
                out.push(' ');
            }
            for lc in ch.to_lowercase() {
                out.push(lc);
            }
            prev_was_alnum = true;
        } else {
            if !out.is_empty() && !out.ends_with(' ') {
                out.push(' ');
            }
            prev_was_alnum = false;
        }
    }
    out.trim().to_owned()
}

fn build_fts_match_expression(terms: &[String]) -> Option<String> {
    let mut clauses = Vec::new();
    for term in terms {
        let seg = segment_for_fts(term);
        if seg.is_empty() {
            continue;
        }
        let escaped = seg.replace('"', "\"\"");
        clauses.push(format!("\"{escaped}\""));
    }
    if clauses.is_empty() {
        None
    } else {
        Some(clauses.join(" AND "))
    }
}

fn escape_like_pattern(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        match ch {
            '\\' | '%' | '_' => {
                out.push('\\');
                out.push(ch);
            }
            _ => out.push(ch),
        }
    }
    out
}

fn contains_ci(haystack: &str, needle: &str) -> bool {
    if needle.is_empty() {
        return false;
    }
    if haystack.is_ascii() && needle.is_ascii() {
        return haystack
            .as_bytes()
            .windows(needle.len())
            .any(|w| w.eq_ignore_ascii_case(needle.as_bytes()));
    }
    haystack.to_lowercase().contains(&needle.to_lowercase())
}

fn escape_html(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for ch in text.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            _ => out.push(ch),
        }
    }
    out
}

/// Builds a compact HTML-escaped snippet around the earliest matching term with `<mark>` highlights.
fn build_highlighted_snippet(content: &str, terms: &[String]) -> String {
    const WINDOW_CHARS: usize = 160;
    let chars: Vec<char> = content.chars().collect();
    if chars.is_empty() {
        return String::new();
    }

    let lower_chars: Vec<char> = chars.iter().flat_map(|c| c.to_lowercase()).collect();
    let mut first_char_match: Option<usize> = None;
    if lower_chars.len() == chars.len() {
        for term in terms {
            let needle: Vec<char> = term.chars().flat_map(|c| c.to_lowercase()).collect();
            if needle.is_empty() || needle.len() > lower_chars.len() {
                continue;
            }
            if let Some(pos) = lower_chars
                .windows(needle.len())
                .position(|w| w == needle.as_slice())
            {
                first_char_match = Some(match first_char_match {
                    Some(prev) => prev.min(pos),
                    None => pos,
                });
            }
        }
    }

    let match_char_idx = first_char_match.unwrap_or(0);

    let start = match_char_idx.saturating_sub(40);
    let end = (start + WINDOW_CHARS).min(chars.len());
    let mut excerpt: String = chars[start..end].iter().collect();
    if start > 0 {
        excerpt.insert(0, '…');
    }
    if end < chars.len() {
        excerpt.push('…');
    }

    highlight_terms_html(&excerpt, terms)
}

fn highlight_terms_html(text: &str, terms: &[String]) -> String {
    if terms.is_empty() {
        return escape_html(text);
    }

    // Collect non-overlapping byte intervals in `text` for case-insensitive matches.
    let mut sorted_terms: Vec<&str> = terms
        .iter()
        .map(String::as_str)
        .filter(|t| !t.is_empty())
        .collect();
    sorted_terms.sort_by_key(|t| std::cmp::Reverse(t.len()));

    let chars: Vec<(usize, char)> = text.char_indices().collect();
    let lower_chars: Vec<char> = text.chars().flat_map(|c| c.to_lowercase()).collect();
    // Only use char-indexed matching when 1-to-1 lowercase length holds (true for CJK + ASCII)
    if lower_chars.len() != chars.len() {
        return escape_html(text);
    }

    let mut marked = vec![false; chars.len()];
    for term in sorted_terms {
        let needle: Vec<char> = term.chars().flat_map(|c| c.to_lowercase()).collect();
        if needle.is_empty() || needle.len() > lower_chars.len() {
            continue;
        }
        let mut i = 0;
        while i + needle.len() <= lower_chars.len() {
            if lower_chars[i..i + needle.len()] == needle[..] {
                for m in &mut marked[i..i + needle.len()] {
                    *m = true;
                }
                i += needle.len();
            } else {
                i += 1;
            }
        }
    }

    let mut out = String::with_capacity(text.len() + 32);
    let mut in_mark = false;
    for (idx, &(_, ch)) in chars.iter().enumerate() {
        if marked[idx] && !in_mark {
            out.push_str("<mark>");
            in_mark = true;
        } else if !marked[idx] && in_mark {
            out.push_str("</mark>");
            in_mark = false;
        }
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            _ => out.push(ch),
        }
    }
    if in_mark {
        out.push_str("</mark>");
    }
    out
}
