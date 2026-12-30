//! Section 6: Courses & Playback IPC commands (14 commands).

use std::path::PathBuf;
use std::time::Duration;

use tauri::State;
use zhuma_core::ZhumaError;
use zhuma_shared::{
    AfterClassExerciseItem, AiVideoSummary, ApiErrorDto, BusinessType, CourseChapterNode,
    CourseDurationRankBoard, CourseFilterTab, CourseLessonNode, CourseNoteItem,
    CoursePackageDetail, CourseSummary, LessonPlayInfo, LessonWareItem, OpenCourseQuery,
    PageResult, RankPeriod, SaveCourseNoteRequest,
};

use crate::state::AppState;

fn sanitize_filename_component(raw: &str) -> String {
    let cleaned: String = raw
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
                c
            } else {
                '_'
            }
        })
        .collect();
    let trimmed = cleaned.trim_matches('_');
    if trimmed.is_empty() {
        "ware".to_owned()
    } else {
        trimmed.chars().take(96).collect()
    }
}

fn infer_ware_extension(ware: &LessonWareItem) -> &'static str {
    let candidate = ware
        .file_type
        .as_deref()
        .unwrap_or_else(|| ware.file_url.split('?').next().unwrap_or(""));
    let lower = candidate.to_ascii_lowercase();
    if lower.ends_with("docx") {
        "docx"
    } else if lower.ends_with("doc") {
        "doc"
    } else if lower.ends_with("pptx") {
        "pptx"
    } else if lower.ends_with("ppt") {
        "ppt"
    } else if lower.ends_with("png") {
        "png"
    } else if lower.ends_with("jpg") || lower.ends_with("jpeg") {
        "jpg"
    } else {
        "pdf"
    }
}

fn ware_cache_path(state: &AppState, ware: &LessonWareItem) -> PathBuf {
    let safe_id = sanitize_filename_component(&ware.id);
    let ext = infer_ware_extension(ware);
    state.wares_dir().join(format!("{safe_id}.{ext}"))
}

