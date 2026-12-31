use serde::{Deserialize, Serialize};

/// Electronic statutes version metadata returned by `lawVersion`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct LawVersionInfo {
    pub version: String,
    pub updated_at: Option<String>,
    pub total_laws: u32,
    pub total_articles: u32,
}

/// Hierarchical statute catalog tree node (法律分类 -> 法律 -> 编/章/节).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct LawTreeNode {
    pub id: String,
    pub parent_id: Option<String>,
    pub title: String,
    pub category: Option<String>,
    /// Upstream node type: 0 = category, 1 = law, 2/3 = book/chapter/section, 4 = leaf articles.
    pub node_type: i32,
    pub article_count: u32,
    pub children: Vec<LawTreeNode>,
}

/// Individual statute article stored in SQLite and indexed in FTS5.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct LawArticle {
    pub id: String,
    pub law_id: String,
    pub law_title: String,
    pub chapter_title: Option<String>,
    pub article_no: String,
    pub title: Option<String>,
    pub content: String,
    pub content_html: Option<String>,
    pub sort_order: i32,
}

/// Multi-keyword space-delimited FTS5 statute search query.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct LawSearchQuery {
    pub keywords: String,
    pub law_id: Option<String>,
    pub limit: u32,
    pub offset: u32,
}

/// Highlighted FTS5 search hit returned from local SQLite statute index.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct LawSearchHit {
    pub article_id: String,
    pub law_id: String,
    pub law_title: String,
    pub chapter_title: Option<String>,
    pub article_no: String,
    pub snippet_html: String,
    pub content_html: String,
    pub matched_terms: Vec<String>,
    pub rank: f64,
}

/// Grasp status for the 985 Fashuo recite cards (背诵卡片).
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum ReciteGraspStatus {
    #[default]
    Unlearned,
    NotGrasped,
    Grasped,
}

/// Overall grasp statistics for 985 recite cards.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct ReciteGraspStats {
    pub total_cards: u32,
    pub grasped_count: u32,
    pub not_grasped_count: u32,
    pub unlearned_count: u32,
    pub important_count: u32,
    pub today_reviewed: u32,
    /// Weekly Mon..Sun grasped card counts (`weekGraspStatistics`).
    pub week_trend: Vec<u32>,
}

/// Subject grouping for 985 recite cards.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct ReciteSubjectGroup {
    pub subject_id: String,
    pub subject_name: String,
    pub question_type_id: Option<String>,
    pub total_cards: u32,
    pub grasped_count: u32,
    pub important_count: u32,
    pub children: Vec<ReciteSubjectGroup>,
}

/// Single 985 recite flashcard.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct ReciteCardItem {
    pub id: String,
    pub answer_id: Option<String>,
    pub business_type: Option<crate::common::BusinessType>,
    pub subject_id: String,
    pub subject_name: String,
    pub chapter_name: Option<String>,
    pub title: String,
    pub front_html: String,
    pub back_html: String,
    pub key_points: Vec<String>,
    pub grasp_status: ReciteGraspStatus,
    pub is_important: bool,
    pub order_index: u32,
}

/// Request to mark a recite card's mastery or importance flag.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct UpdateReciteCardStatusRequest {
    pub card_id: String,
    pub grasp_status: Option<ReciteGraspStatus>,
    pub is_important: Option<bool>,
}

/// Suji (速记刷题) catalog node.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SujiCatalogItem {
    pub id: String,
    pub parent_id: Option<String>,
    pub title: String,
    pub total_count: u32,
    pub done_count: u32,
    pub children: Vec<SujiCatalogItem>,
}

/// Suji quick-memory practice item.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SujiCardItem {
    pub id: String,
    pub catalog_id: String,
    pub prompt_html: String,
    pub answer_html: String,
    pub keywords: Vec<String>,
    pub is_grasped: bool,
}
