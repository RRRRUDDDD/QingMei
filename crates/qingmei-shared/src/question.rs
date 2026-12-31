use serde::{Deserialize, Serialize};

use crate::common::{BusinessType, WrongRemovalRule};

/// Question bank section tabs across Fakao & Fashuo.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum QuestionBankTab {
    #[default]
    FakaoObjective1,
    FakaoObjective2,
    FakaoSubjective,
    FashuoObjective,
    FashuoSubjective,
}

/// Question type / subject entry displayed in the question bank lobby.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QuestionTypeItem {
    pub id: String,
    pub name: String,
    pub kind_id: Option<i32>,
    pub subject_id: Option<String>,
    pub total_count: u32,
    pub done_count: u32,
    pub correct_count: u32,
    pub mastery_rate: f32,
    pub is_subjective: bool,
}

/// Lobby overview for the active business type.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QuestionBankLobby {
    pub business_type: BusinessType,
    pub tabs: Vec<QuestionBankTab>,
    pub subjects: Vec<QuestionTypeItem>,
    pub continue_paper_id: Option<String>,
    pub continue_paper_title: Option<String>,
}

/// Practice catalog browsing mode.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum CatalogMode {
    #[default]
    KnowledgeNetwork,
    Chapter,
}

/// Recursive catalog / knowledge-point tree node.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct CatalogNode {
    pub id: String,
    pub parent_id: Option<String>,
    pub question_type_id: Option<String>,
    pub name: String,
    pub level: u32,
    pub total_count: u32,
    pub done_count: u32,
    pub correct_count: u32,
    pub mastery_rate: f32,
    pub has_children: bool,
    pub children: Vec<CatalogNode>,
}

/// Practice configuration options selected before starting a drill.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase", default)]
pub struct PracticeSettings {
    pub question_count: u32,
    pub start_year: Option<u32>,
    pub end_year: Option<u32>,
    pub difficulty: Option<String>,
    pub exclude_done: bool,
    pub only_wrong: bool,
    pub deduplicate_knowledge: bool,
    pub kind_id: Option<i32>,
    pub code: Option<i32>,
    pub question_type_id: Option<String>,
    pub single_question_mode: bool,
}

impl Default for PracticeSettings {
    fn default() -> Self {
        Self {
            question_count: 15,
            start_year: None,
            end_year: None,
            difficulty: None,
            exclude_done: false,
            only_wrong: false,
            deduplicate_knowledge: false,
            kind_id: None,
            code: None,
            question_type_id: None,
            single_question_mode: false,
        }
    }
}

/// Scope for resetting/clearing practice progress by knowledge point.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum ClearRecordScope {
    #[default]
    Objective1,
    Objective2,
    Subjective,
    Suji,
}

/// Request payload to clear practice records for chosen catalog nodes.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct ClearRecordRequest {
    pub business_type: BusinessType,
    pub scope: ClearRecordScope,
    pub catalog_ids: Vec<String>,
    pub clear_all: bool,
}

/// Search query for finding questions by keyword or official question number.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QuestionSearchRequest {
    pub business_type: BusinessType,
    pub keyword: String,
    pub question_ids: Vec<String>,
    pub page_num: u32,
    pub page_size: u32,
}

/// Single search hit in the question search result list.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QuestionSearchItem {
    pub question_id: String,
    pub question_no: Option<String>,
    pub kind: QuestionKind,
    pub stem_snippet_html: String,
    pub subject_name: Option<String>,
    pub year: Option<String>,
    pub source_name: Option<String>,
    pub has_video_analysis: bool,
}

/// Fakao subjective "Selected Cases" (精选案例) edition mode.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum SelectedCaseMode {
    #[default]
    Comprehensive,
    Breakdown,
}

/// Catalog entry for Fakao subjective Selected Cases (`kindId = 6`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SelectedCaseCatalogItem {
    pub id: String,
    pub parent_id: Option<String>,
    pub question_type_id: Option<String>,
    pub title: String,
    pub mode: SelectedCaseMode,
    pub total_count: u32,
    pub done_count: u32,
    pub children: Vec<SelectedCaseCatalogItem>,
}

/// Named filter option used by Smart Group Volumes (智能组卷).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SmartVolumeFilterOption {
    pub id: String,
    pub label: String,
}