fn flatten_lessons(chapters: Vec<CourseChapterNode>) -> Vec<CourseLessonNode> {
    let mut out = Vec::new();
    for ch in chapters {
        out.extend(ch.lessons);
        out.extend(flatten_lessons(ch.children));
    }
    out
}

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
        .client
        .courses()
        .my_courses(
            business_type,
            tab,
            product_type_id.as_deref(),
            page_num,
            page_size,
        )
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_open_list(
    state: State<'_, AppState>,
    query: OpenCourseQuery,
) -> Result<PageResult<CourseSummary>, ApiErrorDto> {
    state
        .client
        .courses()
        .open_courses(&query)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_package_detail(
    state: State<'_, AppState>,
    package_id: String,
) -> Result<CoursePackageDetail, ApiErrorDto> {
    state
        .client
        .courses()
        .package_detail(&package_id)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_main_videos(
    state: State<'_, AppState>,
    package_id: String,
    parent_id: Option<String>,
) -> Result<Vec<CourseChapterNode>, ApiErrorDto> {
    state
        .client
        .courses()
        .video_tree(&package_id, parent_id.as_deref())
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_sub_videos(
    state: State<'_, AppState>,
    package_id: String,
    lesson_id: String,
) -> Result<Vec<CourseLessonNode>, ApiErrorDto> {
    let tree = state
        .client
        .courses()
        .video_tree(&package_id, Some(&lesson_id))
        .await
        .map_err(ApiErrorDto::from)?;
    Ok(flatten_lessons(tree))
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_lesson_play_info(
    state: State<'_, AppState>,
    lesson_id: String,
    product_id: Option<String>,
    sku_id: Option<String>,
    is_sub_video: bool,
) -> Result<LessonPlayInfo, ApiErrorDto> {
    let _ = (product_id, sku_id, is_sub_video);
    state
        .client
        .courses()
        .lesson_play_info(&lesson_id)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_lesson_wares(
    state: State<'_, AppState>,
    lesson_id: String,
) -> Result<Vec<LessonWareItem>, ApiErrorDto> {
    let mut wares = state
        .client
        .courses()
        .lesson_wares(&lesson_id)
        .await
        .map_err(ApiErrorDto::from)?;

    for ware in &mut wares {
        let local_path = ware_cache_path(&state, ware);
        if local_path.exists() {
            ware.local_cached_path = Some(local_path.to_string_lossy().into_owned());
        }
    }

    Ok(wares)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_cache_ware_pdf(
    state: State<'_, AppState>,
    mut ware: LessonWareItem,
) -> Result<LessonWareItem, ApiErrorDto> {
    let url = ware.file_url.trim();
    if !url.starts_with("https://") {
        return Err(
            ZhumaError::InvalidInput("ware file_url must use https:// scheme".into()).into(),
        );
    }

    let dest = ware_cache_path(&state, &ware);
    if !dest.exists() {
        let resp = state
            .http_download
            .get(url)
            .timeout(Duration::from_secs(60))
            .send()
            .await
            .map_err(ZhumaError::from)?;
        if !resp.status().is_success() {
            return Err(ZhumaError::Api {
                status: i32::from(resp.status().as_u16()),
                code: Some(resp.status().as_u16().to_string()),
                message: format!("failed to download handout ware: HTTP {}", resp.status()),
                trace_id: None,
            }
            .into());
        }
        let bytes = resp.bytes().await.map_err(ZhumaError::from)?;
        crate::secure_store::atomic_write_restricted(&dest, &bytes).map_err(ApiErrorDto::from)?;
        ware.file_size_bytes = Some(bytes.len() as u64);
    } else if let Ok(meta) = std::fs::metadata(&dest) {
        ware.file_size_bytes = Some(meta.len());
    }

    let local_str = dest.to_string_lossy().into_owned();
    ware.local_cached_path = Some(local_str.clone());

    if let Ok(conn) = rusqlite::Connection::open(&state.db_path) {
        let _ = conn.busy_timeout(Duration::from_secs(5));
        let now = chrono::Utc::now().timestamp_millis();
        let _ = conn.execute(
            r#"
            INSERT OR REPLACE INTO cached_wares
                (ware_id, lesson_id, title, file_url, local_path, updated_at)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6)
            "#,
            rusqlite::params![
                ware.id,
                ware.lesson_id,
                ware.title,
                ware.file_url,
                local_str,
                now
            ],
        );
    }

    Ok(ware)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_ai_summary(
    state: State<'_, AppState>,
    file_id: String,
) -> Result<AiVideoSummary, ApiErrorDto> {
    state
        .client
        .courses()
        .ai_video_summary(&file_id)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_after_class_exercises(
    state: State<'_, AppState>,
    lesson_id: String,
) -> Result<Vec<AfterClassExerciseItem>, ApiErrorDto> {
    state
        .client
        .courses()
        .after_class_exercises(&lesson_id)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_get_note(
    state: State<'_, AppState>,
    course_id: String,
    lesson_id: String,
    spec_id: Option<String>,
) -> Result<Option<CourseNoteItem>, ApiErrorDto> {
    let page = state
        .client
        .courses()
        .course_notes(Some(&course_id), Some(&lesson_id), 1, 10)
        .await
        .map_err(ApiErrorDto::from)?;

    let matched = if let Some(ref target_spec) = spec_id {
        page.records
            .iter()
            .find(|n| n.spec_id.as_deref() == Some(target_spec.as_str()))
            .cloned()
            .or_else(|| page.records.into_iter().next())
    } else {
        page.records.into_iter().next()
    };

    Ok(matched)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_save_note(
    state: State<'_, AppState>,
    request: SaveCourseNoteRequest,
) -> Result<CourseNoteItem, ApiErrorDto> {
    state
        .client
        .courses()
        .save_course_note(&request)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_list_notes(
    state: State<'_, AppState>,
    course_id: Option<String>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<CourseNoteItem>, ApiErrorDto> {
    state
        .client
        .courses()
        .course_notes(course_id.as_deref(), None, page_num, page_size)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn course_play_rank(
    state: State<'_, AppState>,
    course_id: String,
    spec_id: Option<String>,
    period: RankPeriod,
) -> Result<CourseDurationRankBoard, ApiErrorDto> {
    let _ = (course_id, spec_id);
    state
        .client
        .courses()
        .duration_rank(period)
        .await
        .map_err(Into::into)
}
