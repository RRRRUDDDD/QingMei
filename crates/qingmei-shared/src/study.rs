use serde::{Deserialize, Serialize};

use crate::common::BusinessType;

/// Single item in the "Today's Tasks" list (`taskDetail`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct TodayTaskItem {
    pub id: String,
    pub title: String,
    pub course_id: Option<String>,
    pub sku_id: Option<String>,
    pub course_title: Option<String>,
    pub lesson_id: Option<String>,
    pub paper_id: Option<String>,
    pub practice_answer_id: Option<String>,
    pub task_type: Option<String>,
    pub status: ScheduleStatus,
    pub scheduled_time: Option<String>,
    pub duration_secs: Option<u64>,
}

/// Calendar day summary for task calendar dots (`taskCalendar`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct TaskCalendarDay {
    pub date: String,
    pub total_tasks: u32,
    pub completed_tasks: u32,
    pub has_live: bool,
    pub status: ScheduleStatus,
}

/// Schedule display granularity (week vs. month).
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum ScheduleViewMode {
    #[default]
    Week,
    Month,
}

/// Four schedule item statuses represented by color dots in the schedule calendar.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum ScheduleStatus {
    Learned,
    #[default]
    Unlearned,
    Pending,
    LiveUpcoming,
}

/// Course schedule entry (`course/table/list/course/table`, `.../week`, `.../card`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct ScheduleItem {
    pub id: String,
    pub date: String,
    pub start_time: Option<String>,
    pub end_time: Option<String>,
    pub course_id: String,
    pub course_title: String,
    pub lesson_id: Option<String>,
    pub lesson_title: String,
    pub teacher_name: Option<String>,
    pub status: ScheduleStatus,
}

/// Day card aggregating schedule entries for calendar views.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct ScheduleDayCard {
    pub date: String,
    pub statuses: Vec<ScheduleStatus>,
    pub items: Vec<ScheduleItem>,
}

/// Recently watched lesson record (`course/history/page`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct WatchHistoryItem {
    pub id: String,
    pub course_id: String,
    pub spec_id: Option<String>,
    pub course_title: String,
    pub lesson_id: String,
    pub lesson_title: String,
    pub cover_url: Option<String>,
    pub last_play_position: u64,
    pub duration_secs: u64,
    pub last_study_rate: Option<f32>,
    pub is_expired: bool,
    pub watched_at: String,
}

/// Option inside a study diagnostics questionnaire question.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DiagnosticOption {
    pub value: String,
    pub label: String,
}

/// Question inside the study diagnostics wizard (`studyDiagnostics/questionList`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DiagnosticQuestion {
    pub id: String,
    pub title: String,
    pub multi_select: bool,
    pub options: Vec<DiagnosticOption>,
    pub selected_values: Vec<String>,
}

/// Submitted diagnostic answer pair.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DiagnosticAnswerInput {
    pub question_id: String,
    pub selected_values: Vec<String>,
}

/// Stage within a generated study plan.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct StudyPlanStage {
    pub stage_id: String,
    pub name: String,
    pub start_date: Option<String>,
    pub end_date: Option<String>,
    pub description: Option<String>,
    pub progress_percent: f32,
}

/// Personalized study plan returned by `studyDiagnostics/getDiagnosticsByUserId`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct StudyPlanSummary {
    pub has_plan: bool,
    pub plan_id: Option<String>,
    pub title: Option<String>,
    pub business_type: BusinessType,
    pub daily_hours: Option<f32>,
    pub start_date: Option<String>,
    pub end_date: Option<String>,
    pub summary_html: Option<String>,
    pub stages: Vec<StudyPlanStage>,
}

/// Q&A section tab (`qaUserList`, `qaCollectList`).
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum QaTab {
    #[default]
    MyQuestions,
    MyAnswers,
    Collected,
}

/// Subject filter option for Q&A (`selectBusinessAndSubjectInfoV2`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QaSubjectFilter {
    pub subject_id: String,
    pub subject_name: String,
    pub business_type: BusinessType,
}

/// Reply attached to a Q&A thread.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QaAnswerItem {
    pub id: String,
    pub author_name: String,
    pub author_role: Option<String>,
    pub content_html: String,
    pub created_at: String,
}

/// Professional Q&A thread item.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QaItem {
    pub id: String,
    pub title: String,
    pub content_html: String,
    pub business_type: BusinessType,
    pub subject_id: Option<String>,
    pub subject_name: Option<String>,
    pub author_name: Option<String>,
    pub created_at: String,
    pub reply_count: u32,
    pub is_collected: bool,
    pub is_resolved: bool,
    pub is_unread: bool,
    pub answers: Vec<QaAnswerItem>,
}

/// Request to submit a new Q&A question.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QaAskRequest {
    pub business_type: BusinessType,
    pub subject_id: String,
    pub title: String,
    pub content: String,
}

/// Request to reply to an existing Q&A thread.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QaAnswerRequest {
    pub qa_id: String,
    pub content: String,
}

