use serde::{Deserialize, Serialize};

/// Supported exam business types in Zhuma.
///
/// - `Fakao` = 104 (国家统一法律职业资格考试)
/// - `Fashuo` = 90 (法律硕士联考)
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Hash, Default)]
#[serde(rename_all = "camelCase")]
pub enum BusinessType {
    #[default]
    Fakao = 104,
    Fashuo = 90,
}

impl BusinessType {
    pub const fn id(self) -> i32 {
        match self {
            Self::Fakao => 104,
            Self::Fashuo => 90,
        }
    }

    pub const fn from_id(id: i32) -> Option<Self> {
        match id {
            104 => Some(Self::Fakao),
            90 => Some(Self::Fashuo),
            _ => None,
        }
    }

    pub const fn display_name(self) -> &'static str {
        match self {
            Self::Fakao => "法考",
            Self::Fashuo => "法硕",
        }
    }
}

/// Generic paginated response shared across core, service, FFI, and UI clients.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct PageResult<T> {
    pub records: Vec<T>,
    pub total: u64,
    pub page_num: u32,
    pub page_size: u32,
    pub has_more: bool,
}

/// Synchronization state of an offline draft or local mutation.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum SyncState {
    Synced,
    #[default]
    Pending,
    Syncing,
    Failed,
}

/// Summary of the offline answer draft sync queue shown in UI status badges.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SyncQueueSummary {
    pub pending_count: u32,
    pub failed_count: u32,
    pub is_syncing: bool,
    pub last_synced_at: Option<i64>,
    pub last_error: Option<String>,
}

/// A single locally persisted offline exercise answer draft or submission.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct OfflineDraftItem {
    pub id: i64,
    pub paper_id: String,
    pub question_id: String,
    pub question_type: Option<String>,
    pub answer_payload: String,
    pub elapsed_ms: i64,
    pub is_final_submit: bool,
    pub updated_at: i64,
    pub sync_state: SyncState,
    pub retry_count: u32,
    pub last_error: Option<String>,
}

/// Non-sensitive summary of the active user session exposed to the UI layer.
///
/// Raw secrets (`mtoken`, `stoken`) stay inside `qingmei-core` / secure storage
/// and are never serialized to the frontend UI.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct AuthSessionInfo {
    pub is_authenticated: bool,
    pub user_id: Option<String>,
    pub nickname: Option<String>,
    pub avatar_url: Option<String>,
    pub masked_phone: Option<String>,
    pub business_type: BusinessType,
    pub device_id: Option<String>,
}

/// Payload returned when requesting a Zhonghe App QR code for login.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QrCodePayload {
    pub qr_key: String,
    pub qr_content: String,
    pub expires_in_secs: u64,
}

/// Status returned when polling the QR login endpoint.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum QrLoginPollStatus {
    #[default]
    Waiting,
    Scanned,
    Confirmed,
    Expired,
    Cancelled,
}

/// Result of a single QR login poll iteration.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct QrLoginPollResult {
    pub status: QrLoginPollStatus,
    pub raw_code: Option<String>,
    pub message: Option<String>,
    pub session: Option<AuthSessionInfo>,
}

/// Result of requesting an SMS verification code or submitting SMS login.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SmsLoginResult {
    pub success: bool,
    pub risk_control_required: bool,
    pub captcha_region: Option<String>,
    pub captcha_scene_id: Option<String>,
    pub captcha_prefix: Option<String>,
    pub captcha_url: Option<String>,
    pub captcha_app_id: Option<String>,
    pub message: Option<String>,
    pub session: Option<AuthSessionInfo>,
}

/// Official 5-theme CBT color schemes (风格一 ~ 风格五).
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum CbtTheme {
    #[default]
    Theme1,
    Theme2,
    Theme3,
    Theme4,
    Theme5,
}

impl CbtTheme {
    pub const ALL: [Self; 5] = [
        Self::Theme1,
        Self::Theme2,
        Self::Theme3,
        Self::Theme4,
        Self::Theme5,
    ];

