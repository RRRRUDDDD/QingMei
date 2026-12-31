use serde::{Deserialize, Serialize};

use crate::common::BusinessType;

/// Course list filter tabs (strictly excludes mall/purchasable store items).
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum CourseFilterTab {
    #[default]
    All,
    Active,
    Expired,
    Open,
}

/// Product/category grouping returned by `myCourseProductTypeList`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct CourseProductType {
    pub id: String,
    pub name: String,
    pub count: u32,
}

/// Summary card for a course in "My Courses" or "Open Courses".
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct CourseSummary {
    pub course_id: String,
    pub package_id: String,
    pub spec_id: Option<String>,
    pub title: String,
    pub cover_url: Option<String>,
    pub teacher_names: Vec<String>,
    pub business_type: BusinessType,
    pub category_name: Option<String>,
    pub total_lessons: u32,
    pub learned_lessons: u32,
    pub progress_percent: f32,
    pub is_expired: bool,
    pub is_open_course: bool,
    pub expire_date: Option<String>,
    pub last_lesson_id: Option<String>,
    pub last_lesson_title: Option<String>,
}

/// Named filter choice for open courses (categories or teachers).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct OpenCourseFilterChoice {
    pub id: String,
    pub name: String,
}

/// Filter metadata for Open Courses (including Fashuo categories & teacher tags).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct OpenCourseFilterOptions {
    pub categories: Vec<OpenCourseFilterChoice>,
    pub teachers: Vec<OpenCourseFilterChoice>,
}

/// Query parameters for open course listing.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct OpenCourseQuery {
    pub business_type: BusinessType,
    pub category_id: Option<String>,
    pub teacher_id: Option<String>,
    pub page_num: u32,
    pub page_size: u32,
}

/// Instructor profile inside a course package.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct CourseTeacherInfo {
    pub id: String,
    pub name: String,
    pub avatar_url: Option<String>,
    pub title: Option<String>,
    pub bio: Option<String>,
}

/// Single playable lesson within a chapter or sub-video tree.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct CourseLessonNode {
    pub lesson_id: String,
    pub video_id: Option<String>,
    pub file_id: Option<String>,
    pub title: String,
    pub duration_secs: u64,
    pub learned_secs: u64,
    pub is_learned: bool,
    pub study_status: i32,
    pub is_live: bool,
    pub has_sub_video: bool,
    pub is_sub_video: bool,
    pub has_ware: bool,
    pub has_exercise: bool,
    pub ai_knowledge_count: u32,
    pub sort_order: i32,
}

/// Main/sub chapter tree node inside a course package.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct CourseChapterNode {
    pub id: String,
    pub parent_id: Option<String>,
    pub title: String,
    pub lesson_count: u32,
    pub learned_count: u32,
    pub children: Vec<CourseChapterNode>,
    pub lessons: Vec<CourseLessonNode>,
}

/// Detailed course package view including intro, learned rule explanation, and catalog tree.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct CoursePackageDetail {
    pub package_id: String,
    pub course_id: String,
    pub sku_id: Option<String>,
    pub title: String,
    pub subtitle: Option<String>,
    pub cover_url: Option<String>,
    pub intro_html: Option<String>,
    pub learned_rule_desc: Option<String>,
    pub teachers: Vec<CourseTeacherInfo>,
    pub total_lessons: u32,
    pub learned_lessons: u32,
    pub chapters: Vec<CourseChapterNode>,
}

/// Watermark configuration returned inside `getLessonsInfoV3`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct WaterMarkDto {
    #[serde(deserialize_with = "crate::flex::de_flex_bool")]
    pub water_self_mark: bool,
    #[serde(deserialize_with = "crate::flex::de_flex_bool")]
    pub water_third_mark: bool,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub text: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub phone: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub user_id: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub color: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_f32")]
    pub opacity: Option<f32>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_u32")]
    pub font_size: Option<u32>,
}

