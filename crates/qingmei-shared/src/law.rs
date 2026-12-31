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
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SujiCatalogItem {
    pub id: String,
    pub parent_id: Option<String>,
    pub question_type_id: Option<String>,
    pub title: String,
    pub total_count: u32,
    pub done_count: u32,
    pub accuracy_percent: f32,
    pub has_children: bool,
    pub children: Vec<SujiCatalogItem>,
}

/// Highlighted text segment inside Suji shorthand stem or reference answer.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SujiKeywordSegment {
    pub text: String,
    pub is_keyword: bool,
}

/// Knowledge point / testing centre attached to a Suji card.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SujiTestingCentre {
    pub name: String,
    pub path: Option<String>,
    pub frequency: Option<u32>,
}

/// Last practiced Suji chapter returned by `getAnswerByTypeId`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SujiLastPractice {
    pub catalog_id: String,
    pub catalog_name: String,
    pub question_type_id: Option<String>,
    pub done_count: u32,
    pub total_count: u32,
}

/// Overview dashboard for the Suji shorthand practice system (`kindId=3`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SujiOverview {
    pub sum_answer_num: u64,
    pub today_answer_num: u64,
    pub accuracy_percent: f32,
    pub fault_num: u64,
    pub collect_num: u64,
    pub note_num: u64,
    pub question_type_id: Option<String>,
    pub last_practice: Option<SujiLastPractice>,
    pub catalogs: Vec<SujiCatalogItem>,
}

/// Suji quick-memory practice item (`kindId=3`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SujiCardItem {
    pub id: String,
    pub catalog_id: String,
    pub catalog_name: Option<String>,
    pub answer_session_id: Option<String>,
    pub answer_type: Option<String>,
    pub kind: Option<i32>,
    pub question_type_id: Option<String>,
    pub full_mark: Option<f32>,
    pub testing_centre_one: Option<String>,
    pub testing_centre_two: Option<String>,
    pub prompt_html: String,
    pub answer_html: String,
    pub question_segments: Vec<SujiKeywordSegment>,
    pub right_answer_segments: Vec<SujiKeywordSegment>,
    /// Upstream true/false code: `"02"` = 正确 (True), `"01"` = 错误 (False).
    pub correct_code: String,
    pub keywords: Vec<String>,
    pub user_answer_count: u32,
    pub global_accuracy_percent: f32,
    pub global_answer_count: u64,
    pub testing_centres: Vec<SujiTestingCentre>,
    pub is_collected: bool,
    pub note_value: Option<String>,
    pub is_grasped: bool,
}

/// Full Suji question set for a catalog or mine bank slice.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SujiQuestionSet {
    pub session_id: String,
    pub answer_type: String,
    pub catalog_id: String,
    pub catalog_name: String,
    pub full_mark: f32,
    pub can_restart_pop: bool,
    pub restart_pop_msg: Option<String>,
    pub cards: Vec<SujiCardItem>,
}

/// Single answer payload item for Suji submission (`question/answer/record/answer`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SujiSubmitAnswerItem {
    pub question_id: String,
    pub kind: i32,
    /// `"02"` = 对 (True), `"01"` = 错 (False).
    pub user_answer: String,
    pub elapsed_time: u32,
}

/// Request to submit Suji shorthand practice answers.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SujiSubmitRequest {
    pub session_id: String,
    pub catalog_id: String,
    pub question_type_id: Option<String>,
    pub answer_type: String,
    pub full_mark: f32,
    pub business_type: crate::common::BusinessType,
    pub answers: Vec<SujiSubmitAnswerItem>,
}

/// Completion stats returned by `catalogImpAnswerStatistics` after Suji submission.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SujiCompletionStats {
    pub is_complete: bool,
    pub parent_name: Option<String>,
    pub catalog_name: Option<String>,
    pub sum_answer_num: u32,
    pub accuracy_percent: f32,
    pub elapsed_time: u32,
}