/// Unread Q&A indicator (`getUnReadQaFlag`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QaUnreadStatus {
    pub has_unread: bool,
    pub unread_count: u32,
}

/// Notification group types (`crmMessageGroup`).
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum NoticeGroupType {
    #[default]
    System,
    MockContest,
    Other,
}

/// Notification group summary with unread count.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct NoticeGroupSummary {
    pub group_id: String,
    pub group_type: NoticeGroupType,
    pub title: String,
    pub unread_count: u32,
    pub latest_preview: Option<String>,
    pub latest_time: Option<String>,
}

/// Single notification message (`crmUserPushMessage`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct NoticeItem {
    pub id: String,
    pub group_type: NoticeGroupType,
    pub title: String,
    pub content_html: String,
    pub created_at: String,
    pub is_read: bool,
}

/// Learning effect quiz categories (随堂测试 / 分科测试 / 模考 / 每日打卡).
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum QuizCategory {
    #[default]
    Classroom,
    Subject,
    MockExam,
    DailyCheckin,
}

/// Dynamic quiz type option returned by `POST /api/simulation/classroom/getTypeV2`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QuizTypeOption {
    pub id: String,
    pub name: String,
}

/// SKU / course filter choice for classroom quizzes (`listUserSkuFromClassroom`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QuizSkuOption {
    pub sku_id: String,
    pub name: String,
}

/// Filter parameters for learning effect quizzes.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QuizFilterParams {
    pub business_type: BusinessType,
    pub category: QuizCategory,
    pub sku_id: Option<String>,
    pub subject_id: Option<String>,
    pub status: Option<String>,
    pub completion: Option<String>,
    pub page_num: u32,
    pub page_size: u32,
}

/// Single learning effect test / mock exam / daily check-in entry.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QuizItem {
    pub id: String,
    pub paper_id: Option<String>,
    pub practice_answer_id: Option<String>,
    pub quiz_type: Option<String>,
    pub category: QuizCategory,
    pub title: String,
    pub sku_name: Option<String>,
    pub subject_name: Option<String>,
    pub status: String,
    pub question_count: u32,
    pub done_count: u32,
    pub score: Option<f32>,
    pub max_score: Option<f32>,
    pub start_time: Option<String>,
    pub end_time: Option<String>,
    pub can_export_checkin: bool,
}

/// One of the 18 Fakao experience post categories (`getCategoryTab`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct ExperienceCategoryTab {
    pub id: String,
    pub name: String,
    pub code: Option<String>,
    pub sort_order: i32,
}

/// Experience post card with high-score badge (`queryPageList`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct ExperiencePostSummary {
    #[serde(deserialize_with = "crate::flex::de_flex_string")]
    pub id: String,
    #[serde(alias = "postTitle")]
    pub title: String,
    #[serde(alias = "articleContentNoHtml")]
    pub summary: Option<String>,
    pub category_id: Option<String>,
    pub category_name: Option<String>,
    #[serde(alias = "categoryNameList")]
    pub category_names: Vec<String>,
    #[serde(alias = "userNickname")]
    pub author_name: Option<String>,
    #[serde(alias = "userAvatarUrl")]
    pub author_avatar: Option<String>,
    pub objective_score: Option<String>,
    pub subjective_score: Option<String>,
    pub score_badge: Option<String>,
    pub exam_year: Option<String>,
    #[serde(alias = "actualViews", deserialize_with = "crate::flex::de_flex_u64")]
    pub read_count: u64,
    #[serde(alias = "actualLikes", deserialize_with = "crate::flex::de_flex_u64")]
    pub like_count: u64,
    pub views_display: Option<String>,
    pub likes_display: Option<String>,
    #[serde(alias = "clickLike")]
    pub is_liked: bool,
    pub cover_url: Option<String>,
    #[serde(
        alias = "createdAt",
        deserialize_with = "crate::flex::de_flex_opt_string"
    )]
    pub published_at: Option<String>,
}

/// Full experience post detail including Feishu rich-text HTML (`getExperienceSharingDetails`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct ExperiencePostDetail {
    pub summary: ExperiencePostSummary,
    pub content_html: String,
    pub tags: Vec<String>,
}

/// Exam preparation news category (`pcNews/getPcCategoryList`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct NewsCategory {
    pub id: String,
    pub name: String,
    pub sort_order: i32,
}

/// News article summary card (`pcNews/list`, `getHotNews`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct NewsSummary {
    pub id: String,
    pub category_id: Option<String>,
    pub category_name: Option<String>,
    pub title: String,
    pub summary: Option<String>,
    pub cover_url: Option<String>,
    pub read_count: u64,
    pub published_at: Option<String>,
    pub tags: Vec<String>,
}

/// Full news article detail (`pcNews/getNewsDetail`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct NewsDetail {
    pub summary: NewsSummary,
    pub content_html: String,
    pub source: Option<String>,
    pub author: Option<String>,
}

/// Hot news tag (`pcNews/getHotTags`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct HotTagItem {
    pub id: Option<String>,
    pub name: String,
    pub count: Option<u64>,
}