/// Unpacked Tencent Cloud VOD signature fields (`videoSign` from `vsCipher` or `office/tencent/sign`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct TencentVodSign {
    #[serde(deserialize_with = "crate::flex::de_flex_string")]
    pub app_id: String,
    #[serde(deserialize_with = "crate::flex::de_flex_string")]
    pub t: String,
    #[serde(deserialize_with = "crate::flex::de_flex_string")]
    pub us: String,
    #[serde(deserialize_with = "crate::flex::de_flex_string")]
    pub sign: String,
}

/// Official TCPlayer playback parameters returned by `getLessonsInfoV3`.
///
/// Passed directly to the thin `tcplayer-bridge.js` host so Tencent VOD DRM,
/// `v_cube` licensing, and user watermarks remain intact.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct LessonPlayInfo {
    #[serde(deserialize_with = "crate::flex::de_flex_string")]
    pub lesson_id: String,
    #[serde(alias = "lessonName", deserialize_with = "crate::flex::de_flex_string")]
    pub title: String,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub app_id: Option<String>,
    #[serde(
        alias = "videoId",
        deserialize_with = "crate::flex::de_flex_opt_string"
    )]
    pub file_id: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub vs_cipher: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub vid_cipher: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub pg_cipher: Option<String>,
    pub video_sign: Option<TencentVodSign>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub psign: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub audio_psign: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub license_url: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub play_url: Option<String>,
    #[serde(deserialize_with = "crate::flex::de_flex_opt_string")]
    pub audio_url: Option<String>,
    pub water_mark_dto: Option<WaterMarkDto>,
    #[serde(alias = "playTime", deserialize_with = "crate::flex::de_flex_u64")]
    pub last_play_position: u64,
    #[serde(
        alias = "duration",
        alias = "videoDuration",
        deserialize_with = "crate::flex::de_flex_u64"
    )]
    pub duration_secs: u64,
    #[serde(deserialize_with = "crate::flex::de_flex_bool")]
    pub has_buy: bool,
    #[serde(deserialize_with = "crate::flex::de_flex_bool")]
    pub audition: bool,
    #[serde(deserialize_with = "crate::flex::de_flex_i32")]
    pub sale_model: i32,
    #[serde(deserialize_with = "crate::flex::de_flex_i64")]
    pub validity_period: i64,
    #[serde(alias = "nowTime", deserialize_with = "crate::flex::de_flex_i64")]
    pub current_time: i64,
    #[serde(deserialize_with = "crate::flex::de_flex_bool")]
    pub supports_audio_only: bool,
    #[serde(deserialize_with = "crate::flex::de_flex_i32")]
    pub video_mark: i32,
}

/// Course handout / PDF ware returned by `getLessonWareListV2`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct LessonWareItem {
    pub id: String,
    pub lesson_id: String,
    pub title: String,
    pub file_url: String,
    pub file_type: Option<String>,
    pub file_size_bytes: Option<u64>,
    pub local_cached_path: Option<String>,
    pub product_id: Option<String>,
    pub sku_id: Option<String>,
}

/// Single AI-extracted knowledge timestamp node for a lesson video.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct AiKnowledgeNode {
    pub id: String,
    pub title: String,
    pub start_secs: u64,
    pub end_secs: Option<u64>,
    pub summary: Option<String>,
}

/// AI video summary & knowledge outline (`video/summery/node/{fileId}`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct AiVideoSummary {
    pub file_id: String,
    pub summary_text: Option<String>,
    pub outline_html: Option<String>,
    pub knowledge_nodes: Vec<AiKnowledgeNode>,
}

/// After-class exercise attached to a lesson (`getAfterClassExercises`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct AfterClassExerciseItem {
    pub exercise_id: String,
    pub lesson_id: String,
    pub paper_id: String,
    pub title: String,
    pub question_count: u32,
    pub done_count: u32,
    pub accuracy: Option<f32>,
    pub question_type_id: Option<String>,
    pub answer_id: Option<String>,
}

