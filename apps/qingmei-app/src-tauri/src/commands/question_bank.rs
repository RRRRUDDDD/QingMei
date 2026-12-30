//! Section 2: Question Bank IPC commands (9 commands).

use tauri::State;
use qingmei_shared::{
    ApiErrorDto, BusinessType, CatalogMode, CatalogNode, ClearRecordRequest, PageResult,
    PastExamYearGroup, QuestionBankLobby, QuestionSearchItem, QuestionSearchRequest,
    SelectedCaseCatalogItem, SelectedCaseMode, SmartVolumeCatalogItem, SmartVolumeFilterOptions,
    SmartVolumeRequest,
};

use crate::state::AppState;

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_lobby(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<QuestionBankLobby, ApiErrorDto> {
    state
        .client
        .question_bank()
        .lobby(business_type)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_catalog_tree(
    state: State<'_, AppState>,
    business_type: BusinessType,
    subject_id: String,
    parent_id: Option<String>,
    mode: CatalogMode,
) -> Result<Vec<CatalogNode>, ApiErrorDto> {
    state
        .client
        .question_bank()
        .catalog_tree(business_type, &subject_id, parent_id.as_deref(), mode)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_past_exams(
    state: State<'_, AppState>,
    business_type: BusinessType,
    is_subjective: bool,
) -> Result<Vec<PastExamYearGroup>, ApiErrorDto> {
    state
        .client
        .question_bank()
        .past_exams(business_type, is_subjective)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_selected_cases(
    state: State<'_, AppState>,
    mode: SelectedCaseMode,
    parent_id: Option<String>,
) -> Result<Vec<SelectedCaseCatalogItem>, ApiErrorDto> {
    state
        .client
        .question_bank()
        .selected_cases(mode, parent_id.as_deref())
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_smart_volume_filters(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<SmartVolumeFilterOptions, ApiErrorDto> {
    state
        .client
        .question_bank()
        .smart_volume_filters(business_type)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_smart_volumes(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<Vec<SmartVolumeCatalogItem>, ApiErrorDto> {
    state
        .client
        .question_bank()
        .smart_volumes(business_type)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_generate_smart_volume(
    state: State<'_, AppState>,
    request: SmartVolumeRequest,
) -> Result<SmartVolumeCatalogItem, ApiErrorDto> {
    state
        .client
        .question_bank()
        .generate_smart_volume(&request)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_search_questions(
    state: State<'_, AppState>,
    request: QuestionSearchRequest,
) -> Result<PageResult<QuestionSearchItem>, ApiErrorDto> {
    state
        .client
        .question_bank()
        .search_questions(&request)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_clear_records(
    state: State<'_, AppState>,
    request: ClearRecordRequest,
) -> Result<(), ApiErrorDto> {
    state
        .client
        .question_bank()
        .clear_records(&request)
        .await
        .map_err(Into::into)
}
