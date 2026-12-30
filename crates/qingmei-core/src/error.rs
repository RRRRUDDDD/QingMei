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

impl From<QingMeiError> for qingmei_shared::ApiErrorDto {
    fn from(err: QingMeiError) -> Self {
        match err {
            QingMeiError::SessionExpired(message) => Self {
                code: "SESSION_EXPIRED".into(),
                message,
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
            QingMeiError::Api { code, message, .. } => Self {
                code: code.unwrap_or_else(|| "API_ERROR".into()),
                message,
                ..Self::default()
            },
            QingMeiError::Network(e) => Self {
                code: "NETWORK_ERROR".into(),
                message: e.to_string(),
                ..Self::default()
            },
            QingMeiError::Sign(message) => Self {
                code: "SIGN_ERROR".into(),
                message,
                ..Self::default()
            },
            QingMeiError::Storage(message) => Self {
                code: "STORAGE_ERROR".into(),
                message,
                ..Self::default()
            },
            QingMeiError::Serialization(e) => Self {
                code: "SERIALIZATION_ERROR".into(),
                message: e.to_string(),
                ..Self::default()
            },
            QingMeiError::InvalidInput(message) => Self {
                code: "INVALID_INPUT".into(),
                message,
                ..Self::default()
            },
        }
    }
}

pub type QingMeiResult<T> = Result<T, QingMeiError>;
