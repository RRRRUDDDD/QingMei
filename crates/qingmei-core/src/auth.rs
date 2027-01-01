//! Native authentication (Zhonghe App QR scan + Phone SMS with official Aliyun Captcha 2.0),
//! session liveness probing (`isGrey` / `getSimpleUserByTokenV2`), and business type switching.

use reqwest::Method;
use serde::Deserialize;
use serde_json::{json, Value};
use qingmei_shared::{
    AuthSessionInfo, BusinessType, QrCodePayload, QrLoginPollResult, QrLoginPollStatus,
    SmsLoginResult,
};

use crate::client::{ApiHost, SessionCredentials, QingMeiClient};
use crate::error::{RiskControlChallenge, QingMeiError, QingMeiResult};
use crate::signer::generate_qr_nanoid;

pub const QR_LOGIN_TTL_SECS: u64 = 120;
pub const ALIYUN_CAPTCHA_REGION: &str = "cn";
pub const ALIYUN_CAPTCHA_SCENE_ID: &str = "134iaoa7";
pub const ALIYUN_CAPTCHA_PREFIX: &str = "tc2dox";
pub const ALIYUN_CAPTCHA_SCRIPT_URL: &str =
    "https://o.alicdn.com/captcha-frontend/aliyunCaptcha/AliyunCaptcha.js";

/// Normalizes a Mainland China mobile number (strips spaces, hyphens, and optional `+86`/`86` prefix).
pub fn normalize_cn_mobile(raw: &str) -> QingMeiResult<String> {
    let cleaned: String = raw
        .trim()
        .chars()
        .filter(|c| !c.is_whitespace() && *c != '-' && *c != '+')
        .collect();
    let phone = if cleaned.len() == 13 && cleaned.starts_with("86") {
        &cleaned[2..]
    } else {
        cleaned.as_str()
    };
    if phone.len() != 11
        || !phone.starts_with('1')
        || !phone.bytes().all(|b| b.is_ascii_digit())
    {
        return Err(QingMeiError::InvalidInput(
            "请输入 11 位手机号".into(),
        ));
    }
    Ok(phone.to_owned())
}

