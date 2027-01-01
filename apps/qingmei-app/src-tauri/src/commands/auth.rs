//! Section 1: Auth & Session IPC commands (9 commands).

use qingmei_shared::{
    ApiErrorDto, AuthSessionInfo, BusinessType, NavbarExpressInfo, QrCodePayload,
    QrLoginPollResult, SmsLoginResult,
};
use tauri::State;

use crate::state::AppState;

#[tauri::command(rename_all = "snake_case")]
pub async fn auth_status(state: State<'_, AppState>) -> Result<AuthSessionInfo, ApiErrorDto> {
    state.service.auth_status().await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn auth_fetch_qr(state: State<'_, AppState>) -> Result<QrCodePayload, ApiErrorDto> {
    Ok(state.service.auth_fetch_qr())
}

#[tauri::command(rename_all = "snake_case")]
pub async fn auth_poll_qr(
    state: State<'_, AppState>,
    qr_key: String,
) -> Result<QrLoginPollResult, ApiErrorDto> {
    state.service.auth_poll_qr(&qr_key).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn auth_send_sms(
    state: State<'_, AppState>,
    mobile: String,
    captcha_verify_param: Option<String>,
) -> Result<SmsLoginResult, ApiErrorDto> {
    state
        .service
        .auth_send_sms(&mobile, captcha_verify_param.as_deref())
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn auth_login_sms(
    state: State<'_, AppState>,
    mobile: String,
    sms_code: String,
) -> Result<SmsLoginResult, ApiErrorDto> {
    state.service.auth_login_sms(&mobile, &sms_code).await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn auth_logout(state: State<'_, AppState>) -> Result<(), ApiErrorDto> {
    state.service.auth_logout().await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn session_get_business_types(
    state: State<'_, AppState>,
) -> Result<Vec<BusinessType>, ApiErrorDto> {
    state.service.session_get_business_types().await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn session_switch_business_type(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<(), ApiErrorDto> {
    state
        .service
        .session_switch_business_type(business_type)
        .await
}

#[tauri::command(rename_all = "snake_case")]
pub async fn session_navbar_express(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<NavbarExpressInfo, ApiErrorDto> {
    state.service.session_navbar_express(business_type).await
}
