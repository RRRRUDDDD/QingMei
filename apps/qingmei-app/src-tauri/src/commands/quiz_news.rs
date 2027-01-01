//! Section 8: Learning Effect Quiz, Experience Posts & News IPC commands (11 commands).

use qingmei_shared::{
    ApiErrorDto, BusinessType, ExperienceCategoryTab, ExperiencePostDetail, ExperiencePostSummary,
    HotTagItem, NewsCategory, NewsDetail, NewsSummary, PageResult, QuizFilterParams, QuizItem,
    QuizSkuOption,
};
use tauri::State;

use crate::state::AppState;

#[tauri::command(rename_all = "snake_case")]
pub async fn quiz_list(
    state: State<'_, AppState>,
    params: QuizFilterParams,
) -> Result<PageResult<QuizItem>, ApiErrorDto> {
    state.service.quiz_list(&params).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn quiz_sku_list(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<Vec<QuizSkuOption>, ApiErrorDto> {
    state.service.quiz_sku_list(business_type).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exp_category_tabs(
    state: State<'_, AppState>,
) -> Result<Vec<ExperienceCategoryTab>, ApiErrorDto> {
    state.service.exp_category_tabs().await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exp_list(
    state: State<'_, AppState>,
    category_id: Option<String>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<ExperiencePostSummary>, ApiErrorDto> {
    state
        .service
        .exp_list(category_id.as_deref(), page_num, page_size)
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exp_detail(
    state: State<'_, AppState>,
    post_id: String,
) -> Result<ExperiencePostDetail, ApiErrorDto> {
    state.service.exp_detail(&post_id).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exp_like(
    state: State<'_, AppState>,
    post_id: String,
    liked: bool,
) -> Result<(), ApiErrorDto> {
    state.service.exp_like(&post_id, liked).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn news_categories(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<Vec<NewsCategory>, ApiErrorDto> {
    state.service.news_categories(business_type).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn news_list(
    state: State<'_, AppState>,
    business_type: BusinessType,
    category_id: Option<String>,
    tag: Option<String>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<NewsSummary>, ApiErrorDto> {
    state
        .service
        .news_list(
            business_type,
            category_id.as_deref(),
            tag.as_deref(),
            page_num,
            page_size,
        )
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn news_detail(
    state: State<'_, AppState>,
    news_id: String,
) -> Result<NewsDetail, ApiErrorDto> {
    state.service.news_detail(&news_id).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn news_hot(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<Vec<NewsSummary>, ApiErrorDto> {
    state.service.news_hot(business_type).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn news_hot_tags(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<Vec<HotTagItem>, ApiErrorDto> {
    state.service.news_hot_tags(business_type).await
}
