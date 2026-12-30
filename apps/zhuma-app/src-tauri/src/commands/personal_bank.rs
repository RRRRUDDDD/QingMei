//! Section 4: Personal Bank & Export IPC commands (9 commands).

use tauri::State;
use zhuma_shared::{
    ApiErrorDto, BusinessType, ExportQuestionsRequest, ExportQuestionsResult, PageResult,
    PersonalBankGroupMode, PersonalBankGroupNode, PersonalBankSection, PersonalBankStats,
    PracticeHistoryItem, PracticeHistoryTab, QuestionItem, QuestionNote, SaveQuestionNoteRequest,
    TeacherVideoSignInfo, TeacherVideoSignRequest, WrongRemovalRule,
};

use crate::state::AppState;

#[tauri::command(rename_all = "snake_case")]
pub async fn pb_stats(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<PersonalBankStats, ApiErrorDto> {
    state
        .client
        .personal_bank()
        .stats(business_type)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn pb_list_by_knowledge(
    state: State<'_, AppState>,
    business_type: BusinessType,
    section: PersonalBankSection,
    mode: PersonalBankGroupMode,
) -> Result<Vec<PersonalBankGroupNode>, ApiErrorDto> {
    let _ = section;
    state
        .client
        .personal_bank()
        .wrong_groups(business_type, mode)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn pb_detail_by_knowledge(
    state: State<'_, AppState>,
    business_type: BusinessType,
    section: PersonalBankSection,
    group_id: String,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<QuestionItem>, ApiErrorDto> {
    let _ = section;
    state
        .client
        .personal_bank()
        .group_questions(business_type, &group_id, page_num, page_size)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn pb_set_wrong_removal_rule(
    state: State<'_, AppState>,
    business_type: BusinessType,
    rule: WrongRemovalRule,
) -> Result<(), ApiErrorDto> {
    state
        .client
        .personal_bank()
        .set_wrong_removal_rule(business_type, rule)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn pb_toggle_favorite(
    state: State<'_, AppState>,
    question_id: String,
    favorited: bool,
) -> Result<(), ApiErrorDto> {
    state
        .client
        .personal_bank()
        .set_favorite(&question_id, favorited)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn pb_save_note(
    state: State<'_, AppState>,
    request: SaveQuestionNoteRequest,
) -> Result<QuestionNote, ApiErrorDto> {
    state
        .client
        .personal_bank()
        .save_note(&request)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn pb_practice_history(
    state: State<'_, AppState>,
    business_type: BusinessType,
    tab: PracticeHistoryTab,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<PracticeHistoryItem>, ApiErrorDto> {
    state
        .client
        .personal_bank()
        .practice_history(business_type, tab, page_num, page_size)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn pb_teacher_video_sign(
    state: State<'_, AppState>,
    request: TeacherVideoSignRequest,
) -> Result<TeacherVideoSignInfo, ApiErrorDto> {
    state
        .client
        .personal_bank()
        .sign_teacher_video(&request)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn pb_export_notes_or_wrong(
    state: State<'_, AppState>,
    request: ExportQuestionsRequest,
) -> Result<ExportQuestionsResult, ApiErrorDto> {
    state
        .client
        .personal_bank()
        .export_questions(&request)
        .await
        .map_err(Into::into)
}