/// Available filter dimensions returned by `getFilterCondition`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SmartVolumeFilterOptions {
    pub subjects: Vec<SmartVolumeFilterOption>,
    pub years: Vec<SmartVolumeFilterOption>,
    pub question_types: Vec<SmartVolumeFilterOption>,
    pub difficulties: Vec<SmartVolumeFilterOption>,
}

/// Request to generate a smart group volume paper.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SmartVolumeRequest {
    pub business_type: BusinessType,
    pub subject_ids: Vec<String>,
    pub years: Vec<String>,
    pub question_type_ids: Vec<String>,
    pub difficulty: Option<String>,
    pub question_count: u32,
    pub exclude_done: bool,
}

/// Item in the smart group volume catalog tree (`listSmartGroupVolumesCatalog`) or generated volume metadata.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SmartVolumeCatalogItem {
    pub id: String,
    pub title: String,
    pub total_count: u32,
    pub done_count: u32,
    pub accuracy: Option<f32>,
    pub created_at: Option<String>,
    pub subject_code: Option<String>,
    pub children: Vec<SmartVolumeCatalogItem>,
}

/// Past exam paper entry (历年真题).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct PastExamPaperItem {
    pub paper_id: String,
    pub question_type_id: Option<String>,
    pub title: String,
    pub year: Option<String>,
    pub subject_name: Option<String>,
    pub is_subjective: bool,
    pub total_count: u32,
    pub done_count: u32,
    pub score: Option<f32>,
}

/// Year-grouped past exam catalog.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct PastExamYearGroup {
    pub year: String,
    pub papers: Vec<PastExamPaperItem>,
}

/// Canonical question type classification.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum QuestionKind {
    #[default]
    SingleChoice,
    MultiChoice,
    IndefiniteChoice,
    Subjective,
    CaseAnalysis,
    Unknown,
}

/// Single choice option (A/B/C/D...).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QuestionOption {
    pub key: String,
    pub content_html: String,
}

/// Sub-question within a subjective / case-analysis question.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SubQuestionItem {
    pub id: String,
    pub index: u32,
    pub prompt_html: String,
    pub reference_answer_html: Option<String>,
    pub analysis_html: Option<String>,
    pub max_score: Option<f32>,
    pub user_answer: Option<String>,
}

/// Full question payload used in CBT simulator and single-question review.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QuestionItem {
    pub id: String,
    pub question_no: Option<String>,
    pub kind: QuestionKind,
    pub stem_html: String,
    pub material_html: Option<String>,
    pub options: Vec<QuestionOption>,
    pub sub_questions: Vec<SubQuestionItem>,
    pub correct_answer: Option<String>,
    pub analysis_html: Option<String>,
    pub knowledge_points: Vec<String>,
    pub year: Option<String>,
    pub source_name: Option<String>,
    pub global_accuracy: Option<f32>,
    pub most_wrong_option: Option<String>,
    pub is_favorited: bool,
    pub note_content: Option<String>,
    pub video_id: Option<String>,
    pub has_video_analysis: bool,
    pub user_answer: Option<String>,
    pub is_correct: Option<bool>,
    pub is_marked: bool,
}

/// A full objective or subjective CBT exercise paper.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct ExercisePaper {
    pub paper_id: String,
    pub record_id: Option<String>,
    pub title: String,
    pub business_type: BusinessType,
    pub is_subjective: bool,
    pub total_count: u32,
    pub duration_secs: u64,
    pub elapsed_secs: u64,
    pub questions: Vec<QuestionItem>,
    pub is_submitted: bool,
    pub answer_type: Option<String>,
    pub unique_answer_terminal: Option<String>,
    pub pending_question_ids: Vec<String>,
}

/// Single answer payload submitted in real-time auto-save or final submission.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct AnswerItemPayload {
    pub question_id: String,
    pub sub_question_id: Option<String>,
    pub answer: String,
    pub elapsed_ms: i64,
    pub is_marked: bool,
}

/// Request to save an in-progress answer (also stored in SQLite offline queue).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SaveAnswerRequest {
    pub paper_id: String,
    pub record_id: Option<String>,
    pub item: AnswerItemPayload,
}

/// Request to submit a completed CBT paper.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SubmitPracticeRequest {
    pub paper_id: String,
    pub record_id: Option<String>,
    pub elapsed_secs: u64,
    pub answers: Vec<AnswerItemPayload>,
}