/// In-class / course note (independent from question bank notes).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct CourseNoteItem {
    pub id: String,
    pub course_id: String,
    pub course_title: Option<String>,
    pub spec_id: Option<String>,
    pub lesson_id: String,
    pub lesson_title: Option<String>,
    pub video_position_secs: Option<u64>,
    pub content: String,
    pub updated_at: String,
}

/// Request to create or update a course note.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SaveCourseNoteRequest {
    pub note_id: Option<String>,
    pub course_id: String,
    pub spec_id: Option<String>,
    pub lesson_id: String,
    pub video_position_secs: Option<u64>,
    pub content: String,
}

/// Leaderboard period for course watch duration rank (`course/duration/rank`).
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum RankPeriod {
    #[default]
    Daily,
    Weekly,
    Monthly,
    Total,
}

/// Single entry on the course play duration leaderboard.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct CourseDurationRankEntry {
    pub rank: u32,
    pub user_id: String,
    pub nickname: String,
    pub avatar_url: Option<String>,
    pub duration_secs: u64,
    pub is_me: bool,
}

/// Play duration leaderboard snapshot for a given period.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct CourseDurationRankBoard {
    pub period: RankPeriod,
    pub my_rank: Option<CourseDurationRankEntry>,
    pub entries: Vec<CourseDurationRankEntry>,
}

/// Playback progress and study duration heartbeat payload (`POST /api/heart/beat/jump`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct LessonHeartbeatRequest {
    pub lesson_id: String,
    pub product_id: String,
    pub sku_id: Option<String>,
    pub play_pos_secs: f64,
    pub duration_secs: f64,
    pub playback_rate: f32,
    pub is_paused: bool,
    pub is_ended: bool,
    pub is_live: bool,
    pub whether_audition: bool,
    pub view_time_ms: u64,
    pub tips: Option<String>,
}

/// Live classroom entry parameters (`POST /api/office/live/tencent/entryParams`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct LiveEntryInfo {
    pub serial: String,
    pub domain: Option<String>,
    pub entry_url: String,
}

/// Course header metadata for the companion Daily Question feature.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DailyQuestionCourseHeader {
    pub product_id: String,
    pub sku_id: String,
    pub product_name: String,
    pub sku_name: Option<String>,
    pub detail_page: Option<String>,
}

/// Single Daily Question item (`everydayOneQuestion/todayQuestion`, `getPastQuestions`, `getTodayQuestion`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DailyQuestionItem {
    pub id: String,
    pub question_time_ms: Option<i64>,
    pub question_time: Option<String>,
    pub question_html: String,
    pub reference_answer_html: Option<String>,
    pub answer_count: u32,
    pub is_answered: bool,
}

/// Student or peer answer attached to a Daily Question (`myAnswer` / `otherAnswer`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DailyQuestionPeerAnswer {
    pub id: String,
    pub nickname: String,
    pub avatar_url: Option<String>,
    pub answer_time_ms: Option<i64>,
    pub answer_time: Option<String>,
    pub user_answer: String,
    pub is_mine: bool,
}

/// Combined Daily Question list view: course header, today's question, and paginated past questions.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DailyQuestionPage {
    pub header: Option<DailyQuestionCourseHeader>,
    pub today: Option<DailyQuestionItem>,
    pub past: crate::common::PageResult<DailyQuestionItem>,
}

/// Full Daily Question detail with ban check, user's own answer, and peer answers.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DailyQuestionDetail {
    pub question: DailyQuestionItem,
    pub is_banned: bool,
    pub banned_message: Option<String>,
    pub my_answer: Option<DailyQuestionPeerAnswer>,
    pub other_answers: Vec<DailyQuestionPeerAnswer>,
}

/// Request to submit an answer to a course companion Daily Question.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct DailyQuestionSubmitRequest {
    pub question_id: String,
    pub product_id: String,
    pub sku_id: String,
    pub user_answer: String,
}
