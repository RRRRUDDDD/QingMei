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
            return Err(QingMeiError::InvalidInput("qr_key cannot be empty".into()));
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

        Err(QingMeiError::Api {
            status: envelope.status,
            code: raw_code,
            message: envelope
                .msg
                .unwrap_or_else(|| "QR login poll failed".into()),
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
        let phone = mobile.trim();
        if phone.len() != 11 || !phone.bytes().all(|b| b.is_ascii_digit()) {
            return Err(QingMeiError::InvalidInput(
                "mobile number must be 11 ASCII digits".into(),
            ));
        }

        let captcha_param = match captcha_verify_param
            .map(str::trim)
            .filter(|s| !s.is_empty())
        {
            Some(p) => p,
            None => {
                return Err(QingMeiError::RiskControlRequired(Box::new(
                    RiskControlChallenge {
                        message: "official Aliyun Captcha 2.0 verification is required before sending SMS code".into(),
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
            .unwrap_or_else(|| "failed to send SMS verification code".into());
        if msg.contains("验证") || msg.contains("captcha") || msg.contains("风控") {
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
        let phone = mobile.trim();
        let code = sms_code.trim();
        if phone.len() != 11 || !phone.bytes().all(|b| b.is_ascii_digit()) {
            return Err(QingMeiError::InvalidInput(
                "mobile number must be 11 ASCII digits".into(),
            ));
        }
        if code.is_empty() {
            return Err(QingMeiError::InvalidInput(
                "SMS verification code cannot be empty".into(),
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
            message: envelope.msg.unwrap_or_else(|| "SMS login failed".into()),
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
            .ok_or_else(|| QingMeiError::SessionExpired("no active session stored".into()))?;
        if creds.mtoken.is_empty() {
            return Err(QingMeiError::SessionExpired("stored token is empty".into()));
        }

        let user: RawSimpleUserV2 = self
            .get_main("/api/office/user/getSimpleUserByTokenV2", &[])
            .await?;
        creds.user_id = user.user_id.or(creds.user_id);
        creds.nickname = user.nickname.or(creds.nickname);
        creds.avatar_url = user.headimgurl.or(creds.avatar_url);
        creds.masked_phone = user.mobile.or(creds.masked_phone);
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
        let _ = self
            .request_envelope::<Value>(
                ApiHost::Main,
                Method::POST,
                "/api/office/student/businessType/insert",
                &[],
                Some(&body),
                &[],
            )
            .await?;

        if let Some(mut creds) = self.session_store().load()? {
            creds.business_type = business_type;
            self.session_store().save(&creds)?;
        }
        Ok(())
    }

    /// Revokes the signing session, calls server logout, and clears local session credentials.
    pub async fn logout(&self) -> QingMeiResult<()> {
        let user_id = self
            .session_store()
            .load()?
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
        Ok(())
    }

    async fn persist_token_and_hydrate(&self, token: String) -> QingMeiResult<AuthSessionInfo> {
        let prev_biz = self
            .session_store()
            .load()?
            .map(|c| c.business_type)
            .unwrap_or(BusinessType::Fakao);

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
        self.clear_signing_session().await;

        match self.check_session().await {
            Ok(info) => Ok(info),
            Err(_) => Ok(initial.to_public_info()),
        }
    }
}
