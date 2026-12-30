//! Section 7: Study Center IPC commands (16 commands).

use tauri::State;
use zhuma_shared::{
    ApiErrorDto, BusinessType, DiagnosticAnswerInput, DiagnosticQuestion, NoticeItem, PageResult,
    QaAskRequest, QaItem, QaSubjectFilter, QaTab, QaUnreadStatus, ScheduleDayCard,
    ScheduleViewMode, StudyPlanSummary, TaskCalendarDay, TodayTaskItem, WatchHistoryItem,
};

use crate::state::AppState;

#[tauri::command(rename_all = "snake_case")]
pub async fn study_today_tasks(
    state: State<'_, AppState>,
    date: Option<String>,
) -> Result<Vec<TodayTaskItem>, ApiErrorDto> {
    state
        .client
        .study_center()
        .today_tasks(date.as_deref())
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_task_calendar(
    state: State<'_, AppState>,
    year_month: String,
) -> Result<Vec<TaskCalendarDay>, ApiErrorDto> {
    state
        .client
        .study_center()
        .task_calendar(&year_month)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_schedule_week(
    state: State<'_, AppState>,
    anchor_date: String,
) -> Result<Vec<ScheduleDayCard>, ApiErrorDto> {
    state
        .client
        .study_center()
        .schedule(ScheduleViewMode::Week, &anchor_date)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_schedule_month(
    state: State<'_, AppState>,
    anchor_date: String,
) -> Result<Vec<ScheduleDayCard>, ApiErrorDto> {
    state
        .client
        .study_center()
        .schedule(ScheduleViewMode::Month, &anchor_date)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_schedule_cards(
    state: State<'_, AppState>,
    date: String,
) -> Result<ScheduleDayCard, ApiErrorDto> {
    let cards = state
        .client
        .study_center()
        .schedule(ScheduleViewMode::Week, &date)
        .await
        .map_err(ApiErrorDto::from)?;

    let matched = cards
        .into_iter()
        .find(|card| card.date == date)
        .unwrap_or_else(|| ScheduleDayCard {
            date,
            ..ScheduleDayCard::default()
        });
    Ok(matched)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_watch_history(
    state: State<'_, AppState>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<WatchHistoryItem>, ApiErrorDto> {
    state
        .client
        .study_center()
        .watch_history(page_num, page_size)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_get_diagnostics(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<StudyPlanSummary, ApiErrorDto> {
    state
        .client
        .study_center()
        .study_plan(business_type)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_diagnostic_questions(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<Vec<DiagnosticQuestion>, ApiErrorDto> {
    state
        .client
        .study_center()
        .diagnostic_questions(business_type)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_submit_diagnostics(
    state: State<'_, AppState>,
    business_type: BusinessType,
    answers: Vec<DiagnosticAnswerInput>,
) -> Result<StudyPlanSummary, ApiErrorDto> {
    state
        .client
        .study_center()
        .submit_diagnostics(business_type, &answers)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_qa_list(
    state: State<'_, AppState>,
    tab: QaTab,
    subject_id: Option<String>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<QaItem>, ApiErrorDto> {
    state
        .client
        .study_center()
        .qa_list(tab, subject_id.as_deref(), page_num, page_size)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_qa_collect_list(
    state: State<'_, AppState>,
    business_type: BusinessType,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<QaItem>, ApiErrorDto> {
    let _ = business_type;
    state
        .client
        .study_center()
        .qa_list(QaTab::Collected, None, page_num, page_size)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_qa_unread(state: State<'_, AppState>) -> Result<QaUnreadStatus, ApiErrorDto> {
    state
        .client
        .study_center()
        .qa_unread_status()
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_qa_subjects(
    state: State<'_, AppState>,
) -> Result<Vec<QaSubjectFilter>, ApiErrorDto> {
    state
        .client
        .study_center()
        .qa_subjects()
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_qa_ask(
    state: State<'_, AppState>,
    request: QaAskRequest,
) -> Result<QaItem, ApiErrorDto> {
    state
        .client
        .study_center()
        .qa_ask(&request)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_notices_list(
    state: State<'_, AppState>,
    group_id: Option<String>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<NoticeItem>, ApiErrorDto> {
    state
        .client
        .study_center()
        .notices(group_id.as_deref(), page_num, page_size)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn study_notices_mark_all_read(state: State<'_, AppState>) -> Result<(), ApiErrorDto> {
    state
        .client
        .study_center()
        .mark_all_notices_read()
        .await
        .map_err(Into::into)
}