    pub const fn label(self) -> &'static str {
        match self {
            Self::Theme1 => "风格一（默认蓝）",
            Self::Theme2 => "风格二（护眼绿）",
            Self::Theme3 => "风格三（暖纸黄）",
            Self::Theme4 => "风格四（经典灰）",
            Self::Theme5 => "风格五（深色夜览）",
        }
    }
}

/// Rule controlling when a wrong question is automatically removed from the wrong book.
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum WrongRemovalRule {
    #[default]
    Never = 0,
    CorrectOnce = 1,
    CorrectTwice = 2,
    CorrectThreeTimes = 3,
}

impl WrongRemovalRule {
    pub const fn code(self) -> i32 {
        match self {
            Self::Never => 0,
            Self::CorrectOnce => 1,
            Self::CorrectTwice => 2,
            Self::CorrectThreeTimes => 3,
        }
    }

    pub const fn from_code(code: i32) -> Self {
        match code {
            1 => Self::CorrectOnce,
            2 => Self::CorrectTwice,
            3 => Self::CorrectThreeTimes,
            _ => Self::Never,
        }
    }
}

/// Global application UI brightness mode (independent from the 5 official CBT themes).
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum UiThemeMode {
    #[default]
    System,
    Light,
    Dark,
}

/// Global UI design language (Material 3 vs Apple Cupertino).
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase")]
pub enum UiDesignStyle {
    #[default]
    Material,
    Cupertino,
}

/// Local client preferences persisted in SQLite.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct ClientPreferences {
    pub ui_theme_mode: UiThemeMode,
    pub ui_design_style: UiDesignStyle,
    pub sidebar_collapsed: bool,
    pub cbt_theme: CbtTheme,
    pub font_scale: f32,
    pub default_question_count: u32,
    pub wrong_removal_rule: WrongRemovalRule,
    pub default_business_type: BusinessType,
    pub last_route: Option<String>,
    pub auto_sync_enabled: bool,
}

impl Default for ClientPreferences {
    fn default() -> Self {
        Self {
            ui_theme_mode: UiThemeMode::System,
            ui_design_style: UiDesignStyle::Material,
            sidebar_collapsed: false,
            cbt_theme: CbtTheme::Theme1,
            font_scale: 1.0,
            default_question_count: 15,
            wrong_removal_rule: WrongRemovalRule::Never,
            default_business_type: BusinessType::Fakao,
            last_route: None,
            auto_sync_enabled: true,
        }
    }
}

/// Quick shortcut icon returned inside `getNavbarExpressV2.navbar`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct NavbarShortcutItem {
    pub title: String,
    pub idx: i32,
    pub cover_url: Option<String>,
    pub link_url: String,
    pub open_by: Option<String>,
}

/// Navbar express banner (e.g. Fakao exam countdown or Fashuo motivational motto).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct NavbarExpressInfo {
    pub business_type: BusinessType,
    pub title: String,
    pub motto: Option<String>,
    pub front_color: Option<String>,
    pub exam_date: Option<String>,
    pub countdown_days: Option<i64>,
    pub shortcuts: Vec<NavbarShortcutItem>,
}

/// Structured error returned across the service / FFI / IPC boundary (`Result<T, ApiErrorDto>`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct ApiErrorDto {
    pub code: String,
    pub message: String,
    pub session_expired: bool,
    pub risk_control_required: bool,
    pub captcha_region: Option<String>,
    pub captcha_scene_id: Option<String>,
    pub captcha_prefix: Option<String>,
    pub captcha_url: Option<String>,
}

impl std::fmt::Display for ApiErrorDto {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "[{}] {}", self.code, self.message)
    }
}

/// Local offline cache statistics for the client settings view.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct CacheStats {
    pub statute_version: Option<String>,
    pub statute_article_count: u64,
    pub cached_question_count: u64,
    pub cached_ware_count: u64,
    pub db_size_bytes: u64,
}