/// Per-question summary inside a practice report.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct PracticeReportItem {
    pub question_id: String,
    pub index: u32,
    pub user_answer: Option<String>,
    pub correct_answer: Option<String>,
    pub is_correct: Option<bool>,
}

/// Practice report returned after submitting a paper.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct PracticeReport {
    pub record_id: String,
    pub paper_id: String,
    pub title: String,
    pub total_count: u32,
    pub answered_count: u32,
    pub correct_count: u32,
    pub wrong_count: u32,
    pub accuracy: f32,
    pub elapsed_secs: u64,
    pub score: Option<f32>,
    pub max_score: Option<f32>,
    pub items: Vec<PracticeReportItem>,
}

/// Request to trigger AI subjective scoring for a user's written response.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct AiSubjectiveScoreRequest {
    pub question_id: String,
    pub sub_question_id: Option<String>,
    pub user_answer: String,
    pub paper_id: Option<String>,
    pub record_id: Option<String>,
}

/// Single scoring rubric point returned by AI subjective grader.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct AiSubjectivePoint {
    pub point: String,
    pub hit: bool,
    pub earned_score: f32,
    pub max_score: f32,
    pub feedback: Option<String>,
}

/// AI subjective grading result.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct AiSubjectiveScoreResult {
    pub question_id: String,
    pub earned_score: f32,
    pub max_score: f32,
    pub overall_comment: String,
    pub points: Vec<AiSubjectivePoint>,
}

/// Four-card personal question bank summary (`mineQuestionBank`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct PersonalBankStats {
    pub business_type: BusinessType,
    pub wrong_count: u32,
    pub favorite_count: u32,
    pub note_count: u32,
    pub history_count: u32,
    pub total_done_count: u32,
    pub accuracy_rate: f32,
    pub wrong_removal_rule: WrongRemovalRule,
}

/// Personal question bank collection category (`mineType` `"01"` / `"02"` / `"03"`).
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum PersonalBankSection {
    #[default]
    Wrong,
    Favorite,
    Note,
}

/// Grouping dimension for wrong questions, favorites, and notes.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum PersonalBankGroupMode {
    #[default]
    ByKnowledgePoint,
    ByPaper,
}

/// Group tree node inside wrong questions / favorites / notes.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct PersonalBankGroupNode {
    pub id: String,
    pub parent_id: Option<String>,
    pub question_type_id: Option<String>,
    pub name: String,
    pub count: u32,
    pub children: Vec<PersonalBankGroupNode>,
}

/// Question bank note (up to 1000 characters; distinct from course notes).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QuestionNote {
    pub note_id: Option<String>,
    pub question_id: String,
    pub content: String,
    pub updated_at: Option<String>,
}

/// Request to create or update a question bank note (enforcing <= 1000 chars).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SaveQuestionNoteRequest {
    pub question_id: String,
    pub content: String,
}

impl SaveQuestionNoteRequest {
    pub const MAX_NOTE_CHARS: usize = 1000;

    pub fn is_valid_len(&self) -> bool {
        self.content.chars().count() <= Self::MAX_NOTE_CHARS
    }
}

/// Practice history category tabs across Fakao & Fashuo.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum PracticeHistoryTab {
    #[default]
    All,
    Chapter,
    Paper,
    AfterClass,
    SubjectPastExam,
    SelectedCase,
    Objective,
    Subjective,
}

/// Practice history entry.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct PracticeHistoryItem {
    pub record_id: String,
    pub paper_id: String,
    pub title: String,
    pub tab: PracticeHistoryTab,
    pub total_count: u32,
    pub done_count: u32,
    pub correct_count: u32,
    pub accuracy: Option<f32>,
    pub score: Option<f32>,
    pub max_score: Option<f32>,
    pub is_finished: bool,
    pub updated_at: String,
}

/// Export output format for wrong questions / favorites / notes.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum ExportFormat {
    #[default]
    Markdown,
    Html,
}

/// Request to export selected questions locally as Markdown or printable HTML.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct ExportQuestionsRequest {
    pub title: String,
    pub question_ids: Vec<String>,
    pub include_analysis: bool,
    pub include_notes: bool,
    pub format: ExportFormat,
}

/// Export result returned to UI / file save dialog.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct ExportQuestionsResult {
    pub suggested_filename: String,
    pub content: String,
    pub exported_count: u32,
}