/// Distinguishes genuine Aliyun Captcha / risk-control rejections from normal SMS rate-limit notices.
fn is_captcha_risk_message(msg: &str) -> bool {
    if msg.contains("频繁")
        || msg.contains("上限")
        || msg.contains("稍后再试")
        || msg.contains("稍后重试")
        || msg.contains("请勿重复")
    {
        return false;
    }
    let lower = msg.to_ascii_lowercase();
    lower.contains("captcha")
        || msg.contains("风控")
        || msg.contains("人机")
        || msg.contains("滑块")
        || msg.contains("图形")
        || msg.contains("安全验证")
        || msg.contains("行为验证")
        || msg.contains("校验失败")
        || msg.contains("请先验证")
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawLoginTokenData {
    token: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawSimpleUserV2 {
    #[serde(default, deserialize_with = "qingmei_shared::flex::de_flex_opt_string")]
    user_id: Option<String>,
    nickname: Option<String>,
    headimgurl: Option<String>,
    mobile: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawBusinessTypeItem {
    #[serde(deserialize_with = "qingmei_shared::flex::de_flex_i32")]
    business_type_id: i32,
}

impl QingMeiClient {
    /// Generates a fresh Zhonghe App QR scan login payload (21-char NanoID, 120s TTL, zero CAPTCHA).
    pub fn fetch_qr(&self) -> QrCodePayload {
        let qr_key = generate_qr_nanoid();
        let qr_content = format!(
            "https://www.zhumavip.com/java-api/api/office/userLogin/scanQrCode?action=login&qrCode={qr_key}"
        );
        QrCodePayload {
            qr_key,
            qr_content,
            expires_in_secs: QR_LOGIN_TTL_SECS,
        }
    }

    /// Polls `POST /java-api/api/userLogin/userLogin` once for a QR login key.
    ///
    /// Code `30028` maps to [`QrLoginPollStatus::Waiting`]. On `200` with `data.token`,
    /// credentials are saved to [`crate::SessionStore`] and user profile is hydrated.
    pub async fn poll_qr_login(&self, qr_key: &str) -> QingMeiResult<QrLoginPollResult> {
        let trimmed = qr_key.trim();
        if trimmed.is_empty() {
            return Err(QingMeiError::InvalidInput("登录二维码无效".into()));
        }

        let body = json!({
            "authType": "qrCode",
            "qrCode": trimmed,
            "latestUtmSource": ""
        });
        let envelope = self
            .request_envelope::<RawLoginTokenData>(
                ApiHost::Main,
                Method::POST,
                "/api/userLogin/userLogin",
                &[],
                Some(&body),
                &[],
            )
            .await?;

        if envelope.code_i64() == Some(30028) || envelope.status == 30028 {
            return Ok(QrLoginPollResult {
                status: QrLoginPollStatus::Waiting,
                raw_code: envelope.code_string(),
                message: envelope.msg,
                session: None,
            });
        }

        let raw_code = envelope.code_string();
        if envelope.is_ok() {
            if let Some(token) = envelope
                .data
                .and_then(|d| d.token)
                .filter(|t| !t.is_empty())
            {
                let info = self.persist_token_and_hydrate(token).await?;
                return Ok(QrLoginPollResult {
                    status: QrLoginPollStatus::Confirmed,
                    raw_code,
                    message: envelope.msg,
                    session: Some(info),
                });
            }
        }

        if let Some(msg) = envelope.msg.as_deref() {
            if msg.contains("已扫码") || msg.contains("待确认") || msg.contains("请在手机") {
                return Ok(QrLoginPollResult {
                    status: QrLoginPollStatus::Scanned,
                    raw_code,
                    message: envelope.msg,
                    session: None,
                });
            }
            if msg.contains("过期") || msg.contains("失效") {
                return Ok(QrLoginPollResult {
                    status: QrLoginPollStatus::Expired,
                    raw_code,
                    message: envelope.msg,
                    session: None,
                });
            }
            if msg.contains("取消") {
                return Ok(QrLoginPollResult {
                    status: QrLoginPollStatus::Cancelled,
                    raw_code,
                    message: envelope.msg,
                    session: None,
                });
            }
        }

        Err(QingMeiError::Api {
            status: envelope.status,
            code: raw_code,
            message: envelope
                .msg
                .unwrap_or_else(|| "扫码状态查询失败，请重试".into()),
            trace_id: envelope.trace_id,
        })
    }

    /// Requests an SMS login verification code (`POST /api/office/userLogin/sendSmsLoginCode`).
    ///
    /// Zhuma requires official Aliyun Captcha 2.0 (`captchaVerifyParam`). When absent, this
    /// returns [`QingMeiError::RiskControlRequired`] so the UI displays the official captcha widget
    /// for manual completion (never bypassed).
    pub async fn send_sms(
        &self,
        mobile: &str,
        captcha_verify_param: Option<&str>,
    ) -> QingMeiResult<SmsLoginResult> {
        let phone = normalize_cn_mobile(mobile)?;

        let captcha_param = match captcha_verify_param
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            Some(p) => p,
            None => {
                return Err(QingMeiError::RiskControlRequired(Box::new(
                    RiskControlChallenge {
                        message: "请先完成安全验证".into(),
                        captcha_region: ALIYUN_CAPTCHA_REGION.into(),
                        captcha_scene_id: ALIYUN_CAPTCHA_SCENE_ID.into(),
                        captcha_prefix: ALIYUN_CAPTCHA_PREFIX.into(),
                        captcha_url: Some(ALIYUN_CAPTCHA_SCRIPT_URL.into()),
                        captcha_app_id: Some(ALIYUN_CAPTCHA_SCENE_ID.into()),
                    },
                )));
            }
        };

        let body = json!({ "mobile": phone });
        let envelope = self
            .request_envelope::<Value>(
                ApiHost::Main,
                Method::POST,
                "/api/office/userLogin/sendSmsLoginCode",
                &[],
                Some(&body),
                &[("captchaVerifyParam", captcha_param)],
            )
            .await?;

        if envelope.is_ok() {
            return Ok(SmsLoginResult {
                success: true,
                risk_control_required: false,
                captcha_region: None,
                captcha_scene_id: None,
                captcha_prefix: None,
                captcha_url: None,
                captcha_app_id: None,
                message: envelope.msg,
                session: None,
            });
        }

        let msg = envelope
            .msg
            .clone()
            .unwrap_or_else(|| "验证码发送失败，请稍后重试".into());
        if is_captcha_risk_message(&msg) {
            return Ok(SmsLoginResult {
                success: false,
                risk_control_required: true,
                captcha_region: Some(ALIYUN_CAPTCHA_REGION.into()),
                captcha_scene_id: Some(ALIYUN_CAPTCHA_SCENE_ID.into()),
                captcha_prefix: Some(ALIYUN_CAPTCHA_PREFIX.into()),
                captcha_url: Some(ALIYUN_CAPTCHA_SCRIPT_URL.into()),
                captcha_app_id: Some(ALIYUN_CAPTCHA_SCENE_ID.into()),
                message: Some(msg),
                session: None,
            });
        }

        Err(QingMeiError::Api {
            status: envelope.status,
            code: envelope.code_string(),
            message: msg,
            trace_id: envelope.trace_id,
        })
    }

    /// Submits phone + SMS verification code (`POST /api/office/userLogin/userLogin`).
    pub async fn login_sms(&self, mobile: &str, sms_code: &str) -> QingMeiResult<SmsLoginResult> {
        let phone = normalize_cn_mobile(mobile)?;
        let code: String = sms_code
            .trim()
            .chars()
            .filter(|c| !c.is_whitespace())
            .collect();
        if code.len() < 4 || code.len() > 8 || !code.bytes().all(|b| b.is_ascii_digit()) {
            return Err(QingMeiError::InvalidInput(
                "请输入 4~8 位数字验证码".into(),
            ));
        }

        let body = json!({
            "mobile": phone,
            "code": code,
            "authType": "sms",
            "latestUtmSource": ""
        });
        let envelope = self
            .request_envelope::<RawLoginTokenData>(
                ApiHost::Main,
                Method::POST,
                "/api/office/userLogin/userLogin",
                &[],
                Some(&body),
                &[],
            )
            .await?;

        let raw_code = envelope.code_string();
        if envelope.is_ok() {
            if let Some(token) = envelope
                .data
                .and_then(|d| d.token)
                .filter(|t| !t.is_empty())
            {
                let info = self.persist_token_and_hydrate(token).await?;
                return Ok(SmsLoginResult {
                    success: true,
                    risk_control_required: false,
                    captcha_region: None,
                    captcha_scene_id: None,
                    captcha_prefix: None,
                    captcha_url: None,
                    captcha_app_id: None,
                    message: envelope.msg,
                    session: Some(info),
                });
            }
        }

        Err(QingMeiError::Api {
            status: envelope.status,
            code: raw_code,
            message: envelope.msg.unwrap_or_else(|| "登录失败，请重试".into()),
            trace_id: envelope.trace_id,
        })
    }

    /// Public health/grey-release probe (`GET /api/office/userLogin/isGrey`).
    pub async fn is_grey(&self) -> QingMeiResult<i32> {
        self.get_main("/api/office/userLogin/isGrey", &[]).await
    }

    /// Validates active credentials against `getSimpleUserByTokenV2` and refreshes stored metadata.
    pub async fn check_session(&self) -> QingMeiResult<AuthSessionInfo> {
        let mut creds = self
            .session_store()
            .load()?
            .ok_or_else(|| QingMeiError::SessionExpired("登录已过期，请重新登录".into()))?;
        if creds.mtoken.is_empty() {
            return Err(QingMeiError::SessionExpired("登录已过期，请重新登录".into()));
        }

        let user: RawSimpleUserV2 = self
            .get_main("/api/office/user/getSimpleUserByTokenV2", &[])
            .await?;
        creds.user_id = user.user_id.or(creds.user_id);
        creds.nickname = user.nickname.or(creds.nickname);
        creds.avatar_url = user.headimgurl.or(creds.avatar_url);
        creds.masked_phone = user.mobile.or(creds.masked_phone);
        self.set_cached_business_type(creds.business_type);
        self.session_store().save(&creds)?;
        Ok(creds.to_public_info())
    }

    /// Queries the user's active exam business type (`selectBusinessV2`).
    pub async fn fetch_business_type(&self) -> QingMeiResult<BusinessType> {
        let list: Vec<RawBusinessTypeItem> = self
            .get_main(
                "/api/office/student/businessType/selectBusinessV2",
                &[("moduleId", "02,03".to_owned()), ("type", "0".to_owned())],
            )
            .await?;
        let active = list
            .first()
            .and_then(|item| BusinessType::from_id(item.business_type_id))
            .unwrap_or(BusinessType::Fakao);

        self.set_cached_business_type(active);
        if let Some(mut creds) = self.session_store().load()? {
            creds.business_type = active;
            self.session_store().save(&creds)?;
        }
        Ok(active)
    }

    /// Switches the user's active business type (`POST /api/office/student/businessType/insert`).
    pub async fn switch_business_type(&self, business_type: BusinessType) -> QingMeiResult<()> {
        let ordered = match business_type {
            BusinessType::Fakao => [BusinessType::Fakao.id(), BusinessType::Fashuo.id()],
            BusinessType::Fashuo => [BusinessType::Fashuo.id(), BusinessType::Fakao.id()],
        };
        let body = json!({ "businessTypeIds": ordered });
        crate::api::post_main_unit(
            self,
            "/api/office/student/businessType/insert",
            &body,
        )
        .await?;

        self.set_cached_business_type(business_type);
        if let Some(mut creds) = self.session_store().load()? {
            creds.business_type = business_type;
            self.session_store().save(&creds)?;
        }
        Ok(())
    }

    /// Revokes the signing session, calls server logout, and clears local session credentials.
    ///
    /// Tolerates corrupted local session files so users are never locked out of logging out.
    pub async fn logout(&self) -> QingMeiResult<()> {
        let user_id = self
            .session_store()
            .load()
            .ok()
            .flatten()
            .and_then(|c| c.user_id)
            .unwrap_or_default();

        self.revoke_signing_session().await;

        let body = json!({ "userId": user_id });
        let _ = self
            .request_envelope::<Value>(
                ApiHost::Main,
                Method::POST,
                "/api/office/userLogin/logout",
                &[],
                Some(&body),
                &[],
            )
            .await;

        self.session_store().clear()?;
        self.set_cached_business_type(BusinessType::Fakao);
        Ok(())
    }

    async fn persist_token_and_hydrate(&self, token: String) -> QingMeiResult<AuthSessionInfo> {
        let prev_biz = self
            .session_store()
            .load()
            .ok()
            .flatten()
            .map(|c| c.business_type)
            .unwrap_or_else(|| self.current_business_type());

        let initial = SessionCredentials {
            mtoken: token.clone(),
            stoken: token,
            x_sld: self.device_id(),
            business_type: prev_biz,
            user_id: None,
            nickname: None,
            avatar_url: None,
            masked_phone: None,
        };
        self.session_store().save(&initial)?;
        self.set_cached_business_type(prev_biz);
        self.clear_signing_session().await;

        match self.check_session().await {
            Ok(mut info) => {
                match self.fetch_business_type().await {
                    Ok(biz) => info.business_type = biz,
                    Err(err @ QingMeiError::SessionExpired(_)) => return Err(err),
                    Err(_) => {}
                }
                Ok(info)
            }
            Err(err @ QingMeiError::SessionExpired(_)) => Err(err),
            Err(_) => Ok(initial.to_public_info()),
        }
    }
}
