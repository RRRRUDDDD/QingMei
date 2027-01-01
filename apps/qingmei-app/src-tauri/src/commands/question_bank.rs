//! Section 2: Question Bank IPC commands (9 commands).

use qingmei_shared::{
    ApiErrorDto, BusinessType, CatalogMode, CatalogNode, ClearRecordRequest, PageResult,
    PastExamYearGroup, QuestionBankLobby, QuestionSearchItem, QuestionSearchRequest,
    SelectedCaseCatalogItem, SelectedCaseMode, SmartVolumeCatalogItem, SmartVolumeFilterOptions,
    SmartVolumeRequest,
};
use tauri::State;

use crate::state::AppState;

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_lobby(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<QuestionBankLobby, ApiErrorDto> {
    state.service.qb_lobby(business_type).await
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
        .service
        .qb_catalog_tree(business_type, &subject_id, parent_id.as_deref(), mode)
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_past_exams(
    state: State<'_, AppState>,
    business_type: BusinessType,
    is_subjective: bool,
) -> Result<Vec<PastExamYearGroup>, ApiErrorDto> {
    state
        .service
        .qb_past_exams(business_type, is_subjective)
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_selected_cases(
    state: State<'_, AppState>,
    mode: SelectedCaseMode,
    parent_id: Option<String>,
) -> Result<Vec<SelectedCaseCatalogItem>, ApiErrorDto> {
    state
        .service
        .qb_selected_cases(mode, parent_id.as_deref())
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_smart_volume_filters(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<SmartVolumeFilterOptions, ApiErrorDto> {
    state.service.qb_smart_volume_filters(business_type).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_smart_volumes(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<Vec<SmartVolumeCatalogItem>, ApiErrorDto> {
    state.service.qb_smart_volumes(business_type).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_generate_smart_volume(
    state: State<'_, AppState>,
    request: SmartVolumeRequest,
) -> Result<SmartVolumeCatalogItem, ApiErrorDto> {
    state.service.qb_generate_smart_volume(&request).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_search_questions(
    state: State<'_, AppState>,
    request: QuestionSearchRequest,
) -> Result<PageResult<QuestionSearchItem>, ApiErrorDto> {
    state.service.qb_search_questions(&request).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn qb_clear_records(
    state: State<'_, AppState>,
    request: ClearRecordRequest,
) -> Result<(), ApiErrorDto> {
    state.service.qb_clear_records(&request).await
}