/// Request for Tencent VOD signed playback info for teacher video explanations.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct TeacherVideoSignRequest {
    pub question_id: String,
    pub video_id: String,
}

/// Signed teacher video analysis metadata (`POST /java-api/api/office/tencent/sign`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct TeacherVideoSignInfo {
    #[serde(deserialize_with = "crate::flex::de_flex_string")]
    pub app_id: String,
    #[serde(deserialize_with = "crate::flex::de_flex_string")]
    pub file_id: String,
    #[serde(deserialize_with = "crate::flex::de_flex_string")]
    pub t: String,
    #[serde(deserialize_with = "crate::flex::de_flex_string")]
    pub us: String,
    #[serde(deserialize_with = "crate::flex::de_flex_string")]
    pub sign: String,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub psign: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub license_url: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub video_url: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub title: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_u64")]
    pub duration_secs: Option<u64>,
}

/// Time window selector for the Practice Data Report (`dateFlag`: 0=today, 1=week, 2=month).
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum DataReportPeriod {
    #[default]
    Today,
    Week,
    Month,
}

impl DataReportPeriod {
    pub const fn date_flag(self) -> i32 {
        match self {
            Self::Today => 0,
            Self::Week => 1,
            Self::Month => 2,
        }
    }
}

/// User-level aggregate summary in the Practice Data Report (`graspingOrder` + `indexImpAnswerStatistics`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DataReportUserSummary {
    pub user_name: String,
    pub avatar_url: Option<String>,
    pub joined_days: u32,
    pub master_order: u64,
    pub total_users: u64,
    pub study_days: u32,
    pub practice_count: u32,
    pub total_duration_secs: u64,
    pub total_answered: u64,
    pub mastery_percent: f32,
    pub accuracy_percent: f32,
    pub surpass_percent: f32,
    pub title_name: Option<String>,
}

/// Knowledge proficiency change item (TOP3) for a given period (`crmQuestionCatalogs`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DataReportProficiencyItem {
    pub catalog_id: Option<String>,
    pub title: String,
    pub proficiency: u8,
    pub done_count: u32,
    pub total_count: u32,
}

/// Period statistics (Today / Week / Month) returned by `selectCatalogStatistics`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DataReportPeriodStats {
    pub period: DataReportPeriod,
    pub total_answered: u64,
    pub correct_count: u64,
    pub wrong_count: u64,
    pub accuracy_percent: f32,
    pub proficiency_top3: Vec<DataReportProficiencyItem>,
}

/// Mastery ranking item (`graspingState.radarData`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DataReportMasteryItem {
    pub catalog_name: String,
    pub mastery_percent: f32,
}

/// Top-3 practice distribution / weak chapter item (`selectTopThreeCatalog`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DataReportTopCatalogItem {
    pub catalog_id: Option<String>,
    pub title: String,
    pub done_count: u32,
    pub total_count: u32,
}

/// Subject/type tab for chapter reports (`questionType`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DataReportChapterTab {
    pub question_type_id: String,
    pub catalog_id: String,
    pub name: String,
}

/// Chapter-level practice report row (`selectStatisticsCatalogByParentId`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DataReportChapterItem {
    pub catalog_id: String,
    pub question_type_id: String,
    pub title: String,
    pub total_answered: u64,
    pub mastery_percent: f32,
    pub accuracy_percent: f32,
    pub surpass_percent: f32,
    pub title_name: Option<String>,
}

/// Full Practice Data Report overview payload.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DataReportOverview {
    pub business_type: BusinessType,
    pub user: DataReportUserSummary,
    pub period_stats: DataReportPeriodStats,
    pub mastery_top10: Vec<DataReportMasteryItem>,
    pub distribution_top3: Vec<DataReportTopCatalogItem>,
    pub chapter_tabs: Vec<DataReportChapterTab>,
}

/// Chapter drill-down report detail (`catalogImpAnswerStatistics` + top3 + period stats).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DataReportChapterDetail {
    pub business_type: BusinessType,
    pub catalog_id: String,
    pub question_type_id: String,
    pub catalog_name: String,
    pub total_answered: u64,
    pub mastery_percent: f32,
    pub accuracy_percent: f32,
    pub surpass_percent: f32,
    pub title_name: Option<String>,
    pub distribution_top3: Vec<DataReportTopCatalogItem>,
    pub period_stats: DataReportPeriodStats,
}
