//! Section 8: Learning Effect Quiz, Experience Posts & News IPC commands (11 commands).

use reqwest::Method;
use serde_json::{json, Value};
use tauri::State;
use qingmei_core::client::ApiHost;
use qingmei_core::QingMeiError;
use qingmei_shared::{
    ApiErrorDto, BusinessType, ExperienceCategoryTab, ExperiencePostDetail, ExperiencePostSummary,
    HotTagItem, NewsCategory, NewsDetail, NewsSummary, PageResult, QuizFilterParams, QuizItem,
    QuizSkuOption,
};

use crate::state::AppState;

#[tauri::command(rename_all = "snake_case")]
pub async fn quiz_list(
    state: State<'_, AppState>,
    params: QuizFilterParams,
) -> Result<PageResult<QuizItem>, ApiErrorDto> {
    state
        .client
        .quiz_news()
        .quizzes(&params)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn quiz_sku_list(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<Vec<QuizSkuOption>, ApiErrorDto> {
    state
        .client
        .quiz_news()
        .quiz_skus(business_type)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exp_category_tabs(
    state: State<'_, AppState>,
) -> Result<Vec<ExperienceCategoryTab>, ApiErrorDto> {
    state
        .client
        .quiz_news()
        .experience_categories()
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exp_list(
    state: State<'_, AppState>,
    category_id: Option<String>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<ExperiencePostSummary>, ApiErrorDto> {
    state
        .client
        .quiz_news()
        .experience_posts(category_id.as_deref(), page_num, page_size)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exp_detail(
    state: State<'_, AppState>,
    post_id: String,
) -> Result<ExperiencePostDetail, ApiErrorDto> {
    state
        .client
        .quiz_news()
        .experience_post_detail(&post_id)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn exp_like(
    state: State<'_, AppState>,
    post_id: String,
    liked: bool,
) -> Result<(), ApiErrorDto> {
    let user_id = state
        .client
        .session_store()
        .load()
        .map_err(ApiErrorDto::from)?
        .and_then(|c| c.user_id)
        .unwrap_or_default();

    // Per `docs/protocol-spec.md`: `updateType = 1` (like) / `3` (unlike).
    let update_type = if liked { 1 } else { 3 };
    let id_val = post_id
        .parse::<i64>()
        .map(Value::from)
        .unwrap_or_else(|_| Value::from(post_id));
    let body = json!({
        "id": id_val,
        "updateType": update_type,
        "userId": user_id,
    });

    let envelope = state
        .client
        .request_envelope::<Value>(
            ApiHost::Main,
            Method::POST,
            "/api/experience/sharing/update",
            &[],
            Some(&body),
            &[],
        )
        .await
        .map_err(ApiErrorDto::from)?;

    if envelope.is_session_expired() {
        return Err(QingMeiError::SessionExpired(
            envelope
                .msg
                .unwrap_or_else(|| "session expired while liking experience post".into()),
        )
        .into());
    }

    if !envelope.is_ok() {
        return Err(QingMeiError::Api {
            status: envelope.status,
            code: envelope.code_string(),
            message: envelope
                .msg
                .unwrap_or_else(|| "failed to update experience post like state".into()),
            trace_id: envelope.trace_id,
        }
        .into());
    }

    Ok(())
}

#[tauri::command(rename_all = "snake_case")]
pub async fn news_categories(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<Vec<NewsCategory>, ApiErrorDto> {
    state
        .client
        .quiz_news()
        .news_categories(business_type)
        .await
        .map_err(Into::into)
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
        .client
        .quiz_news()
        .news_list(
            business_type,
            category_id.as_deref(),
            tag.as_deref(),
            page_num,
            page_size,
        )
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn news_detail(
    state: State<'_, AppState>,
    news_id: String,
) -> Result<NewsDetail, ApiErrorDto> {
    state
        .client
        .quiz_news()
        .news_detail(&news_id)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn news_hot(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<Vec<NewsSummary>, ApiErrorDto> {
    state
        .client
        .quiz_news()
        .hot_news(business_type)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn news_hot_tags(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<Vec<HotTagItem>, ApiErrorDto> {
    state
        .client
        .quiz_news()
        .hot_tags(business_type)
        .await
        .map_err(Into::into)
}
