use thiserror::Error;

/// Details returned when Zhuma risk control requires official human verification
/// (e.g. Aliyun Captcha 2.0 before sending SMS verification code).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RiskControlChallenge {
    pub message: String,
    pub captcha_region: String,
    pub captcha_scene_id: String,
    pub captcha_prefix: String,
    pub captcha_url: Option<String>,
    pub captcha_app_id: Option<String>,
}

/// Unified error type across `qingmei-core` HTTP, auth, signing, storage, and sync layers.
#[derive(Debug, Error)]
pub enum QingMeiError {
    #[error("network error: {0}")]
    Network(#[from] reqwest::Error),

    #[error("session expired or unauthorized: {0}")]
    SessionExpired(String),

    #[error("api error (status={status}, code={code:?}): {message}")]
    Api {
        status: i32,
        code: Option<String>,
        message: String,
        trace_id: Option<String>,
    },

    #[error("request signing error: {0}")]
    Sign(String),

    #[error("local storage error: {0}")]
    Storage(String),

    #[error("serialization error: {0}")]
    Serialization(#[from] serde_json::Error),

    #[error("risk control verification required: {}", .0.message)]
    RiskControlRequired(Box<RiskControlChallenge>),

    #[error("invalid input: {0}")]
    InvalidInput(String),
}

impl From<rusqlite::Error> for QingMeiError {
    fn from(err: rusqlite::Error) -> Self {
        Self::Storage(err.to_string())
    }
}

impl From<std::io::Error> for QingMeiError {
    fn from(err: std::io::Error) -> Self {
        Self::Storage(err.to_string())
    }
}

impl QingMeiError {
    /// Returns a concise, user-facing error message suitable for UI presentation.
    pub fn user_message(&self) -> String {
        match self {
            Self::SessionExpired(msg) => {
                if msg.trim().is_empty() {
                    "登录已过期，请重新登录".into()
                } else {
                    msg.clone()
                }
            }
            Self::RiskControlRequired(challenge) => challenge.message.clone(),
            Self::Api { message, .. } => {
                if message.trim().is_empty() {
                    "请求失败，请稍后重试".into()
                } else {
                    message.clone()
                }
            }
            Self::Network(e) => {
                if e.is_timeout() {
                    "网络请求超时，请稍后重试".into()
                } else if e.is_connect() {
                    "网络连接失败，请检查网络".into()
                } else {
                    "网络请求失败，请稍后重试".into()
                }
            }
            Self::Sign(msg) | Self::Storage(msg) | Self::InvalidInput(msg) => msg.clone(),
            Self::Serialization(_) => "数据解析失败，请稍后重试".into(),
        }
    }
}

impl From<QingMeiError> for qingmei_shared::ApiErrorDto {
    fn from(err: QingMeiError) -> Self {
        let user_msg = err.user_message();
        match err {
            QingMeiError::SessionExpired(_) => Self {
                code: "SESSION_EXPIRED".into(),
                message: user_msg,
                session_expired: true,
                ..Self::default()
            },
            QingMeiError::RiskControlRequired(challenge) => Self {
                code: "RISK_CONTROL_REQUIRED".into(),
                message: challenge.message,
                risk_control_required: true,
                captcha_region: Some(challenge.captcha_region),
                captcha_scene_id: Some(challenge.captcha_scene_id),
                captcha_prefix: Some(challenge.captcha_prefix),
                captcha_url: challenge.captcha_url,
                ..Self::default()
            },
            QingMeiError::Api { code, .. } => Self {
                code: code.unwrap_or_else(|| "API_ERROR".into()),
                message: user_msg,
                ..Self::default()
            },
            QingMeiError::Network(_) => Self {
                code: "NETWORK_ERROR".into(),
                message: user_msg,
                ..Self::default()
            },
            QingMeiError::Sign(_) => Self {
                code: "SIGN_ERROR".into(),
                message: user_msg,
                ..Self::default()
            },
            QingMeiError::Storage(_) => Self {
                code: "STORAGE_ERROR".into(),
                message: user_msg,
                ..Self::default()
            },
            QingMeiError::Serialization(_) => Self {
                code: "SERIALIZATION_ERROR".into(),
                message: user_msg,
                ..Self::default()
            },
            QingMeiError::InvalidInput(_) => Self {
                code: "INVALID_INPUT".into(),
                message: user_msg,
                ..Self::default()
            },
        }
    }
}

pub type QingMeiResult<T> = Result<T, QingMeiError>;
