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

/// Unified error type across `zhuma-core` HTTP, auth, signing, storage, and sync layers.
#[derive(Debug, Error)]
pub enum ZhumaError {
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

impl From<rusqlite::Error> for ZhumaError {
    fn from(err: rusqlite::Error) -> Self {
        Self::Storage(err.to_string())
    }
}

impl From<std::io::Error> for ZhumaError {
    fn from(err: std::io::Error) -> Self {
        Self::Storage(err.to_string())
    }
}

pub type ZhumaResult<T> = Result<T, ZhumaError>;
