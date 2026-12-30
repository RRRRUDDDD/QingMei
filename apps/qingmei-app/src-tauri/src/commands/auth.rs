//! Section 1: Auth & Session IPC commands (9 commands).

use tauri::State;
use qingmei_core::QingMeiError;
use qingmei_shared::{
    ApiErrorDto, AuthSessionInfo, BusinessType, NavbarExpressInfo, QrCodePayload,
    QrLoginPollResult, SmsLoginResult,
};

use crate::state::AppState;

#[tauri::command(rename_all = "snake_case")]
pub async fn auth_status(state: State<'_, AppState>) -> Result<AuthSessionInfo, ApiErrorDto> {
    let maybe_creds = state
        .client
        .session_store()
        .load()
        .map_err(ApiErrorDto::from)?;

    let Some(creds) = maybe_creds.filter(|c| !c.mtoken.is_empty()) else {
        let default_biz = state
            .db
            .get_preferences()
            .map(|p| p.default_business_type)
            .unwrap_or_default();
        return Ok(AuthSessionInfo {
            is_authenticated: false,
            business_type: default_biz,
            device_id: Some(state.client.device_id()),
            ..AuthSessionInfo::default()
        });
    };

    match state.client.check_session().await {
        Ok(info) => Ok(info),
        Err(QingMeiError::SessionExpired(_)) => Ok(AuthSessionInfo {
            is_authenticated: false,
            business_type: creds.business_type,
            device_id: Some(state.client.device_id()),
            ..AuthSessionInfo::default()
        }),
        // Preserve offline usability when the user has a stored session but no network.
        Err(QingMeiError::Network(_)) => Ok(creds.to_public_info()),
        Err(err) => Err(err.into()),
    }
}

#[tauri::command(rename_all = "snake_case")]
pub async fn auth_fetch_qr(state: State<'_, AppState>) -> Result<QrCodePayload, ApiErrorDto> {
    Ok(state.client.fetch_qr())
}

#[tauri::command(rename_all = "snake_case")]
pub async fn auth_poll_qr(
    state: State<'_, AppState>,
    qr_key: String,
) -> Result<QrLoginPollResult, ApiErrorDto> {
    state
        .client
        .poll_qr_login(&qr_key)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn auth_send_sms(
    state: State<'_, AppState>,
    mobile: String,
    captcha_verify_param: Option<String>,
) -> Result<SmsLoginResult, ApiErrorDto> {
    state
        .client
        .send_sms(&mobile, captcha_verify_param.as_deref())
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn auth_login_sms(
    state: State<'_, AppState>,
    mobile: String,
    sms_code: String,
) -> Result<SmsLoginResult, ApiErrorDto> {
    state
        .client
        .login_sms(&mobile, &sms_code)
        .await
        .map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn auth_logout(state: State<'_, AppState>) -> Result<(), ApiErrorDto> {
    state.client.logout().await.map_err(Into::into)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn session_get_business_types(
    state: State<'_, AppState>,
) -> Result<Vec<BusinessType>, ApiErrorDto> {
    let active = match state.client.session().current_business_type().await {
        Ok(biz) => biz,
        Err(_) => state
            .client
            .session_store()
            .load()
            .ok()
            .flatten()
            .map(|c| c.business_type)
            .or_else(|| {
                state
                    .db
                    .get_preferences()
                    .ok()
                    .map(|p| p.default_business_type)
            })
            .unwrap_or(BusinessType::Fakao),
    };

    let ordered = match active {
        BusinessType::Fakao => vec![BusinessType::Fakao, BusinessType::Fashuo],
        BusinessType::Fashuo => vec![BusinessType::Fashuo, BusinessType::Fakao],
    };
    Ok(ordered)
}

#[tauri::command(rename_all = "snake_case")]
pub async fn session_switch_business_type(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<(), ApiErrorDto> {
    if let Ok(mut prefs) = state.db.get_preferences() {
        prefs.default_business_type = business_type;
        let _ = state.db.save_preferences(&prefs);
    }

    let has_session = state
        .client
        .session_store()
        .load()
        .ok()
        .flatten()
        .is_some_and(|c| !c.mtoken.is_empty());

    if has_session {
        state
            .client
            .session()
            .switch_business_type(business_type)
            .await
            .map_err(ApiErrorDto::from)?;
    }

    Ok(())
}

#[tauri::command(rename_all = "snake_case")]
pub async fn session_navbar_express(
    state: State<'_, AppState>,
    business_type: BusinessType,
) -> Result<NavbarExpressInfo, ApiErrorDto> {
    state
        .client
        .session()
        .navbar_express(business_type)
        .await
        .map_err(Into::into)
}
