//! Section 6: Courses & Playback IPC commands (14 commands).

use qingmei_shared::{
    AfterClassExerciseItem, AiVideoSummary, ApiErrorDto, BusinessType, CourseChapterNode,
    CourseDurationRankBoard, CourseFilterTab, CourseLessonNode, CourseNoteItem,
    CoursePackageDetail, CourseSummary, LessonPlayInfo, LessonWareItem, OpenCourseQuery,
    PageResult, RankPeriod, SaveCourseNoteRequest,
};
use tauri::State;

use crate::state::AppState;

#[tauri::command(rename_all = "snake_case")]
pub async fn course_my_list(
    state: State<'_, AppState>,
    business_type: BusinessType,
    tab: CourseFilterTab,
    product_type_id: Option<String>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<CourseSummary>, ApiErrorDto> {
    state
        .service
        .course_my_list(
            business_type,
            tab,
            product_type_id.as_deref(),
            page_num,
            page_size,
        )
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_open_list(
    state: State<'_, AppState>,
    query: OpenCourseQuery,
) -> Result<PageResult<CourseSummary>, ApiErrorDto> {
    state.service.course_open_list(&query).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_package_detail(
    state: State<'_, AppState>,
    package_id: String,
) -> Result<CoursePackageDetail, ApiErrorDto> {
    state.service.course_package_detail(&package_id, None).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_main_videos(
    state: State<'_, AppState>,
    package_id: String,
    parent_id: Option<String>,
) -> Result<Vec<CourseChapterNode>, ApiErrorDto> {
    state
        .service
        .course_main_videos(&package_id, parent_id.as_deref(), None)
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_sub_videos(
    state: State<'_, AppState>,
    package_id: String,
    lesson_id: String,
) -> Result<Vec<CourseLessonNode>, ApiErrorDto> {
    state
        .service
        .course_sub_videos(&package_id, &lesson_id, None)
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_lesson_play_info(
    state: State<'_, AppState>,
    lesson_id: String,
    product_id: Option<String>,
    sku_id: Option<String>,
    is_sub_video: bool,
) -> Result<LessonPlayInfo, ApiErrorDto> {
    state
        .service
        .course_lesson_play_info(
            &lesson_id,
            product_id.as_deref(),
            sku_id.as_deref(),
            is_sub_video,
        )
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_lesson_wares(
    state: State<'_, AppState>,
    lesson_id: String,
) -> Result<Vec<LessonWareItem>, ApiErrorDto> {
    state
        .service
        .course_lesson_wares(&lesson_id, None, None)
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_cache_ware_pdf(
    state: State<'_, AppState>,
    ware: LessonWareItem,
) -> Result<LessonWareItem, ApiErrorDto> {
    state.service.course_cache_ware_pdf(ware).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_ai_summary(
    state: State<'_, AppState>,
    file_id: String,
) -> Result<AiVideoSummary, ApiErrorDto> {
    state.service.course_ai_summary(&file_id).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_after_class_exercises(
    state: State<'_, AppState>,
    lesson_id: String,
) -> Result<Vec<AfterClassExerciseItem>, ApiErrorDto> {
    state
        .service
        .course_after_class_exercises(&lesson_id, None, None, false)
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_get_note(
    state: State<'_, AppState>,
    course_id: String,
    lesson_id: String,
    spec_id: Option<String>,
) -> Result<Option<CourseNoteItem>, ApiErrorDto> {
    state
        .service
        .course_get_note(&course_id, &lesson_id, spec_id.as_deref())
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_save_note(
    state: State<'_, AppState>,
    request: SaveCourseNoteRequest,
) -> Result<CourseNoteItem, ApiErrorDto> {
    state.service.course_save_note(&request).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_list_notes(
    state: State<'_, AppState>,
    course_id: Option<String>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<CourseNoteItem>, ApiErrorDto> {
    state
        .service
        .course_list_notes(course_id.as_deref(), page_num, page_size)
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_play_rank(
    state: State<'_, AppState>,
    course_id: String,
    spec_id: Option<String>,
    period: RankPeriod,
) -> Result<CourseDurationRankBoard, ApiErrorDto> {
    state
        .service
        .course_play_rank(&course_id, spec_id.as_deref(), period)
        .await
}
