//! Framework-agnostic `QingMeiService` exposing all 125 business methods and a unified JSON-RPC
//! dispatcher (`dispatch_json`) plus periodic background offline draft synchronization.

#![allow(clippy::result_large_err)]

use std::path::PathBuf;
use std::sync::Arc;
use std::time::Duration;

use qingmei_core::api::courses::ware_cache_file_path;
use qingmei_core::{QingMeiError, QingMeiResult};
use qingmei_shared::{
    AfterClassExerciseItem, AiSubjectiveScoreRequest, AiSubjectiveScoreResult, AiVideoSummary,
    ApiErrorDto, AuthSessionInfo, BusinessType, CacheStats, CatalogMode, CatalogNode,
    ClearRecordRequest, ClientPreferences, CourseChapterNode, CourseDurationRankBoard,
    CourseFilterTab, CourseLessonNode, CourseNoteItem, CoursePackageDetail, CourseProductType,
    CourseSummary, DailyQuestionDetail, DailyQuestionPage, DailyQuestionSubmitRequest,
    DataReportChapterDetail, DataReportChapterItem, DataReportOverview,
    DataReportPeriod, DiagnosticAnswerInput, DiagnosticQuestion, ExercisePaper,
    ExperienceCategoryTab, ExperiencePostDetail, ExperiencePostSummary, ExportQuestionsRequest,
    ExportQuestionsResult, HotTagItem, LawArticle, LawSearchHit, LawSearchQuery, LawTreeNode,
    LawVersionInfo,
    LessonHeartbeatRequest, LessonPlayInfo, LessonWareItem, LiveEntryInfo, NavbarExpressInfo,
    NewsCategory, NewsDetail, NewsSummary, NoticeGroupSummary, NoticeItem, OfflineDraftItem,
    OpenCourseFilterOptions, OpenCourseQuery, PageResult, PastExamYearGroup,
    PersonalBankGroupMode, PersonalBankGroupNode, PersonalBankSection, PersonalBankStats,
    PracticeHistoryItem, PracticeHistoryTab, PracticeReport, PracticeSettings, QaAnswerRequest,
    QaAskRequest, QaItem, QaModifyRequest, QaReviewConfig, QaReviewSubmitRequest, QaSubjectFilter,
    QaTab, QaThankCloseRequest, QaThreadDetail, QaUnansweredCheck, QaUnreadStatus, QrCodePayload,
    QrLoginPollResult, QuestionBankLobby, QuestionItem, QuestionNote, QuestionSearchItem,
    QuestionSearchRequest, QuizBookGroupMode, QuizBookPageResult, QuizBookSection,
    QuizFilterParams, QuizItem, QuizSkuOption, QuizSubjectOption, QuizTaskStartResult,
    QuizTaskStatusOption, QuizTypeOption, RankPeriod,
    ReciteCardItem, ReciteGraspStats, ReciteSubjectGroup, SaveAnswerRequest, SaveCourseNoteRequest,
    SaveQuestionNoteRequest, ScheduleDayCard, ScheduleViewMode, SelectedCaseCatalogItem,
    SelectedCaseMode, SmartVolumeCatalogItem, SmartVolumeFilterOptions, SmartVolumeRequest,
    SmsLoginResult, StudyPlanSummary, SubmitPracticeRequest, SujiCatalogItem, SujiCompletionStats,
    SujiOverview, SujiQuestionSet, SujiSubmitRequest, SyncQueueSummary, TaskCalendarDay,
    TeacherVideoSignInfo, TeacherVideoSignRequest, TodayTaskItem, UpdateReciteCardStatusRequest,
    WatchHistoryItem, WrongRemovalRule,
};
use serde::de::DeserializeOwned;
use serde::Deserialize;
use serde_json::{json, Value};

use crate::state::AppState;

const SYNC_INITIAL_DELAY_SECS: u64 = 5;
const SYNC_POLL_INTERVAL_SECS: u64 = 30;

/// Canonical list of all 125 RPC / IPC methods exposed by [`QingMeiService`].
pub const SUPPORTED_METHODS: [&str; 125] = [
    // 1. Auth & Session (9)
    "auth_status",
    "auth_fetch_qr",
    "auth_poll_qr",
    "auth_send_sms",
    "auth_login_sms",
    "auth_logout",
    "session_get_business_types",
    "session_switch_business_type",
    "session_navbar_express",
    // 2. Question Bank (13)
    "qb_lobby",
    "qb_catalog_tree",
    "qb_past_exams",
    "qb_selected_cases",
    "qb_smart_volume_filters",
    "qb_smart_volumes",
    "qb_generate_smart_volume",
    "qb_generate_smart_volume_paper",
    "qb_search_questions",
    "qb_clear_records",
    "qb_report_overview",
    "qb_report_chapters",
    "qb_report_chapter_detail",
    // 3. Exercise & Offline Sync (9)
    "exercise_get_paper",
    "exercise_get_question_list",
    "exercise_save_answer",
    "exercise_submit_paper",
    "exercise_get_report",
    "exercise_ai_score",
    "sync_get_summary",
    "sync_list_pending",
    "sync_flush_now",
    // 4. Personal Bank & Export (11)
    "pb_stats",
    "pb_list_by_knowledge",
    "pb_detail_by_knowledge",
    "pb_wrong_redo_paper",
    "pb_delete_wrong_question",
    "pb_set_wrong_removal_rule",
    "pb_toggle_favorite",
    "pb_save_note",
    "pb_practice_history",
    "pb_teacher_video_sign",
    "pb_export_notes_or_wrong",
    // 5. Electronic Laws, Recite Cards & Suji (15)
    "law_check_version",
    "law_sync_statutes",
    "law_get_tree",
    "law_get_articles",
    "law_search_offline",
    "law_recite_stats",
    "law_recite_subjects",
    "law_recite_cards",
    "law_mark_recite_card",
    "suji_overview",
    "suji_children",
    "suji_question_list",
    "suji_submit_answer",
    "suji_restart_catalog",
    "suji_mine_catalog",
    // 6. Courses & Playback (22)
    "course_my_types",
    "course_my_list",
    "course_open_filters",
    "course_open_list",
    "course_package_detail",
    "course_main_videos",
    "course_sub_videos",
    "course_lesson_play_info",
    "course_report_heartbeat",
    "course_live_entry",
    "course_lesson_wares",
    "course_cache_ware_pdf",
    "course_ai_summary",
    "course_after_class_exercises",
    "course_get_note",
    "course_save_note",
    "course_delete_note",
    "course_list_notes",
    "course_play_rank",
    "course_daily_questions",
    "course_daily_question_detail",
    "course_daily_question_submit",
    // 7. Study Center (26)
    "study_today_tasks",
    "study_task_calendar",
    "study_schedule_week",
    "study_schedule_month",
    "study_schedule_cards",
    "study_watch_history",
    "study_get_diagnostics",
    "study_diagnostic_questions",
    "study_submit_diagnostics",
    "study_qa_list",
    "study_qa_collect_list",
    "study_qa_unread",
    "study_qa_subjects",
    "study_qa_ask",
    "study_qa_answer",
    "study_qa_detail",
    "study_qa_replenish_ask",
    "study_qa_unanswered_check",
    "study_qa_modify",
    "study_qa_toggle_collect",
    "study_qa_review_config",
    "study_qa_submit_review",
    "study_qa_thank_close",
    "study_notice_groups",
    "study_notices_list",
    "study_notices_mark_all_read",
    // 8. Learning Effect Quiz, Experience Posts & News (16)
    "quiz_types",
    "quiz_list",
    "quiz_sku_list",
    "quiz_subjects",
    "quiz_task_statuses",
    "quiz_task_start",
    "quiz_book_records",
    "exp_category_tabs",
    "exp_list",
    "exp_detail",
    "exp_like",
    "news_categories",
    "news_list",
    "news_detail",
    "news_hot",
    "news_hot_tags",
    // 9. Local Preferences & Offline Cache (4)
    "prefs_get",
    "prefs_save",
    "cache_get_stats",
    "cache_clear",
];

/// High-level framework-agnostic business service for QingMei.
pub struct QingMeiService {
    state: Arc<AppState>,
}

impl QingMeiService {
    /// Initializes persistent storage, HTTP client, SQLite database, and offline sync engine.
    pub fn initialize(app_data_dir: PathBuf) -> QingMeiResult<Self> {
        let state = AppState::initialize(app_data_dir)?;
        Ok(Self {
            state: Arc::new(state),
        })
    }

    pub fn from_state(state: Arc<AppState>) -> Self {
        Self { state }
    }

    pub fn state(&self) -> &Arc<AppState> {
        &self.state
    }

    /// Pops the oldest queued sync-status event, if any.
    pub fn take_sync_event(&self) -> Option<SyncQueueSummary> {
        self.state.take_sync_event()
    }

    /// Spawns the periodic background offline draft sync loop onto the current Tokio runtime.
    pub fn spawn_background_sync(self: &Arc<Self>) -> tokio::task::JoinHandle<()> {
        let service = Arc::clone(self);
        tokio::spawn(async move {
            tokio::time::sleep(Duration::from_secs(SYNC_INITIAL_DELAY_SECS)).await;

            let mut last_emitted: Option<SyncQueueSummary> = None;
            let mut interval = tokio::time::interval(Duration::from_secs(SYNC_POLL_INTERVAL_SECS));
            interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);

            loop {
                interval.tick().await;

                let state_for_read = Arc::clone(&service.state);
                let read_res = tokio::task::spawn_blocking(move || {
                    let auto_sync_enabled = state_for_read
                        .db
                        .get_preferences()
                        .map(|p| p.auto_sync_enabled)
                        .unwrap_or(true);
                    let summary = state_for_read.sync_engine.summary();
                    (auto_sync_enabled, summary)
                })
                .await;

                let (auto_sync_enabled, current_summary) = match read_res {
                    Ok((auto_sync_enabled, Ok(summary))) => (auto_sync_enabled, summary),
                    Ok((_, Err(err))) => {
                        tracing::warn!(error = %err, "failed to read offline sync summary");
                        continue;
                    }
                    Err(err) => {
                        tracing::warn!(error = %err, "background sync summary task join error");
                        continue;
                    }
                };

                let updated_summary = if auto_sync_enabled
                    && (current_summary.pending_count > 0 || current_summary.failed_count > 0)
                {
                    match service.state.sync_engine.flush_pending().await {
                        Ok(summary) => summary,
                        Err(err) => {
                            tracing::debug!(error = %err, "background sync flush deferred");
                            let state_for_fallback = Arc::clone(&service.state);
                            tokio::task::spawn_blocking(move || {
                                state_for_fallback.sync_engine.summary()
                            })
                            .await
                            .ok()
                            .and_then(Result::ok)
                            .unwrap_or(current_summary)
                        }
                    }
                } else {
                    current_summary
                };

                if last_emitted.is_none()
                    && updated_summary.pending_count == 0
                    && updated_summary.failed_count == 0
                    && !updated_summary.is_syncing
                {
                    // Do not push a noisy initial `{0, 0}` event when idle on startup.
                    last_emitted = Some(updated_summary);
                    continue;
                }

                if last_emitted.as_ref() != Some(&updated_summary) {
                    service.state.push_sync_event(updated_summary.clone());
                    last_emitted = Some(updated_summary);
                }
            }
        })
    }

    // =========================================================================
    // 1. Auth & Session (9)
    // =========================================================================

    pub async fn auth_status(&self) -> Result<AuthSessionInfo, ApiErrorDto> {
        let state = Arc::clone(&self.state);
        let (maybe_creds, default_biz) = tokio::task::spawn_blocking(move || {
            let creds = state.client.session_store().load()?;
            let default_biz = state
                .db
                .get_preferences()
                .map(|p| p.default_business_type)
                .unwrap_or_default();
            QingMeiResult::Ok((creds, default_biz))
        })
        .await
        .map_err(|e| ApiErrorDto {
            code: "INTERNAL_ERROR".into(),
            message: format!("failed to load local session: {e}"),
            ..ApiErrorDto::default()
        })?
        .map_err(ApiErrorDto::from)?;

        let Some(creds) = maybe_creds.filter(|c| !c.mtoken.is_empty()) else {
            return Ok(AuthSessionInfo {
                is_authenticated: false,
                business_type: default_biz,
                device_id: Some(self.state.client.device_id()),
                ..AuthSessionInfo::default()
            });
        };

        match self.state.client.check_session().await {
            Ok(info) => Ok(info),
            Err(QingMeiError::SessionExpired(_)) => Ok(AuthSessionInfo {
                is_authenticated: false,
                business_type: creds.business_type,
                device_id: Some(self.state.client.device_id()),
                ..AuthSessionInfo::default()
            }),
            Err(err) => {
                tracing::warn!(
                    error = %err,
                    "auth_status live session check failed; preserving cached local session"
                );
                Ok(creds.to_public_info())
            }
        }
    }

    pub fn auth_fetch_qr(&self) -> QrCodePayload {
        self.state.client.fetch_qr()
    }

    pub async fn auth_poll_qr(&self, qr_key: &str) -> Result<QrLoginPollResult, ApiErrorDto> {
        self.state
            .client
            .poll_qr_login(qr_key)
            .await
            .map_err(Into::into)
    }

    pub async fn auth_send_sms(
        &self,
        mobile: &str,
        captcha_verify_param: Option<&str>,
    ) -> Result<SmsLoginResult, ApiErrorDto> {
        self.state
            .client
            .send_sms(mobile, captcha_verify_param)
            .await
            .map_err(Into::into)
    }

    pub async fn auth_login_sms(
        &self,
        mobile: &str,
        sms_code: &str,
    ) -> Result<SmsLoginResult, ApiErrorDto> {
        self.state
            .client
            .login_sms(mobile, sms_code)
            .await
            .map_err(Into::into)
    }

    pub async fn auth_logout(&self) -> Result<(), ApiErrorDto> {
        self.state.client.logout().await.map_err(Into::into)
    }

    pub async fn session_get_business_types(&self) -> Result<Vec<BusinessType>, ApiErrorDto> {
        let active = match self.state.client.session().current_business_type().await {
            Ok(biz) => biz,
            Err(_) => self
                .state
                .client
                .session_store()
                .load()
                .ok()
                .flatten()
                .map(|c| c.business_type)
                .or_else(|| {
                    self.state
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

    pub async fn session_switch_business_type(
        &self,
        business_type: BusinessType,
    ) -> Result<(), ApiErrorDto> {
        self.state.client.set_cached_business_type(business_type);
        let state = Arc::clone(&self.state);
        let has_session = tokio::task::spawn_blocking(move || {
            if let Ok(mut prefs) = state.db.get_preferences() {
                prefs.default_business_type = business_type;
                let _ = state.db.save_preferences(&prefs);
            }
            state
                .client
                .session_store()
                .load()
                .ok()
                .flatten()
                .is_some_and(|c| !c.mtoken.is_empty())
        })
        .await
        .unwrap_or(false);

        if has_session {
            self.state
                .client
                .session()
                .switch_business_type(business_type)
                .await
                .map_err(ApiErrorDto::from)?;
        }

        Ok(())
    }

    pub async fn session_navbar_express(
        &self,
        business_type: BusinessType,
    ) -> Result<NavbarExpressInfo, ApiErrorDto> {
        self.state
            .client
            .session()
            .navbar_express(business_type)
            .await
            .map_err(Into::into)
    }

    // =========================================================================
    // 2. Question Bank (13)
    // =========================================================================

    pub async fn qb_lobby(
        &self,
        business_type: BusinessType,
    ) -> Result<QuestionBankLobby, ApiErrorDto> {
        self.state
            .client
            .question_bank()
            .lobby(business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn qb_catalog_tree(
        &self,
        business_type: BusinessType,
        subject_id: &str,
        parent_id: Option<&str>,
        mode: CatalogMode,
    ) -> Result<Vec<CatalogNode>, ApiErrorDto> {
        self.qb_catalog_tree_full(business_type, subject_id, parent_id, mode, false)
            .await
    }

    pub async fn qb_catalog_tree_full(
        &self,
        business_type: BusinessType,
        subject_id: &str,
        parent_id: Option<&str>,
        mode: CatalogMode,
        is_subjective: bool,
    ) -> Result<Vec<CatalogNode>, ApiErrorDto> {
        self.state
            .client
            .question_bank()
            .catalog_tree_full(business_type, subject_id, parent_id, mode, is_subjective)
            .await
            .map_err(Into::into)
    }

    pub async fn qb_past_exams(
        &self,
        business_type: BusinessType,
        is_subjective: bool,
    ) -> Result<Vec<PastExamYearGroup>, ApiErrorDto> {
        self.state
            .client
            .question_bank()
            .past_exams(business_type, is_subjective)
            .await
            .map_err(Into::into)
    }

    pub async fn qb_selected_cases(
        &self,
        mode: SelectedCaseMode,
        parent_id: Option<&str>,
    ) -> Result<Vec<SelectedCaseCatalogItem>, ApiErrorDto> {
        self.state
            .client
            .question_bank()
            .selected_cases(mode, parent_id)
            .await
            .map_err(Into::into)
    }

    pub async fn qb_smart_volume_filters(
        &self,
        business_type: BusinessType,
    ) -> Result<SmartVolumeFilterOptions, ApiErrorDto> {
        self.state
            .client
            .question_bank()
            .smart_volume_filters(business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn qb_smart_volumes(
        &self,
        business_type: BusinessType,
    ) -> Result<Vec<SmartVolumeCatalogItem>, ApiErrorDto> {
        self.state
            .client
            .question_bank()
            .smart_volumes(business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn qb_report_overview(
        &self,
        business_type: BusinessType,
        period: DataReportPeriod,
    ) -> Result<DataReportOverview, ApiErrorDto> {
        self.state
            .client
            .question_bank()
            .data_report_overview(business_type, period)
            .await
            .map_err(Into::into)
    }

    pub async fn qb_report_chapters(
        &self,
        business_type: BusinessType,
        question_type_id: &str,
        parent_id: &str,
    ) -> Result<Vec<DataReportChapterItem>, ApiErrorDto> {
        self.state
            .client
            .question_bank()
            .data_report_chapters(business_type, question_type_id, parent_id)
            .await
            .map_err(Into::into)
    }

    pub async fn qb_report_chapter_detail(
        &self,
        business_type: BusinessType,
        catalog_id: &str,
        question_type_id: Option<&str>,
        period: DataReportPeriod,
    ) -> Result<DataReportChapterDetail, ApiErrorDto> {
        self.state
            .client
            .question_bank()
            .data_report_chapter_detail(business_type, catalog_id, question_type_id, period)
            .await
            .map_err(Into::into)
    }

    pub async fn qb_generate_smart_volume(
        &self,
        request: &SmartVolumeRequest,
    ) -> Result<SmartVolumeCatalogItem, ApiErrorDto> {
        let paper = self
            .state
            .client
            .question_bank()
            .generate_smart_volume_paper(request)
            .await
            .map_err(ApiErrorDto::from)?;

        let id = paper
            .record_id
            .clone()
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| paper.paper_id.clone());
        let cache_key = format!("{}:{}:smart", request.business_type.id(), id);
        if let Ok(json) = serde_json::to_string(&paper) {
            let _ = self
                .state
                .db
                .put_cached_json("question", &cache_key, &json);
        }

        Ok(SmartVolumeCatalogItem {
            id,
            title: paper.title,
            total_count: paper.total_count.max(paper.questions.len() as u32),
            done_count: 0,
            accuracy: None,
            created_at: None,
            subject_code: None,
            children: Vec::new(),
        })
    }

    pub async fn qb_generate_smart_volume_paper(
        &self,
        request: &SmartVolumeRequest,
    ) -> Result<ExercisePaper, ApiErrorDto> {
        let paper = self
            .state
            .client
            .question_bank()
            .generate_smart_volume_paper(request)
            .await
            .map_err(ApiErrorDto::from)?;
        let id = paper
            .record_id
            .as_deref()
            .filter(|s| !s.is_empty())
            .unwrap_or(&paper.paper_id);
        let cache_key = format!("{}:{}:smart", request.business_type.id(), id);
        if let Ok(json) = serde_json::to_string(&paper) {
            let _ = self
                .state
                .db
                .put_cached_json("question", &cache_key, &json);
        }
        Ok(paper)
    }

    pub async fn qb_search_questions(
        &self,
        request: &QuestionSearchRequest,
    ) -> Result<PageResult<QuestionSearchItem>, ApiErrorDto> {
        self.state
            .client
            .question_bank()
            .search_questions(request)
            .await
            .map_err(Into::into)
    }

    pub async fn qb_clear_records(&self, request: &ClearRecordRequest) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .question_bank()
            .clear_records(request)
            .await
            .map_err(Into::into)
    }

    // =========================================================================
    // 3. Exercise & Offline Sync (9)
    // =========================================================================

    pub async fn exercise_get_paper(
        &self,
        business_type: BusinessType,
        paper_or_catalog_id: &str,
        settings: &PracticeSettings,
    ) -> Result<ExercisePaper, ApiErrorDto> {
        self.exercise_get_paper_with_options(business_type, paper_or_catalog_id, settings, false)
            .await
    }

    pub async fn exercise_get_paper_with_options(
        &self,
        business_type: BusinessType,
        paper_or_catalog_id: &str,
        settings: &PracticeSettings,
        prefer_cache: bool,
    ) -> Result<ExercisePaper, ApiErrorDto> {
        let is_smart = settings.code == Some(9) || settings.code == Some(10);
        let smart_key = format!("{}:{}:smart", business_type.id(), paper_or_catalog_id);
        let cache_key = format!(
            "{}:{}:{}:{}:{}",
            business_type.id(),
            paper_or_catalog_id,
            settings.kind_id.unwrap_or(1),
            settings.code.unwrap_or(0),
            i32::from(settings.single_question_mode)
        );

        // Only serve locally cached papers before calling the server when explicitly requested.
        if prefer_cache {
            if is_smart {
                if let Ok(Some(cached)) = self.state.db.get_cached_json("question", &smart_key) {
                    if let Ok(paper) = serde_json::from_str::<ExercisePaper>(&cached) {
                        if !paper.questions.is_empty() {
                            return Ok(paper);
                        }
                    }
                }
            }
            if let Ok(Some(cached)) = self.state.db.get_cached_json("question", &cache_key) {
                if let Ok(paper) = serde_json::from_str::<ExercisePaper>(&cached) {
                    if !paper.questions.is_empty() {
                        return Ok(paper);
                    }
                }
            }
        }

        match self
            .state
            .client
            .exercise()
            .load_paper(business_type, paper_or_catalog_id, settings)
            .await
        {
            Ok(paper) => {
                if let Ok(json) = serde_json::to_string(&paper) {
                    let _ = self
                        .state
                        .db
                        .put_cached_json("question", &cache_key, &json);
                    if is_smart {
                        let _ = self
                            .state
                            .db
                            .put_cached_json("question", &smart_key, &json);
                    }
                }
                Ok(paper)
            }
            Err(QingMeiError::Network(net_err)) => {
                if let Ok(Some(cached)) = self.state.db.get_cached_json("question", &cache_key) {
                    if let Ok(paper) = serde_json::from_str::<ExercisePaper>(&cached) {
                        return Ok(paper);
                    }
                }
                if is_smart {
                    if let Ok(Some(cached)) = self.state.db.get_cached_json("question", &smart_key) {
                        if let Ok(paper) = serde_json::from_str::<ExercisePaper>(&cached) {
                            if !paper.questions.is_empty() {
                                return Ok(paper);
                            }
                        }
                    }
                }
                Err(QingMeiError::Network(net_err).into())
            }
            Err(err) => Err(err.into()),
        }
    }

    pub async fn exercise_get_question_list(
        &self,
        answer_id: &str,
        question_ids: &[String],
    ) -> Result<Vec<QuestionItem>, ApiErrorDto> {
        self.state
            .client
            .exercise()
            .get_question_list(answer_id, question_ids)
            .await
            .map_err(Into::into)
    }

    pub async fn exercise_save_answer(
        &self,
        request: &SaveAnswerRequest,
    ) -> Result<SyncQueueSummary, ApiErrorDto> {
        let summary = self
            .state
            .sync_engine
            .save_answer_with_fallback(request)
            .await
            .map_err(ApiErrorDto::from)?;
        self.state.push_sync_event(summary.clone());
        Ok(summary)
    }

    pub async fn exercise_submit_paper(
        &self,
        request: &SubmitPracticeRequest,
    ) -> Result<PracticeReport, ApiErrorDto> {
        let maybe_report = self
            .state
            .sync_engine
            .submit_paper_with_fallback(request)
            .await
            .map_err(ApiErrorDto::from)?;

        if let Ok(summary) = self.state.sync_engine.summary() {
            self.state.push_sync_event(summary);
        }

        match maybe_report {
            Some(report) => {
                self.invalidate_smart_volume_cache(&request.paper_id, request.record_id.as_deref());
                Ok(report)
            }
            None => Err(ApiErrorDto {
                code: "OFFLINE_QUEUED".into(),
                message: "当前离线，已暂存本地，联网后自动交卷".into(),
                ..ApiErrorDto::default()
            }),
        }
    }

    fn invalidate_smart_volume_cache(&self, paper_id: &str, record_id: Option<&str>) {
        for biz in [BusinessType::Fakao, BusinessType::Fashuo] {
            if !paper_id.is_empty() {
                let key = format!("{}:{}:smart", biz.id(), paper_id);
                let _ = self.state.db.delete_cached_json("question", &key);
            }
            if let Some(rid) = record_id.filter(|s| !s.is_empty()) {
                let key = format!("{}:{}:smart", biz.id(), rid);
                let _ = self.state.db.delete_cached_json("question", &key);
            }
        }
    }

    pub async fn exercise_get_report(&self, record_id: &str) -> Result<PracticeReport, ApiErrorDto> {
        self.state
            .client
            .exercise()
            .practice_report(record_id)
            .await
            .map_err(Into::into)
    }

    pub async fn exercise_ai_score(
        &self,
        request: &AiSubjectiveScoreRequest,
    ) -> Result<AiSubjectiveScoreResult, ApiErrorDto> {
        self.state
            .client
            .exercise()
            .ai_score_subjective(request)
            .await
            .map_err(Into::into)
    }

    pub fn sync_get_summary(&self) -> Result<SyncQueueSummary, ApiErrorDto> {
        self.state.sync_engine.summary().map_err(Into::into)
    }

    pub fn sync_list_pending(&self) -> Result<Vec<OfflineDraftItem>, ApiErrorDto> {
        self.state.sync_engine.list_pending().map_err(Into::into)
    }

    pub async fn sync_flush_now(&self) -> Result<SyncQueueSummary, ApiErrorDto> {
        let summary = self
            .state
            .sync_engine
            .flush_pending_now()
            .await
            .map_err(ApiErrorDto::from)?;
        self.state.push_sync_event(summary.clone());
        Ok(summary)
    }

    // =========================================================================
    // 4. Personal Bank & Export (11)
    // =========================================================================

    pub async fn pb_stats(
        &self,
        business_type: BusinessType,
    ) -> Result<PersonalBankStats, ApiErrorDto> {
        self.pb_stats_with_subjective(business_type, false).await
    }

    pub async fn pb_stats_with_subjective(
        &self,
        business_type: BusinessType,
        is_subjective: bool,
    ) -> Result<PersonalBankStats, ApiErrorDto> {
        self.state
            .client
            .personal_bank()
            .stats_with_subjective(business_type, is_subjective)
            .await
            .map_err(Into::into)
    }

    pub async fn pb_list_by_knowledge(
        &self,
        business_type: BusinessType,
        section: PersonalBankSection,
        mode: PersonalBankGroupMode,
    ) -> Result<Vec<PersonalBankGroupNode>, ApiErrorDto> {
        self.pb_list_by_knowledge_full(business_type, section, mode, false)
            .await
    }

    pub async fn pb_list_by_knowledge_full(
        &self,
        business_type: BusinessType,
        section: PersonalBankSection,
        mode: PersonalBankGroupMode,
        is_subjective: bool,
    ) -> Result<Vec<PersonalBankGroupNode>, ApiErrorDto> {
        self.state
            .client
            .personal_bank()
            .section_groups_with_options(business_type, section, mode, is_subjective)
            .await
            .map_err(Into::into)
    }

    pub async fn pb_detail_by_knowledge(
        &self,
        business_type: BusinessType,
        section: PersonalBankSection,
        group_id: &str,
        page_num: u32,
        page_size: u32,
    ) -> Result<PageResult<QuestionItem>, ApiErrorDto> {
        self.pb_detail_by_knowledge_full(
            business_type,
            section,
            PersonalBankGroupMode::ByKnowledgePoint,
            group_id,
            None,
            false,
            page_num,
            page_size,
        )
        .await
    }

    #[allow(clippy::too_many_arguments)]
    pub async fn pb_detail_by_knowledge_full(
        &self,
        business_type: BusinessType,
        section: PersonalBankSection,
        mode: PersonalBankGroupMode,
        group_id: &str,
        question_type_id: Option<&str>,
        is_subjective: bool,
        page_num: u32,
        page_size: u32,
    ) -> Result<PageResult<QuestionItem>, ApiErrorDto> {
        self.state
            .client
            .personal_bank()
            .section_group_questions_full(
                business_type,
                section,
                mode,
                group_id,
                question_type_id,
                is_subjective,
                page_num,
                page_size,
            )
            .await
            .map_err(Into::into)
    }

    pub async fn pb_wrong_redo_paper(
        &self,
        business_type: BusinessType,
        mode: PersonalBankGroupMode,
        group_id: &str,
        question_type_id: Option<&str>,
        is_subjective: bool,
    ) -> Result<ExercisePaper, ApiErrorDto> {
        self.state
            .client
            .personal_bank()
            .load_wrong_redo_paper(
                business_type,
                mode,
                group_id,
                question_type_id,
                is_subjective,
            )
            .await
            .map_err(Into::into)
    }

    pub async fn pb_delete_wrong_question(
        &self,
        question_id: &str,
        business_type: Option<BusinessType>,
        question_type_id: Option<&str>,
        is_subjective: bool,
    ) -> Result<(), ApiErrorDto> {
        let biz = business_type.unwrap_or_else(|| self.state.client.current_business_type());
        self.state
            .client
            .personal_bank()
            .delete_wrong_question_full(question_id, biz, question_type_id, is_subjective)
            .await
            .map_err(Into::into)
    }

    pub async fn pb_set_wrong_removal_rule(
        &self,
        business_type: BusinessType,
        rule: WrongRemovalRule,
    ) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .personal_bank()
            .set_wrong_removal_rule(business_type, rule)
            .await
            .map_err(Into::into)
    }

    pub async fn pb_toggle_favorite(
        &self,
        question_id: &str,
        favorited: bool,
    ) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .personal_bank()
            .set_favorite(question_id, favorited)
            .await
            .map_err(Into::into)
    }

    pub async fn pb_save_note(
        &self,
        request: &SaveQuestionNoteRequest,
    ) -> Result<QuestionNote, ApiErrorDto> {
        self.state
            .client
            .personal_bank()
            .save_note(request)
            .await
            .map_err(Into::into)
    }

    pub async fn pb_practice_history(
        &self,
        business_type: BusinessType,
        tab: PracticeHistoryTab,
        page_num: u32,
        page_size: u32,
    ) -> Result<PageResult<PracticeHistoryItem>, ApiErrorDto> {
        self.state
            .client
            .personal_bank()
            .practice_history(business_type, tab, page_num, page_size)
            .await
            .map_err(Into::into)
    }

    pub async fn pb_teacher_video_sign(
        &self,
        request: &TeacherVideoSignRequest,
    ) -> Result<TeacherVideoSignInfo, ApiErrorDto> {
        self.state
            .client
            .personal_bank()
            .sign_teacher_video(request)
            .await
            .map_err(Into::into)
    }

    pub async fn pb_export_notes_or_wrong(
        &self,
        request: &ExportQuestionsRequest,
    ) -> Result<ExportQuestionsResult, ApiErrorDto> {
        self.state
            .client
            .personal_bank()
            .export_questions(request)
            .await
            .map_err(Into::into)
    }

    // =========================================================================
    // 5. Electronic Laws, Recite Cards & Suji (15)
    // =========================================================================

    pub async fn law_check_version(&self) -> Result<LawVersionInfo, ApiErrorDto> {
        let db = self.state.db.clone();
        let (local_ver, local_laws, local_articles) = tokio::task::spawn_blocking(move || {
            db.statute_summary().unwrap_or((None, 0, 0))
        })
        .await
        .unwrap_or((None, 0, 0));

        match self.state.client.laws_recite().law_version().await {
            Ok(mut remote) => {
                if remote.total_laws == 0 {
                    remote.total_laws = local_laws;
                }
                if remote.total_articles == 0 {
                    remote.total_articles = local_articles;
                }
                if remote.version.is_empty() {
                    if let Some(v) = local_ver {
                        remote.version = v;
                    }
                }
                Ok(remote)
            }
            Err(err) => {
                if local_articles > 0 {
                    Ok(LawVersionInfo {
                        version: local_ver.unwrap_or_default(),
                        updated_at: None,
                        total_laws: local_laws,
                        total_articles: local_articles,
                    })
                } else {
                    Err(err.into())
                }
            }
        }
    }

    pub async fn law_sync_statutes(&self) -> Result<LawVersionInfo, ApiErrorDto> {
        let version_info = self
            .state
            .client
            .laws_recite()
            .law_version()
            .await
            .map_err(ApiErrorDto::from)?;

        let (tree, articles) = self
            .state
            .client
            .laws_recite()
            .fetch_laws_bundle()
            .await
            .map_err(ApiErrorDto::from)?;

        let db = self.state.db.clone();
        let version = version_info.version.clone();
        let tree_len = tree.len() as u32;
        let (inserted, distinct_laws) = tokio::task::spawn_blocking(move || {
            let inserted = db.replace_statutes(&version, &articles)?;
            let _ = db.cache_law_tree(&tree);
            let (_, distinct_laws, _) = db
                .statute_summary()
                .unwrap_or((None, tree_len, inserted as u32));
            QingMeiResult::Ok((inserted, distinct_laws))
        })
        .await
        .map_err(|e| ApiErrorDto {
            code: "INTERNAL_ERROR".into(),
            message: format!("statute sync persistence failed: {e}"),
            ..ApiErrorDto::default()
        })?
        .map_err(ApiErrorDto::from)?;

        Ok(LawVersionInfo {
            version: version_info.version,
            updated_at: version_info
                .updated_at
                .or_else(|| Some(chrono::Utc::now().to_rfc3339())),
            total_laws: distinct_laws.max(tree_len),
            total_articles: inserted as u32,
        })
    }

    pub async fn law_get_tree(&self) -> Result<Vec<LawTreeNode>, ApiErrorDto> {
        let db = self.state.db.clone();
        let cached = tokio::task::spawn_blocking(move || db.get_cached_law_tree())
            .await
            .ok()
            .and_then(Result::ok)
            .flatten();
        if let Some(tree) = cached {
            if !tree.is_empty() {
                return Ok(tree);
            }
        }
        match self.state.client.laws_recite().fetch_law_tree().await {
            Ok(tree) if !tree.is_empty() => {
                let db_cache = self.state.db.clone();
                let tree_clone = tree.clone();
                let _ = tokio::task::spawn_blocking(move || db_cache.cache_law_tree(&tree_clone))
                    .await;
                Ok(tree)
            }
            Ok(_) => {
                let db_fb = self.state.db.clone();
                tokio::task::spawn_blocking(move || db_fb.build_fallback_law_tree())
                    .await
                    .map_err(|e| ApiErrorDto {
                        code: "INTERNAL_ERROR".into(),
                        message: format!("law tree fallback failed: {e}"),
                        ..ApiErrorDto::default()
                    })?
                    .map_err(Into::into)
            }
            Err(err) => {
                let db_fb = self.state.db.clone();
                let fallback = tokio::task::spawn_blocking(move || {
                    db_fb.build_fallback_law_tree().unwrap_or_default()
                })
                .await
                .unwrap_or_default();
                if !fallback.is_empty() {
                    Ok(fallback)
                } else {
                    Err(err.into())
                }
            }
        }
    }

    pub async fn law_get_articles(
        &self,
        law_id: &str,
        chapter_title: Option<&str>,
        is_leaf: bool,
        law_title: Option<&str>,
        offset: u32,
        limit: u32,
    ) -> Result<Vec<LawArticle>, ApiErrorDto> {
        let effective_limit = if limit == 0 { 100 } else { limit };
        let db = self.state.db.clone();
        let law_id_owned = law_id.to_owned();
        let chapter_owned = chapter_title.map(str::to_owned);
        let local = tokio::task::spawn_blocking(move || {
            db.list_statutes_by_law(
                &law_id_owned,
                chapter_owned.as_deref(),
                offset,
                effective_limit,
            )
        })
        .await
        .map_err(|e| ApiErrorDto {
            code: "INTERNAL_ERROR".into(),
            message: format!("failed to query local statutes: {e}"),
            ..ApiErrorDto::default()
        })?
        .map_err(ApiErrorDto::from)?;
        if !local.is_empty() || offset > 0 {
            return Ok(local);
        }
        // Fallback to live CDN `laws/infoV2` when local statutes have not been synced yet.
        let mut live = self
            .state
            .client
            .laws_recite()
            .fetch_law_detail(law_id, is_leaf, law_title.unwrap_or(""))
            .await
            .map_err(ApiErrorDto::from)?;
        if let Some(ch) = chapter_title.map(str::trim).filter(|s| !s.is_empty()) {
            let filtered: Vec<LawArticle> = live
                .iter()
                .filter(|a| {
                    a.chapter_title
                        .as_deref()
                        .is_some_and(|t| t == ch || t.contains(ch))
                })
                .cloned()
                .collect();
            if !filtered.is_empty() {
                live = filtered;
            }
        }
        let max_len = effective_limit as usize;
        if live.len() > max_len {
            live.truncate(max_len);
        }
        Ok(live)
    }

    pub fn law_search_offline(&self, query: &LawSearchQuery) -> Result<Vec<LawSearchHit>, ApiErrorDto> {
        self.state.db.search_statutes(query).map_err(Into::into)
    }

    pub async fn law_search_offline_async(
        &self,
        query: LawSearchQuery,
    ) -> Result<Vec<LawSearchHit>, ApiErrorDto> {
        let db = self.state.db.clone();
        tokio::task::spawn_blocking(move || db.search_statutes(&query))
            .await
            .map_err(|e| ApiErrorDto {
                code: "INTERNAL_ERROR".into(),
                message: format!("offline statute search failed: {e}"),
                ..ApiErrorDto::default()
            })?
            .map_err(Into::into)
    }

    pub async fn law_recite_stats(&self) -> Result<ReciteGraspStats, ApiErrorDto> {
        self.state
            .client
            .laws_recite()
            .recite_stats()
            .await
            .map_err(Into::into)
    }

    pub async fn law_recite_subjects(&self) -> Result<Vec<ReciteSubjectGroup>, ApiErrorDto> {
        self.state
            .client
            .laws_recite()
            .recite_subjects()
            .await
            .map_err(Into::into)
    }

    pub async fn law_recite_cards(
        &self,
        subject_id: Option<&str>,
    ) -> Result<Vec<ReciteCardItem>, ApiErrorDto> {
        self.state
            .client
            .laws_recite()
            .recite_cards(subject_id.unwrap_or(""))
            .await
            .map_err(Into::into)
    }

    pub async fn law_mark_recite_card(
        &self,
        request: &UpdateReciteCardStatusRequest,
    ) -> Result<(), ApiErrorDto> {
        self.law_mark_recite_card_full(request, None, None).await
    }

    pub async fn law_mark_recite_card_full(
        &self,
        request: &UpdateReciteCardStatusRequest,
        answer_id: Option<&str>,
        business_type: Option<BusinessType>,
    ) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .laws_recite()
            .update_recite_card_full(request, answer_id, business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn suji_overview(
        &self,
        business_type: BusinessType,
    ) -> Result<SujiOverview, ApiErrorDto> {
        self.state
            .client
            .laws_recite()
            .suji_overview(business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn suji_children(
        &self,
        business_type: BusinessType,
        parent_catalog_id: &str,
        question_type_id: &str,
    ) -> Result<Vec<SujiCatalogItem>, ApiErrorDto> {
        self.state
            .client
            .laws_recite()
            .suji_children(business_type, parent_catalog_id, question_type_id)
            .await
            .map_err(Into::into)
    }

    pub async fn suji_question_list(
        &self,
        business_type: BusinessType,
        catalog_id: &str,
        question_type_id: Option<&str>,
        mine_type: Option<&str>,
    ) -> Result<SujiQuestionSet, ApiErrorDto> {
        self.state
            .client
            .laws_recite()
            .suji_question_list(business_type, catalog_id, question_type_id, mine_type)
            .await
            .map_err(Into::into)
    }

    pub async fn suji_submit_answer(
        &self,
        request: &SujiSubmitRequest,
    ) -> Result<SujiCompletionStats, ApiErrorDto> {
        self.state
            .client
            .laws_recite()
            .suji_submit_answer(request)
            .await
            .map_err(Into::into)
    }

    pub async fn suji_restart_catalog(
        &self,
        business_type: BusinessType,
        catalog_id: &str,
        question_type_id: &str,
    ) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .laws_recite()
            .suji_restart_catalog(business_type, catalog_id, question_type_id)
            .await
            .map_err(Into::into)
    }

    pub async fn suji_mine_catalog(
        &self,
        business_type: BusinessType,
        mine_type: &str,
        question_type_id: Option<&str>,
        parent_catalog_id: Option<&str>,
    ) -> Result<Vec<SujiCatalogItem>, ApiErrorDto> {
        self.state
            .client
            .laws_recite()
            .suji_mine_catalog(business_type, mine_type, question_type_id, parent_catalog_id)
            .await
            .map_err(Into::into)
    }

    // =========================================================================
    // 6. Courses & Playback (22)
    // =========================================================================

    pub async fn course_my_types(
        &self,
        business_type: BusinessType,
    ) -> Result<Vec<CourseProductType>, ApiErrorDto> {
        self.state
            .client
            .courses()
            .my_course_types(business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn course_my_list(
        &self,
        business_type: BusinessType,
        tab: CourseFilterTab,
        product_type_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> Result<PageResult<CourseSummary>, ApiErrorDto> {
        self.state
            .client
            .courses()
            .my_courses(business_type, tab, product_type_id, page_num, page_size)
            .await
            .map_err(Into::into)
    }

    pub async fn course_open_filters(
        &self,
        business_type: BusinessType,
    ) -> Result<OpenCourseFilterOptions, ApiErrorDto> {
        self.state
            .client
            .courses()
            .open_course_filters(business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn course_open_list(
        &self,
        query: &OpenCourseQuery,
    ) -> Result<PageResult<CourseSummary>, ApiErrorDto> {
        self.state
            .client
            .courses()
            .open_courses(query)
            .await
            .map_err(Into::into)
    }

    pub async fn course_package_detail(
        &self,
        package_id: &str,
        sku_id: Option<&str>,
    ) -> Result<CoursePackageDetail, ApiErrorDto> {
        self.state
            .client
            .courses()
            .package_detail_with_sku(package_id, sku_id)
            .await
            .map_err(Into::into)
    }

    pub async fn course_main_videos(
        &self,
        package_id: &str,
        parent_id: Option<&str>,
        sku_id: Option<&str>,
    ) -> Result<Vec<CourseChapterNode>, ApiErrorDto> {
        self.state
            .client
            .courses()
            .video_tree_with_sku(package_id, parent_id, sku_id)
            .await
            .map_err(Into::into)
    }

    pub async fn course_sub_videos(
        &self,
        package_id: &str,
        lesson_id: &str,
        sku_id: Option<&str>,
    ) -> Result<Vec<CourseLessonNode>, ApiErrorDto> {
        self.state
            .client
            .courses()
            .sub_videos_with_sku(package_id, lesson_id, sku_id)
            .await
            .map_err(Into::into)
    }

    pub async fn course_lesson_play_info(
        &self,
        lesson_id: &str,
        product_id: Option<&str>,
        sku_id: Option<&str>,
        is_sub_video: bool,
    ) -> Result<LessonPlayInfo, ApiErrorDto> {
        self.state
            .client
            .courses()
            .lesson_play_info_full(lesson_id, product_id, sku_id, is_sub_video)
            .await
            .map_err(Into::into)
    }

    pub async fn course_report_heartbeat(
        &self,
        request: &LessonHeartbeatRequest,
    ) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .courses()
            .report_heartbeat(request)
            .await
            .map_err(Into::into)
    }

    pub async fn course_live_entry(
        &self,
        serial: &str,
        product_id: &str,
        sku_id: Option<&str>,
    ) -> Result<LiveEntryInfo, ApiErrorDto> {
        self.state
            .client
            .courses()
            .live_entry_params(serial, product_id, sku_id)
            .await
            .map_err(Into::into)
    }

    pub async fn course_lesson_wares(
        &self,
        lesson_id: &str,
        product_id: Option<&str>,
        sku_id: Option<&str>,
    ) -> Result<Vec<LessonWareItem>, ApiErrorDto> {
        let mut wares = self
            .state
            .client
            .courses()
            .lesson_wares_for_course(lesson_id, product_id, sku_id)
            .await
            .map_err(ApiErrorDto::from)?;

        let wares_dir = self.state.wares_dir();
        for ware in &mut wares {
            if let Ok(Some(db_path)) = self.state.db.get_cached_ware_path(&ware.id) {
                ware.local_cached_path = Some(db_path);
                continue;
            }
            let local_path = ware_cache_file_path(&wares_dir, ware);
            if local_path.exists() {
                ware.local_cached_path = Some(local_path.to_string_lossy().into_owned());
            }
        }

        Ok(wares)
    }

    pub async fn course_cache_ware_pdf(
        &self,
        ware: LessonWareItem,
    ) -> Result<LessonWareItem, ApiErrorDto> {
        self.state
            .client
            .courses()
            .cache_ware_pdf(&self.state.db, &self.state.wares_dir(), &ware)
            .await
            .map_err(Into::into)
    }

    pub async fn course_ai_summary(&self, file_id: &str) -> Result<AiVideoSummary, ApiErrorDto> {
        self.state
            .client
            .courses()
            .ai_video_summary(file_id)
            .await
            .map_err(Into::into)
    }

    pub async fn course_after_class_exercises(
        &self,
        lesson_id: &str,
        product_id: Option<&str>,
        video_id: Option<&str>,
        is_sub_video: bool,
    ) -> Result<Vec<AfterClassExerciseItem>, ApiErrorDto> {
        self.state
            .client
            .courses()
            .after_class_exercises_full(lesson_id, product_id, video_id, is_sub_video)
            .await
            .map_err(Into::into)
    }

    pub async fn course_get_note(
        &self,
        course_id: &str,
        lesson_id: &str,
        spec_id: Option<&str>,
    ) -> Result<Option<CourseNoteItem>, ApiErrorDto> {
        let page = self
            .state
            .client
            .courses()
            .course_notes_with_spec(Some(course_id), Some(lesson_id), spec_id, 1, 10)
            .await
            .map_err(ApiErrorDto::from)?;

        let matched = if let Some(target_spec) = spec_id {
            page.records
                .iter()
                .find(|n| n.spec_id.as_deref() == Some(target_spec))
                .cloned()
                .or_else(|| page.records.into_iter().next())
        } else {
            page.records.into_iter().next()
        };

        Ok(matched)
    }

    pub async fn course_save_note(
        &self,
        request: &SaveCourseNoteRequest,
    ) -> Result<CourseNoteItem, ApiErrorDto> {
        self.state
            .client
            .courses()
            .save_course_note(request)
            .await
            .map_err(Into::into)
    }

    pub async fn course_delete_note(&self, note_id: &str) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .courses()
            .delete_course_note(note_id)
            .await
            .map_err(Into::into)
    }

    pub async fn course_list_notes(
        &self,
        course_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> Result<PageResult<CourseNoteItem>, ApiErrorDto> {
        self.course_list_notes_with_spec(course_id, None, page_num, page_size)
            .await
    }

    pub async fn course_list_notes_with_spec(
        &self,
        course_id: Option<&str>,
        spec_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> Result<PageResult<CourseNoteItem>, ApiErrorDto> {
        self.state
            .client
            .courses()
            .course_notes_with_spec(course_id, None, spec_id, page_num, page_size)
            .await
            .map_err(Into::into)
    }

    pub async fn course_play_rank(
        &self,
        course_id: &str,
        spec_id: Option<&str>,
        period: RankPeriod,
    ) -> Result<CourseDurationRankBoard, ApiErrorDto> {
        self.state
            .client
            .courses()
            .duration_rank_for_course(course_id, spec_id, period)
            .await
            .map_err(Into::into)
    }

    pub async fn course_daily_questions(
        &self,
        product_id: &str,
        sku_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> Result<DailyQuestionPage, ApiErrorDto> {
        self.state
            .client
            .courses()
            .daily_questions(product_id, sku_id, page_num, page_size)
            .await
            .map_err(Into::into)
    }

    pub async fn course_daily_question_detail(
        &self,
        question_id: &str,
        product_id: Option<&str>,
    ) -> Result<DailyQuestionDetail, ApiErrorDto> {
        self.state
            .client
            .courses()
            .daily_question_detail(question_id, product_id)
            .await
            .map_err(Into::into)
    }

    pub async fn course_daily_question_submit(
        &self,
        request: &DailyQuestionSubmitRequest,
    ) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .courses()
            .daily_question_submit(request)
            .await
            .map_err(Into::into)
    }

    // =========================================================================
    // 7. Study Center (26)
    // =========================================================================

    pub async fn study_today_tasks(
        &self,
        date: Option<&str>,
    ) -> Result<Vec<TodayTaskItem>, ApiErrorDto> {
        self.study_today_tasks_for_course(None, None, date).await
    }

    pub async fn study_today_tasks_for_course(
        &self,
        product_id: Option<&str>,
        sku_id: Option<&str>,
        date: Option<&str>,
    ) -> Result<Vec<TodayTaskItem>, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .today_tasks_for_course(product_id, sku_id, date)
            .await
            .map_err(Into::into)
    }

    pub async fn study_task_calendar(
        &self,
        year_month: &str,
    ) -> Result<Vec<TaskCalendarDay>, ApiErrorDto> {
        self.study_task_calendar_for_course(None, None, year_month, 2)
            .await
    }

    pub async fn study_task_calendar_for_course(
        &self,
        product_id: Option<&str>,
        sku_id: Option<&str>,
        year_month: &str,
        calendar_type: i32,
    ) -> Result<Vec<TaskCalendarDay>, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .task_calendar_for_course(product_id, sku_id, year_month, calendar_type)
            .await
            .map_err(Into::into)
    }

    pub async fn study_schedule_week(
        &self,
        anchor_date: &str,
    ) -> Result<Vec<ScheduleDayCard>, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .schedule(ScheduleViewMode::Week, anchor_date)
            .await
            .map_err(Into::into)
    }

    pub async fn study_schedule_month(
        &self,
        anchor_date: &str,
    ) -> Result<Vec<ScheduleDayCard>, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .schedule(ScheduleViewMode::Month, anchor_date)
            .await
            .map_err(Into::into)
    }

    pub async fn study_schedule_cards(&self, date: &str) -> Result<ScheduleDayCard, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .schedule_day_card(date)
            .await
            .map_err(Into::into)
    }

    pub async fn study_watch_history(
        &self,
        page_num: u32,
        page_size: u32,
    ) -> Result<PageResult<WatchHistoryItem>, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .watch_history(page_num, page_size)
            .await
            .map_err(Into::into)
    }

    pub async fn study_get_diagnostics(
        &self,
        business_type: BusinessType,
    ) -> Result<StudyPlanSummary, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .study_plan(business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn study_diagnostic_questions(
        &self,
        business_type: BusinessType,
    ) -> Result<Vec<DiagnosticQuestion>, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .diagnostic_questions(business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn study_submit_diagnostics(
        &self,
        business_type: BusinessType,
        answers: &[DiagnosticAnswerInput],
    ) -> Result<StudyPlanSummary, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .submit_diagnostics(business_type, answers)
            .await
            .map_err(Into::into)
    }

    pub async fn study_qa_list(
        &self,
        tab: QaTab,
        subject_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> Result<PageResult<QaItem>, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .qa_list(tab, subject_id, page_num, page_size)
            .await
            .map_err(Into::into)
    }

    pub async fn study_qa_collect_list(
        &self,
        business_type: BusinessType,
        page_num: u32,
        page_size: u32,
    ) -> Result<PageResult<QaItem>, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .qa_list_full(
                business_type,
                QaTab::Collected,
                None,
                None,
                None,
                None,
                page_num,
                page_size,
            )
            .await
            .map_err(Into::into)
    }

    pub async fn study_qa_unread(&self) -> Result<QaUnreadStatus, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .qa_unread_status()
            .await
            .map_err(Into::into)
    }

    pub async fn study_qa_subjects(&self) -> Result<Vec<QaSubjectFilter>, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .qa_subjects()
            .await
            .map_err(Into::into)
    }

    pub async fn study_qa_ask(&self, request: &QaAskRequest) -> Result<QaItem, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .qa_ask(request)
            .await
            .map_err(Into::into)
    }

    pub async fn study_qa_answer(
        &self,
        request: &QaAnswerRequest,
        sku_id: Option<&str>,
        icon_list: &[String],
    ) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .study_center()
            .qa_answer_full(request, sku_id, icon_list)
            .await
            .map_err(Into::into)
    }

    pub async fn study_qa_detail(
        &self,
        parent_id: &str,
        product_id: Option<&str>,
        sku_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> Result<QaThreadDetail, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .qa_thread_detail(parent_id, product_id, sku_id, page_num, page_size)
            .await
            .map_err(Into::into)
    }

    pub async fn study_qa_replenish_ask(
        &self,
        request: &QaAnswerRequest,
        sku_id: Option<&str>,
        icon_list: &[String],
    ) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .study_center()
            .qa_replenish_ask(request, sku_id, icon_list)
            .await
            .map_err(Into::into)
    }

    pub async fn study_qa_unanswered_check(
        &self,
        qa_id: &str,
    ) -> Result<QaUnansweredCheck, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .qa_unanswered_check(qa_id)
            .await
            .map_err(Into::into)
    }

    pub async fn study_qa_modify(&self, request: &QaModifyRequest) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .study_center()
            .qa_modify(request)
            .await
            .map_err(Into::into)
    }

    pub async fn study_qa_toggle_collect(
        &self,
        qa_id: &str,
        collected: bool,
    ) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .study_center()
            .qa_toggle_collect(qa_id, collected)
            .await
            .map_err(Into::into)
    }

    pub async fn study_qa_review_config(&self) -> Result<QaReviewConfig, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .qa_review_config()
            .await
            .map_err(Into::into)
    }

    pub async fn study_qa_submit_review(
        &self,
        request: &QaReviewSubmitRequest,
    ) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .study_center()
            .qa_submit_review(request)
            .await
            .map_err(Into::into)
    }

    pub async fn study_qa_thank_close(
        &self,
        request: &QaThankCloseRequest,
    ) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .study_center()
            .qa_thank_close(request)
            .await
            .map_err(Into::into)
    }

    pub async fn study_notice_groups(&self) -> Result<Vec<NoticeGroupSummary>, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .notice_groups()
            .await
            .map_err(Into::into)
    }

    pub async fn study_notices_list(
        &self,
        group_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> Result<PageResult<NoticeItem>, ApiErrorDto> {
        self.state
            .client
            .study_center()
            .notices(group_id, page_num, page_size)
            .await
            .map_err(Into::into)
    }

    pub async fn study_notices_mark_all_read(&self) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .study_center()
            .mark_all_notices_read()
            .await
            .map_err(Into::into)
    }

    // =========================================================================
    // 8. Learning Effect Quiz, Experience Posts & News (16)
    // =========================================================================

    pub async fn quiz_types(
        &self,
        business_type: BusinessType,
    ) -> Result<Vec<QuizTypeOption>, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .quiz_types(business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn quiz_list(
        &self,
        params: &QuizFilterParams,
    ) -> Result<PageResult<QuizItem>, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .quizzes(params)
            .await
            .map_err(Into::into)
    }

    pub async fn quiz_sku_list(
        &self,
        business_type: BusinessType,
    ) -> Result<Vec<QuizSkuOption>, ApiErrorDto> {
        self.quiz_sku_list_for_type(business_type, None).await
    }

    pub async fn quiz_sku_list_for_type(
        &self,
        business_type: BusinessType,
        test_type: Option<&str>,
    ) -> Result<Vec<QuizSkuOption>, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .quiz_skus_for_type(business_type, test_type.unwrap_or(""))
            .await
            .map_err(Into::into)
    }

    pub async fn quiz_subjects(
        &self,
        business_type: BusinessType,
    ) -> Result<Vec<QuizSubjectOption>, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .quiz_subjects(business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn quiz_task_statuses(
        &self,
        business_type: BusinessType,
    ) -> Result<Vec<QuizTaskStatusOption>, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .quiz_task_statuses(business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn quiz_task_start(
        &self,
        task_date_ms: i64,
        practice_id: &str,
        practice_name: &str,
        sku_id: Option<&str>,
        task_type: i32,
    ) -> Result<QuizTaskStartResult, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .quiz_task_start(task_date_ms, practice_id, practice_name, sku_id, task_type)
            .await
            .map_err(Into::into)
    }

    #[allow(clippy::too_many_arguments)]
    pub async fn quiz_book_records(
        &self,
        business_type: BusinessType,
        section: QuizBookSection,
        group_mode: QuizBookGroupMode,
        legal_question_type: i32,
        subject_id: Option<&str>,
        sku_id: Option<&str>,
        quiz_type: Option<&str>,
        wrong_question_history: bool,
        page_num: u32,
        page_size: u32,
    ) -> Result<QuizBookPageResult, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .quiz_book_records(
                business_type,
                section,
                group_mode,
                legal_question_type,
                subject_id,
                sku_id,
                quiz_type,
                wrong_question_history,
                page_num,
                page_size,
            )
            .await
            .map_err(Into::into)
    }

    pub async fn exp_category_tabs(&self) -> Result<Vec<ExperienceCategoryTab>, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .experience_categories()
            .await
            .map_err(Into::into)
    }

    pub async fn exp_category_tabs_for(
        &self,
        business_type: BusinessType,
    ) -> Result<Vec<ExperienceCategoryTab>, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .experience_categories_for(business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn exp_list(
        &self,
        category_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> Result<PageResult<ExperiencePostSummary>, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .experience_posts(category_id, page_num, page_size)
            .await
            .map_err(Into::into)
    }

    pub async fn exp_list_for(
        &self,
        business_type: BusinessType,
        category_id: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> Result<PageResult<ExperiencePostSummary>, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .experience_posts_for(business_type, category_id, page_num, page_size)
            .await
            .map_err(Into::into)
    }

    pub async fn exp_detail(&self, post_id: &str) -> Result<ExperiencePostDetail, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .experience_post_detail(post_id)
            .await
            .map_err(Into::into)
    }

    pub async fn exp_like(&self, post_id: &str, liked: bool) -> Result<(), ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .experience_set_like(post_id, liked)
            .await
            .map_err(Into::into)
    }

    pub async fn news_categories(
        &self,
        business_type: BusinessType,
    ) -> Result<Vec<NewsCategory>, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .news_categories(business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn news_list(
        &self,
        business_type: BusinessType,
        category_id: Option<&str>,
        tag: Option<&str>,
        page_num: u32,
        page_size: u32,
    ) -> Result<PageResult<NewsSummary>, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .news_list(business_type, category_id, tag, page_num, page_size)
            .await
            .map_err(Into::into)
    }

    pub async fn news_detail(&self, news_id: &str) -> Result<NewsDetail, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .news_detail(news_id)
            .await
            .map_err(Into::into)
    }

    pub async fn news_hot(
        &self,
        business_type: BusinessType,
    ) -> Result<Vec<NewsSummary>, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .hot_news(business_type)
            .await
            .map_err(Into::into)
    }

    pub async fn news_hot_tags(
        &self,
        business_type: BusinessType,
    ) -> Result<Vec<HotTagItem>, ApiErrorDto> {
        self.state
            .client
            .quiz_news()
            .hot_tags(business_type)
            .await
            .map_err(Into::into)
    }

    // =========================================================================
    // 9. Local Preferences & Offline Cache (4)
    // =========================================================================

    pub fn prefs_get(&self) -> Result<ClientPreferences, ApiErrorDto> {
        self.state.db.get_preferences().map_err(Into::into)
    }

    pub fn prefs_save(&self, prefs: &ClientPreferences) -> Result<(), ApiErrorDto> {
        self.state.db.save_preferences(prefs).map_err(Into::into)
    }

    pub fn cache_get_stats(&self) -> Result<CacheStats, ApiErrorDto> {
        compute_cache_stats(&self.state).map_err(Into::into)
    }

    pub async fn cache_get_stats_async(&self) -> Result<CacheStats, ApiErrorDto> {
        let state = Arc::clone(&self.state);
        tokio::task::spawn_blocking(move || compute_cache_stats(&state))
            .await
            .map_err(|e| ApiErrorDto {
                code: "INTERNAL_ERROR".into(),
                message: format!("failed to compute cache stats: {e}"),
                ..ApiErrorDto::default()
            })?
            .map_err(Into::into)
    }

    pub fn cache_clear(&self) -> Result<CacheStats, ApiErrorDto> {
        clear_local_cache(&self.state).map_err(Into::into)
    }

    pub async fn cache_clear_async(&self) -> Result<CacheStats, ApiErrorDto> {
        let state = Arc::clone(&self.state);
        tokio::task::spawn_blocking(move || clear_local_cache(&state))
            .await
            .map_err(|e| ApiErrorDto {
                code: "INTERNAL_ERROR".into(),
                message: format!("failed to clear local cache: {e}"),
                ..ApiErrorDto::default()
            })?
            .map_err(Into::into)
    }

    // =========================================================================
    // Unified JSON-RPC Dispatcher (all 125 methods)
    // =========================================================================

    pub async fn dispatch_json(&self, method: &str, params_json: &str) -> Result<Value, ApiErrorDto> {
        let trimmed = params_json.trim();
        let params: Value = if trimmed.is_empty() || trimmed == "null" {
            json!({})
        } else {
            serde_json::from_str(trimmed).map_err(|e| ApiErrorDto {
                code: "INVALID_PARAMS".into(),
                message: format!("invalid params JSON for `{method}`: {e}"),
                ..ApiErrorDto::default()
            })?
        };

        macro_rules! ok_json {
            ($expr:expr) => {
                serde_json::to_value($expr).map_err(|e| ApiErrorDto {
                    code: "SERIALIZATION_ERROR".into(),
                    message: e.to_string(),
                    ..ApiErrorDto::default()
                })
            };
        }

        match method {
            // 1. Auth & Session (9)
            "auth_status" => ok_json!(self.auth_status().await?),
            "auth_fetch_qr" => ok_json!(self.auth_fetch_qr()),
            "auth_poll_qr" => {
                #[derive(Deserialize)]
                struct P {
                    qr_key: String,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.auth_poll_qr(&p.qr_key).await?)
            }
            "auth_send_sms" => {
                #[derive(Deserialize)]
                struct P {
                    mobile: String,
                    #[serde(default)]
                    captcha_verify_param: Option<String>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.auth_send_sms(&p.mobile, p.captcha_verify_param.as_deref())
                        .await?
                )
            }
            "auth_login_sms" => {
                #[derive(Deserialize)]
                struct P {
                    mobile: String,
                    sms_code: String,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.auth_login_sms(&p.mobile, &p.sms_code).await?)
            }
            "auth_logout" => {
                self.auth_logout().await?;
                Ok(Value::Null)
            }
            "session_get_business_types" => ok_json!(self.session_get_business_types().await?),
            "session_switch_business_type" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                self.session_switch_business_type(p.business_type).await?;
                Ok(Value::Null)
            }
            "session_navbar_express" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.session_navbar_express(p.business_type).await?)
            }

            // 2. Question Bank (13)
            "qb_lobby" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.qb_lobby(p.business_type).await?)
            }
            "qb_catalog_tree" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    subject_id: String,
                    #[serde(default)]
                    parent_id: Option<String>,
                    #[serde(default)]
                    mode: CatalogMode,
                    #[serde(default)]
                    is_subjective: bool,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.qb_catalog_tree_full(
                        p.business_type,
                        &p.subject_id,
                        p.parent_id.as_deref(),
                        p.mode,
                        p.is_subjective
                    )
                    .await?
                )
            }
            "qb_past_exams" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    #[serde(default)]
                    is_subjective: bool,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.qb_past_exams(p.business_type, p.is_subjective).await?)
            }
            "qb_selected_cases" => {
                #[derive(Deserialize)]
                struct P {
                    #[serde(default)]
                    mode: SelectedCaseMode,
                    #[serde(default)]
                    parent_id: Option<String>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.qb_selected_cases(p.mode, p.parent_id.as_deref())
                        .await?
                )
            }
            "qb_smart_volume_filters" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.qb_smart_volume_filters(p.business_type).await?)
            }
            "qb_smart_volumes" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.qb_smart_volumes(p.business_type).await?)
            }
            "qb_generate_smart_volume" => {
                #[derive(Deserialize)]
                struct P {
                    request: SmartVolumeRequest,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.qb_generate_smart_volume(&p.request).await?)
            }
            "qb_generate_smart_volume_paper" => {
                #[derive(Deserialize)]
                struct P {
                    request: SmartVolumeRequest,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.qb_generate_smart_volume_paper(&p.request).await?)
            }
            "qb_search_questions" => {
                #[derive(Deserialize)]
                struct P {
                    request: QuestionSearchRequest,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.qb_search_questions(&p.request).await?)
            }
            "qb_clear_records" => {
                #[derive(Deserialize)]
                struct P {
                    request: ClearRecordRequest,
                    #[serde(default)]
                    clean_up_type: Option<String>,
                    #[serde(default)]
                    question_type_id: Option<String>,
                    #[serde(default)]
                    after_class_exercises_ids: Vec<String>,
                }
                let p: P = parse_params(method, params)?;
                if let Some(cut) = p.clean_up_type.as_deref().filter(|s| !s.is_empty()) {
                    self.state
                        .client
                        .question_bank()
                        .clear_records_full(
                            p.request.business_type,
                            cut,
                            &p.request.catalog_ids,
                            p.question_type_id.as_deref(),
                            &p.after_class_exercises_ids,
                        )
                        .await
                        .map_err(ApiErrorDto::from)?;
                } else {
                    self.qb_clear_records(&p.request).await?;
                }
                Ok(Value::Null)
            }
            "qb_report_overview" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    #[serde(default)]
                    period: DataReportPeriod,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.qb_report_overview(p.business_type, p.period).await?)
            }
            "qb_report_chapters" => {
                let p: QbReportChaptersParams = parse_params(method, params)?;
                ok_json!(
                    self.qb_report_chapters(p.business_type, &p.question_type_id, &p.parent_id)
                        .await?
                )
            }
            "qb_report_chapter_detail" => {
                let p: QbReportChapterDetailParams = parse_params(method, params)?;
                ok_json!(
                    self.qb_report_chapter_detail(
                        p.business_type,
                        &p.catalog_id,
                        p.question_type_id.as_deref(),
                        p.period,
                    )
                    .await?
                )
            }

            // 3. Exercise & Offline Sync (9)
            "exercise_get_paper" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    paper_or_catalog_id: String,
                    #[serde(default)]
                    settings: PracticeSettings,
                    #[serde(default)]
                    prefer_cache: bool,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.exercise_get_paper_with_options(
                        p.business_type,
                        &p.paper_or_catalog_id,
                        &p.settings,
                        p.prefer_cache,
                    )
                    .await?
                )
            }
            "exercise_get_question_list" => {
                #[derive(Deserialize)]
                struct P {
                    answer_id: String,
                    question_ids: Vec<String>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.exercise_get_question_list(&p.answer_id, &p.question_ids)
                        .await?
                )
            }
            "exercise_save_answer" => {
                #[derive(Deserialize)]
                struct P {
                    request: SaveAnswerRequest,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.exercise_save_answer(&p.request).await?)
            }
            "exercise_submit_paper" => {
                #[derive(Deserialize)]
                struct P {
                    request: SubmitPracticeRequest,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.exercise_submit_paper(&p.request).await?)
            }
            "exercise_get_report" => {
                #[derive(Deserialize)]
                struct P {
                    record_id: String,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.exercise_get_report(&p.record_id).await?)
            }
            "exercise_ai_score" => {
                #[derive(Deserialize)]
                struct P {
                    request: AiSubjectiveScoreRequest,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.exercise_ai_score(&p.request).await?)
            }
            "sync_get_summary" => ok_json!(self.sync_get_summary()?),
            "sync_list_pending" => ok_json!(self.sync_list_pending()?),
            "sync_flush_now" => ok_json!(self.sync_flush_now().await?),

            // 4. Personal Bank & Export (11)
            "pb_stats" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    #[serde(default)]
                    is_subjective: bool,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.pb_stats_with_subjective(p.business_type, p.is_subjective)
                        .await?
                )
            }
            "pb_list_by_knowledge" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    section: PersonalBankSection,
                    mode: PersonalBankGroupMode,
                    #[serde(default)]
                    is_subjective: bool,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.pb_list_by_knowledge_full(
                        p.business_type,
                        p.section,
                        p.mode,
                        p.is_subjective
                    )
                    .await?
                )
            }
            "pb_detail_by_knowledge" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    section: PersonalBankSection,
                    #[serde(default)]
                    mode: PersonalBankGroupMode,
                    group_id: String,
                    #[serde(default)]
                    question_type_id: Option<String>,
                    #[serde(default)]
                    is_subjective: bool,
                    page_num: u32,
                    page_size: u32,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.pb_detail_by_knowledge_full(
                        p.business_type,
                        p.section,
                        p.mode,
                        &p.group_id,
                        p.question_type_id.as_deref(),
                        p.is_subjective,
                        p.page_num,
                        p.page_size
                    )
                    .await?
                )
            }
            "pb_wrong_redo_paper" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    #[serde(default)]
                    mode: PersonalBankGroupMode,
                    group_id: String,
                    #[serde(default)]
                    question_type_id: Option<String>,
                    #[serde(default)]
                    is_subjective: bool,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.pb_wrong_redo_paper(
                        p.business_type,
                        p.mode,
                        &p.group_id,
                        p.question_type_id.as_deref(),
                        p.is_subjective
                    )
                    .await?
                )
            }
            "pb_delete_wrong_question" => {
                #[derive(Deserialize)]
                struct P {
                    question_id: String,
                    #[serde(default)]
                    business_type: Option<BusinessType>,
                    #[serde(default)]
                    question_type_id: Option<String>,
                    #[serde(default)]
                    is_subjective: bool,
                }
                let p: P = parse_params(method, params)?;
                self.pb_delete_wrong_question(
                    &p.question_id,
                    p.business_type,
                    p.question_type_id.as_deref(),
                    p.is_subjective,
                )
                .await?;
                Ok(Value::Null)
            }
            "pb_set_wrong_removal_rule" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    rule: WrongRemovalRule,
                }
                let p: P = parse_params(method, params)?;
                self.pb_set_wrong_removal_rule(p.business_type, p.rule)
                    .await?;
                Ok(Value::Null)
            }
            "pb_toggle_favorite" => {
                #[derive(Deserialize)]
                struct P {
                    question_id: String,
                    favorited: bool,
                    #[serde(default)]
                    business_type: Option<BusinessType>,
                    #[serde(default)]
                    question_type_id: Option<String>,
                    #[serde(default)]
                    kind_id: Option<i32>,
                }
                let p: P = parse_params(method, params)?;
                if p.business_type.is_some() || p.question_type_id.is_some() || p.kind_id.is_some() {
                    let biz = p
                        .business_type
                        .unwrap_or_else(|| self.state.client.current_business_type());
                    self.state
                        .client
                        .personal_bank()
                        .set_favorite_full(
                            &p.question_id,
                            p.favorited,
                            biz,
                            p.question_type_id.as_deref(),
                            p.kind_id,
                        )
                        .await
                        .map_err(ApiErrorDto::from)?;
                } else {
                    self.pb_toggle_favorite(&p.question_id, p.favorited).await?;
                }
                Ok(Value::Null)
            }
            "pb_save_note" => {
                #[derive(Deserialize)]
                struct P {
                    request: SaveQuestionNoteRequest,
                    #[serde(default)]
                    business_type: Option<BusinessType>,
                    #[serde(default)]
                    catalog_id: Option<String>,
                    #[serde(default)]
                    kind_id: Option<i32>,
                    #[serde(default)]
                    answer_id: Option<String>,
                    #[serde(default)]
                    is_update: bool,
                }
                let p: P = parse_params(method, params)?;
                if p.is_update
                    || p.business_type.is_some()
                    || p.catalog_id.is_some()
                    || p.kind_id.is_some()
                    || p.answer_id.is_some()
                {
                    let biz = p
                        .business_type
                        .unwrap_or_else(|| self.state.client.current_business_type());
                    let saved = self
                        .state
                        .client
                        .personal_bank()
                        .save_note_full(
                            &p.request,
                            biz,
                            p.catalog_id.as_deref(),
                            p.kind_id,
                            p.answer_id.as_deref(),
                            p.is_update,
                        )
                        .await
                        .map_err(ApiErrorDto::from)?;
                    ok_json!(saved)
                } else {
                    ok_json!(self.pb_save_note(&p.request).await?)
                }
            }
            "pb_practice_history" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    tab: PracticeHistoryTab,
                    #[serde(default)]
                    question_type_id: Option<String>,
                    page_num: u32,
                    page_size: u32,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.state
                        .client
                        .personal_bank()
                        .practice_history_full(
                            p.business_type,
                            p.tab,
                            p.question_type_id.as_deref(),
                            p.page_num,
                            p.page_size,
                        )
                        .await
                        .map_err(ApiErrorDto::from)?
                )
            }
            "pb_teacher_video_sign" => {
                #[derive(Deserialize)]
                struct P {
                    request: TeacherVideoSignRequest,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.pb_teacher_video_sign(&p.request).await?)
            }
            "pb_export_notes_or_wrong" => {
                #[derive(Deserialize)]
                struct P {
                    request: ExportQuestionsRequest,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.pb_export_notes_or_wrong(&p.request).await?)
            }

            // 5. Electronic Laws, Recite Cards & Suji (15)
            "law_check_version" => ok_json!(self.law_check_version().await?),
            "law_sync_statutes" => ok_json!(self.law_sync_statutes().await?),
            "law_get_tree" => ok_json!(self.law_get_tree().await?),
            "law_get_articles" => {
                #[derive(Deserialize)]
                struct P {
                    law_id: String,
                    #[serde(default)]
                    chapter_title: Option<String>,
                    #[serde(default)]
                    is_leaf: bool,
                    #[serde(default)]
                    law_title: Option<String>,
                    #[serde(default)]
                    offset: u32,
                    #[serde(default = "default_law_article_limit")]
                    limit: u32,
                }
                fn default_law_article_limit() -> u32 {
                    100
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.law_get_articles(
                        &p.law_id,
                        p.chapter_title.as_deref(),
                        p.is_leaf,
                        p.law_title.as_deref(),
                        p.offset,
                        p.limit,
                    )
                    .await?
                )
            }
            "law_search_offline" => {
                #[derive(Deserialize)]
                struct P {
                    query: LawSearchQuery,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.law_search_offline_async(p.query).await?)
            }
            "law_recite_stats" => ok_json!(self.law_recite_stats().await?),
            "law_recite_subjects" => {
                #[derive(Deserialize)]
                struct P {
                    #[serde(default)]
                    business_type: Option<BusinessType>,
                }
                let p: P = parse_params(method, params)?;
                if let Some(biz) = p.business_type {
                    ok_json!(
                        self.state
                            .client
                            .laws_recite()
                            .recite_subjects_for(biz)
                            .await
                            .map_err(ApiErrorDto::from)?
                    )
                } else {
                    ok_json!(self.law_recite_subjects().await?)
                }
            }
            "law_recite_cards" => {
                #[derive(Deserialize)]
                struct P {
                    #[serde(default)]
                    subject_id: Option<String>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.law_recite_cards(p.subject_id.as_deref()).await?)
            }
            "law_mark_recite_card" => {
                #[derive(Deserialize)]
                struct P {
                    request: UpdateReciteCardStatusRequest,
                    #[serde(default)]
                    answer_id: Option<String>,
                    #[serde(default)]
                    business_type: Option<BusinessType>,
                }
                let p: P = parse_params(method, params)?;
                self.law_mark_recite_card_full(
                    &p.request,
                    p.answer_id.as_deref(),
                    p.business_type,
                )
                .await?;
                Ok(Value::Null)
            }
            "suji_overview" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.suji_overview(p.business_type).await?)
            }
            "suji_children" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    parent_catalog_id: String,
                    question_type_id: String,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.suji_children(
                        p.business_type,
                        &p.parent_catalog_id,
                        &p.question_type_id
                    )
                    .await?
                )
            }
            "suji_question_list" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    catalog_id: String,
                    #[serde(default)]
                    question_type_id: Option<String>,
                    #[serde(default)]
                    mine_type: Option<String>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.suji_question_list(
                        p.business_type,
                        &p.catalog_id,
                        p.question_type_id.as_deref(),
                        p.mine_type.as_deref(),
                    )
                    .await?
                )
            }
            "suji_submit_answer" => {
                #[derive(Deserialize)]
                struct P {
                    request: SujiSubmitRequest,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.suji_submit_answer(&p.request).await?)
            }
            "suji_restart_catalog" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    catalog_id: String,
                    question_type_id: String,
                }
                let p: P = parse_params(method, params)?;
                self.suji_restart_catalog(
                    p.business_type,
                    &p.catalog_id,
                    &p.question_type_id,
                )
                .await?;
                Ok(Value::Null)
            }
            "suji_mine_catalog" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    mine_type: String,
                    #[serde(default)]
                    question_type_id: Option<String>,
                    #[serde(default)]
                    parent_catalog_id: Option<String>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.suji_mine_catalog(
                        p.business_type,
                        &p.mine_type,
                        p.question_type_id.as_deref(),
                        p.parent_catalog_id.as_deref(),
                    )
                    .await?
                )
            }

            // 6. Courses & Playback (22)
            "course_my_types" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.course_my_types(p.business_type).await?)
            }
            "course_my_list" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    #[serde(default)]
                    tab: CourseFilterTab,
                    #[serde(default)]
                    product_type_id: Option<String>,
                    page_num: u32,
                    page_size: u32,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.course_my_list(
                        p.business_type,
                        p.tab,
                        p.product_type_id.as_deref(),
                        p.page_num,
                        p.page_size
                    )
                    .await?
                )
            }
            "course_open_filters" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.course_open_filters(p.business_type).await?)
            }
            "course_open_list" => {
                #[derive(Deserialize)]
                struct P {
                    query: OpenCourseQuery,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.course_open_list(&p.query).await?)
            }
            "course_package_detail" => {
                #[derive(Deserialize)]
                struct P {
                    package_id: String,
                    #[serde(default)]
                    sku_id: Option<String>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.course_package_detail(&p.package_id, p.sku_id.as_deref())
                        .await?
                )
            }
            "course_main_videos" => {
                #[derive(Deserialize)]
                struct P {
                    package_id: String,
                    #[serde(default)]
                    parent_id: Option<String>,
                    #[serde(default)]
                    sku_id: Option<String>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.course_main_videos(
                        &p.package_id,
                        p.parent_id.as_deref(),
                        p.sku_id.as_deref()
                    )
                    .await?
                )
            }
            "course_sub_videos" => {
                #[derive(Deserialize)]
                struct P {
                    package_id: String,
                    lesson_id: String,
                    #[serde(default)]
                    sku_id: Option<String>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.course_sub_videos(&p.package_id, &p.lesson_id, p.sku_id.as_deref())
                        .await?
                )
            }
            "course_lesson_play_info" => {
                #[derive(Deserialize)]
                struct P {
                    lesson_id: String,
                    #[serde(default)]
                    product_id: Option<String>,
                    #[serde(default)]
                    sku_id: Option<String>,
                    #[serde(default)]
                    is_sub_video: bool,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.course_lesson_play_info(
                        &p.lesson_id,
                        p.product_id.as_deref(),
                        p.sku_id.as_deref(),
                        p.is_sub_video
                    )
                    .await?
                )
            }
            "course_report_heartbeat" => {
                #[derive(Deserialize)]
                struct P {
                    request: LessonHeartbeatRequest,
                }
                let p: P = parse_params(method, params)?;
                self.course_report_heartbeat(&p.request).await?;
                Ok(Value::Null)
            }
            "course_live_entry" => {
                let p: CourseLiveEntryParams = parse_params(method, params)?;
                ok_json!(
                    self.course_live_entry(&p.serial, &p.product_id, p.sku_id.as_deref())
                        .await?
                )
            }
            "course_lesson_wares" => {
                #[derive(Deserialize)]
                struct P {
                    lesson_id: String,
                    #[serde(default)]
                    product_id: Option<String>,
                    #[serde(default)]
                    sku_id: Option<String>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.course_lesson_wares(
                        &p.lesson_id,
                        p.product_id.as_deref(),
                        p.sku_id.as_deref()
                    )
                    .await?
                )
            }
            "course_cache_ware_pdf" => {
                #[derive(Deserialize)]
                struct P {
                    ware: LessonWareItem,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.course_cache_ware_pdf(p.ware).await?)
            }
            "course_ai_summary" => {
                #[derive(Deserialize)]
                struct P {
                    file_id: String,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.course_ai_summary(&p.file_id).await?)
            }
            "course_after_class_exercises" => {
                #[derive(Deserialize)]
                struct P {
                    lesson_id: String,
                    #[serde(default)]
                    product_id: Option<String>,
                    #[serde(default)]
                    video_id: Option<String>,
                    #[serde(default)]
                    is_sub_video: bool,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.course_after_class_exercises(
                        &p.lesson_id,
                        p.product_id.as_deref(),
                        p.video_id.as_deref(),
                        p.is_sub_video
                    )
                    .await?
                )
            }
            "course_get_note" => {
                #[derive(Deserialize)]
                struct P {
                    course_id: String,
                    lesson_id: String,
                    #[serde(default)]
                    spec_id: Option<String>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.course_get_note(&p.course_id, &p.lesson_id, p.spec_id.as_deref())
                        .await?
                )
            }
            "course_save_note" => {
                #[derive(Deserialize)]
                struct P {
                    request: SaveCourseNoteRequest,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.course_save_note(&p.request).await?)
            }
            "course_delete_note" => {
                #[derive(Deserialize)]
                struct P {
                    note_id: String,
                }
                let p: P = parse_params(method, params)?;
                self.course_delete_note(&p.note_id).await?;
                Ok(Value::Null)
            }
            "course_list_notes" => {
                let p: CourseListNotesParams = parse_params(method, params)?;
                ok_json!(
                    self.course_list_notes_with_spec(
                        p.course_id.as_deref(),
                        p.spec_id.as_deref(),
                        p.page_num,
                        p.page_size
                    )
                    .await?
                )
            }
            "course_play_rank" => {
                #[derive(Deserialize)]
                struct P {
                    course_id: String,
                    #[serde(default)]
                    spec_id: Option<String>,
                    #[serde(default)]
                    period: RankPeriod,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.course_play_rank(&p.course_id, p.spec_id.as_deref(), p.period)
                        .await?
                )
            }
            "course_daily_questions" => {
                #[derive(Deserialize)]
                struct P {
                    product_id: String,
                    #[serde(default)]
                    sku_id: Option<String>,
                    #[serde(default = "default_dq_page_num")]
                    page_num: u32,
                    #[serde(default = "default_dq_page_size")]
                    page_size: u32,
                }
                fn default_dq_page_num() -> u32 {
                    1
                }
                fn default_dq_page_size() -> u32 {
                    10
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.course_daily_questions(
                        &p.product_id,
                        p.sku_id.as_deref(),
                        p.page_num,
                        p.page_size,
                    )
                    .await?
                )
            }
            "course_daily_question_detail" => {
                #[derive(Deserialize)]
                struct P {
                    question_id: String,
                    #[serde(default)]
                    product_id: Option<String>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.course_daily_question_detail(&p.question_id, p.product_id.as_deref())
                        .await?
                )
            }
            "course_daily_question_submit" => {
                #[derive(Deserialize)]
                struct P {
                    request: DailyQuestionSubmitRequest,
                }
                let p: P = parse_params(method, params)?;
                self.course_daily_question_submit(&p.request).await?;
                Ok(Value::Null)
            }

            // 7. Study Center (26)
            "study_today_tasks" => {
                #[derive(Deserialize)]
                struct P {
                    #[serde(default)]
                    date: Option<String>,
                    #[serde(default)]
                    product_id: Option<String>,
                    #[serde(default)]
                    sku_id: Option<String>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.study_today_tasks_for_course(
                        p.product_id.as_deref(),
                        p.sku_id.as_deref(),
                        p.date.as_deref()
                    )
                    .await?
                )
            }
            "study_task_calendar" => {
                let p: StudyTaskCalendarParams = parse_params(method, params)?;
                ok_json!(
                    self.study_task_calendar_for_course(
                        p.product_id.as_deref(),
                        p.sku_id.as_deref(),
                        &p.year_month,
                        p.calendar_type
                    )
                    .await?
                )
            }
            "study_schedule_week" => {
                #[derive(Deserialize)]
                struct P {
                    anchor_date: String,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.study_schedule_week(&p.anchor_date).await?)
            }
            "study_schedule_month" => {
                #[derive(Deserialize)]
                struct P {
                    anchor_date: String,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.study_schedule_month(&p.anchor_date).await?)
            }
            "study_schedule_cards" => {
                #[derive(Deserialize)]
                struct P {
                    date: String,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.study_schedule_cards(&p.date).await?)
            }
            "study_watch_history" => {
                #[derive(Deserialize)]
                struct P {
                    page_num: u32,
                    page_size: u32,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.study_watch_history(p.page_num, p.page_size).await?)
            }
            "study_get_diagnostics" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.study_get_diagnostics(p.business_type).await?)
            }
            "study_diagnostic_questions" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.study_diagnostic_questions(p.business_type).await?)
            }
            "study_submit_diagnostics" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    answers: Vec<DiagnosticAnswerInput>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.study_submit_diagnostics(p.business_type, &p.answers)
                        .await?
                )
            }
            "study_qa_list" => {
                let p: StudyQaListParams = parse_params(method, params)?;
                if p.business_type.is_some()
                    || p.product_id.is_some()
                    || p.sku_id.is_some()
                    || p.keyword.is_some()
                {
                    let biz = p
                        .business_type
                        .unwrap_or_else(|| self.state.client.current_business_type());
                    ok_json!(
                        self.state
                            .client
                            .study_center()
                            .qa_list_full(
                                biz,
                                p.tab,
                                p.subject_id.as_deref(),
                                p.product_id.as_deref(),
                                p.sku_id.as_deref(),
                                p.keyword.as_deref(),
                                p.page_num,
                                p.page_size,
                            )
                            .await
                            .map_err(ApiErrorDto::from)?
                    )
                } else {
                    ok_json!(
                        self.study_qa_list(p.tab, p.subject_id.as_deref(), p.page_num, p.page_size)
                            .await?
                    )
                }
            }
            "study_qa_collect_list" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    page_num: u32,
                    page_size: u32,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.study_qa_collect_list(p.business_type, p.page_num, p.page_size)
                        .await?
                )
            }
            "study_qa_unread" => ok_json!(self.study_qa_unread().await?),
            "study_qa_subjects" => ok_json!(self.study_qa_subjects().await?),
            "study_qa_ask" => {
                #[derive(Deserialize)]
                struct P {
                    request: QaAskRequest,
                    #[serde(default)]
                    product_id: Option<String>,
                    #[serde(default)]
                    sku_id: Option<String>,
                    #[serde(default)]
                    lesson_id: Option<String>,
                    #[serde(default)]
                    icon_list: Vec<String>,
                }
                let p: P = parse_params(method, params)?;
                if p.product_id.is_some()
                    || p.sku_id.is_some()
                    || p.lesson_id.is_some()
                    || !p.icon_list.is_empty()
                {
                    ok_json!(
                        self.state
                            .client
                            .study_center()
                            .qa_ask_full(
                                &p.request,
                                p.product_id.as_deref(),
                                p.sku_id.as_deref(),
                                p.lesson_id.as_deref(),
                                &p.icon_list,
                            )
                            .await
                            .map_err(ApiErrorDto::from)?
                    )
                } else {
                    ok_json!(self.study_qa_ask(&p.request).await?)
                }
            }
            "study_qa_answer" => {
                #[derive(Deserialize)]
                struct P {
                    request: QaAnswerRequest,
                    #[serde(default)]
                    sku_id: Option<String>,
                    #[serde(default)]
                    icon_list: Vec<String>,
                }
                let p: P = parse_params(method, params)?;
                self.study_qa_answer(&p.request, p.sku_id.as_deref(), &p.icon_list)
                    .await?;
                Ok(Value::Null)
            }
            "study_qa_detail" => {
                #[derive(Deserialize)]
                struct P {
                    parent_id: String,
                    #[serde(default)]
                    product_id: Option<String>,
                    #[serde(default)]
                    sku_id: Option<String>,
                    #[serde(default = "default_qa_page_num")]
                    page_num: u32,
                    #[serde(default = "default_qa_page_size")]
                    page_size: u32,
                }
                fn default_qa_page_num() -> u32 {
                    1
                }
                fn default_qa_page_size() -> u32 {
                    20
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.study_qa_detail(
                        &p.parent_id,
                        p.product_id.as_deref(),
                        p.sku_id.as_deref(),
                        p.page_num,
                        p.page_size,
                    )
                    .await?
                )
            }
            "study_qa_replenish_ask" => {
                #[derive(Deserialize)]
                struct P {
                    request: QaAnswerRequest,
                    #[serde(default)]
                    sku_id: Option<String>,
                    #[serde(default)]
                    icon_list: Vec<String>,
                }
                let p: P = parse_params(method, params)?;
                self.study_qa_replenish_ask(&p.request, p.sku_id.as_deref(), &p.icon_list)
                    .await?;
                Ok(Value::Null)
            }
            "study_qa_unanswered_check" => {
                #[derive(Deserialize)]
                struct P {
                    qa_id: String,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.study_qa_unanswered_check(&p.qa_id).await?)
            }
            "study_qa_modify" => {
                #[derive(Deserialize)]
                struct P {
                    request: QaModifyRequest,
                }
                let p: P = parse_params(method, params)?;
                self.study_qa_modify(&p.request).await?;
                Ok(Value::Null)
            }
            "study_qa_toggle_collect" => {
                #[derive(Deserialize)]
                struct P {
                    qa_id: String,
                    collected: bool,
                }
                let p: P = parse_params(method, params)?;
                self.study_qa_toggle_collect(&p.qa_id, p.collected).await?;
                Ok(Value::Null)
            }
            "study_qa_review_config" => ok_json!(self.study_qa_review_config().await?),
            "study_qa_submit_review" => {
                #[derive(Deserialize)]
                struct P {
                    request: QaReviewSubmitRequest,
                }
                let p: P = parse_params(method, params)?;
                self.study_qa_submit_review(&p.request).await?;
                Ok(Value::Null)
            }
            "study_qa_thank_close" => {
                #[derive(Deserialize)]
                struct P {
                    request: QaThankCloseRequest,
                }
                let p: P = parse_params(method, params)?;
                self.study_qa_thank_close(&p.request).await?;
                Ok(Value::Null)
            }
            "study_notice_groups" => ok_json!(self.study_notice_groups().await?),
            "study_notices_list" => {
                #[derive(Deserialize)]
                struct P {
                    #[serde(default)]
                    group_id: Option<String>,
                    page_num: u32,
                    page_size: u32,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.study_notices_list(p.group_id.as_deref(), p.page_num, p.page_size)
                        .await?
                )
            }
            "study_notices_mark_all_read" => {
                self.study_notices_mark_all_read().await?;
                Ok(Value::Null)
            }

            // 8. Learning Effect Quiz, Experience Posts & News (16)
            "quiz_types" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.quiz_types(p.business_type).await?)
            }
            "quiz_list" => {
                #[derive(Deserialize)]
                struct P {
                    params: QuizFilterParams,
                    #[serde(default)]
                    explicit_type_id: Option<String>,
                    #[serde(default)]
                    keyword: Option<String>,
                }
                let p: P = parse_params(method, params)?;
                if p.explicit_type_id.is_some() || p.keyword.is_some() {
                    ok_json!(
                        self.state
                            .client
                            .quiz_news()
                            .quizzes_full(
                                &p.params,
                                p.explicit_type_id.as_deref(),
                                p.keyword.as_deref()
                            )
                            .await
                            .map_err(ApiErrorDto::from)?
                    )
                } else {
                    ok_json!(self.quiz_list(&p.params).await?)
                }
            }
            "quiz_sku_list" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    #[serde(default)]
                    test_type: Option<String>,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.quiz_sku_list_for_type(p.business_type, p.test_type.as_deref())
                        .await?
                )
            }
            "quiz_subjects" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.quiz_subjects(p.business_type).await?)
            }
            "quiz_task_statuses" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.quiz_task_statuses(p.business_type).await?)
            }
            "quiz_task_start" => {
                #[derive(Deserialize)]
                struct P {
                    task_date_ms: i64,
                    practice_id: String,
                    #[serde(default)]
                    practice_name: String,
                    #[serde(default)]
                    sku_id: Option<String>,
                    #[serde(default = "default_quiz_task_type")]
                    task_type: i32,
                }
                fn default_quiz_task_type() -> i32 {
                    1
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.quiz_task_start(
                        p.task_date_ms,
                        &p.practice_id,
                        &p.practice_name,
                        p.sku_id.as_deref(),
                        p.task_type,
                    )
                    .await?
                )
            }
            "quiz_book_records" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    #[serde(default)]
                    section: QuizBookSection,
                    #[serde(default)]
                    group_mode: QuizBookGroupMode,
                    #[serde(default)]
                    legal_question_type: i32,
                    #[serde(default)]
                    subject_id: Option<String>,
                    #[serde(default)]
                    sku_id: Option<String>,
                    #[serde(default)]
                    quiz_type: Option<String>,
                    #[serde(default)]
                    wrong_question_history: bool,
                    #[serde(default = "default_quiz_book_page")]
                    page_num: u32,
                    #[serde(default = "default_quiz_book_size")]
                    page_size: u32,
                }
                fn default_quiz_book_page() -> u32 {
                    1
                }
                fn default_quiz_book_size() -> u32 {
                    20
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.quiz_book_records(
                        p.business_type,
                        p.section,
                        p.group_mode,
                        p.legal_question_type,
                        p.subject_id.as_deref(),
                        p.sku_id.as_deref(),
                        p.quiz_type.as_deref(),
                        p.wrong_question_history,
                        p.page_num,
                        p.page_size,
                    )
                    .await?
                )
            }
            "exp_category_tabs" => {
                #[derive(Deserialize)]
                struct P {
                    #[serde(default)]
                    business_type: Option<BusinessType>,
                }
                let p: P = parse_params(method, params)?;
                if let Some(biz) = p.business_type {
                    ok_json!(self.exp_category_tabs_for(biz).await?)
                } else {
                    ok_json!(self.exp_category_tabs().await?)
                }
            }
            "exp_list" => {
                #[derive(Deserialize)]
                struct P {
                    #[serde(default)]
                    business_type: Option<BusinessType>,
                    #[serde(default)]
                    category_id: Option<String>,
                    page_num: u32,
                    page_size: u32,
                }
                let p: P = parse_params(method, params)?;
                if let Some(biz) = p.business_type {
                    ok_json!(
                        self.exp_list_for(
                            biz,
                            p.category_id.as_deref(),
                            p.page_num,
                            p.page_size
                        )
                        .await?
                    )
                } else {
                    ok_json!(
                        self.exp_list(p.category_id.as_deref(), p.page_num, p.page_size)
                            .await?
                    )
                }
            }
            "exp_detail" => {
                #[derive(Deserialize)]
                struct P {
                    post_id: String,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.exp_detail(&p.post_id).await?)
            }
            "exp_like" => {
                #[derive(Deserialize)]
                struct P {
                    post_id: String,
                    liked: bool,
                }
                let p: P = parse_params(method, params)?;
                self.exp_like(&p.post_id, p.liked).await?;
                Ok(Value::Null)
            }
            "news_categories" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.news_categories(p.business_type).await?)
            }
            "news_list" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                    #[serde(default)]
                    category_id: Option<String>,
                    #[serde(default)]
                    tag: Option<String>,
                    page_num: u32,
                    page_size: u32,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(
                    self.news_list(
                        p.business_type,
                        p.category_id.as_deref(),
                        p.tag.as_deref(),
                        p.page_num,
                        p.page_size
                    )
                    .await?
                )
            }
            "news_detail" => {
                #[derive(Deserialize)]
                struct P {
                    news_id: String,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.news_detail(&p.news_id).await?)
            }
            "news_hot" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.news_hot(p.business_type).await?)
            }
            "news_hot_tags" => {
                #[derive(Deserialize)]
                struct P {
                    business_type: BusinessType,
                }
                let p: P = parse_params(method, params)?;
                ok_json!(self.news_hot_tags(p.business_type).await?)
            }

            // 9. Local Preferences & Offline Cache (4)
            "prefs_get" => ok_json!(self.prefs_get()?),
            "prefs_save" => {
                #[derive(Deserialize)]
                struct P {
                    prefs: ClientPreferences,
                }
                let p: P = parse_params(method, params)?;
                self.prefs_save(&p.prefs)?;
                Ok(Value::Null)
            }
            "cache_get_stats" => ok_json!(self.cache_get_stats_async().await?),
            "cache_clear" => ok_json!(self.cache_clear_async().await?),

            unknown => Err(ApiErrorDto {
                code: "UNKNOWN_METHOD".into(),
                message: format!("unknown QingMeiService RPC method `{unknown}`"),
                ..ApiErrorDto::default()
            }),
        }
    }
}

#[derive(Deserialize)]
struct QbReportChaptersParams {
    business_type: BusinessType,
    question_type_id: String,
    #[serde(default)]
    parent_id: String,
    #[serde(default)]
    #[allow(dead_code)]
    period: Option<DataReportPeriod>,
    #[serde(default)]
    #[allow(dead_code)]
    search_type: Option<u8>,
}

#[derive(Deserialize)]
struct QbReportChapterDetailParams {
    business_type: BusinessType,
    catalog_id: String,
    #[serde(default)]
    question_type_id: Option<String>,
    #[serde(default)]
    period: DataReportPeriod,
}

#[derive(Deserialize)]
struct CourseLiveEntryParams {
    #[serde(alias = "lesson_id")]
    serial: String,
    #[serde(default)]
    product_id: String,
    #[serde(default)]
    sku_id: Option<String>,
}

#[derive(Deserialize)]
struct CourseListNotesParams {
    #[serde(default)]
    course_id: Option<String>,
    #[serde(default)]
    spec_id: Option<String>,
    page_num: u32,
    page_size: u32,
}

fn default_calendar_type() -> i32 {
    2
}

#[derive(Deserialize)]
struct StudyTaskCalendarParams {
    year_month: String,
    #[serde(default)]
    product_id: Option<String>,
    #[serde(default)]
    sku_id: Option<String>,
    #[serde(default = "default_calendar_type")]
    calendar_type: i32,
}

#[derive(Deserialize)]
struct StudyQaListParams {
    #[serde(default)]
    tab: QaTab,
    #[serde(default)]
    subject_id: Option<String>,
    #[serde(default)]
    business_type: Option<BusinessType>,
    #[serde(default)]
    product_id: Option<String>,
    #[serde(default)]
    sku_id: Option<String>,
    #[serde(default, alias = "word")]
    keyword: Option<String>,
    page_num: u32,
    page_size: u32,
}

fn parse_params<T: DeserializeOwned>(method: &str, value: Value) -> Result<T, ApiErrorDto> {
    serde_json::from_value(value).map_err(|e| ApiErrorDto {
        code: "INVALID_PARAMS".into(),
        message: format!("invalid parameters for `{method}`: {e}"),
        ..ApiErrorDto::default()
    })
}

fn wares_disk_bytes(state: &AppState) -> u64 {
    let dir = state.wares_dir();
    let Ok(entries) = std::fs::read_dir(dir) else {
        return 0;
    };
    entries
        .flatten()
        .filter_map(|e| e.metadata().ok())
        .filter(|m| m.is_file())
        .map(|m| m.len())
        .sum()
}

pub fn compute_cache_stats(state: &AppState) -> QingMeiResult<CacheStats> {
    let mut stats = state.db.cache_stats()?;
    stats.db_size_bytes = stats.db_size_bytes.saturating_add(wares_disk_bytes(state));
    Ok(stats)
}

pub fn clear_local_cache(state: &AppState) -> QingMeiResult<CacheStats> {
    let wares_dir = state.wares_dir();
    if wares_dir.exists() {
        match std::fs::remove_dir_all(&wares_dir) {
            Ok(()) => {}
            Err(err) if err.kind() == std::io::ErrorKind::NotFound => {}
            Err(err) => {
                return Err(QingMeiError::Storage(format!(
                    "无法清理讲义缓存目录（文件可能正被占用）：{err}"
                )));
            }
        }
    }

    state.db.clear_cache()?;
    compute_cache_stats(state)
}

#[cfg(test)]
mod tests {
    use super::*;
    use qingmei_core::QingMeiDatabase;
    use qingmei_shared::{AnswerItemPayload, CbtTheme, UiThemeMode};
    use std::collections::BTreeSet;

    #[test]
    fn supported_methods_contains_unique_names() {
        let unique: BTreeSet<&str> = SUPPORTED_METHODS.into_iter().collect();
        assert_eq!(unique.len(), SUPPORTED_METHODS.len());
    }

    #[tokio::test]
    async fn legacy_zhuma_db_migrates_automatically_to_qingmei_db() {
        let dir = tempfile::tempdir().expect("tempdir");
        let legacy_path = dir.path().join("zhuma.db");
        {
            let old_db = QingMeiDatabase::open(&legacy_path).expect("create legacy db");
            let prefs = ClientPreferences {
                cbt_theme: CbtTheme::Theme3,
                default_business_type: BusinessType::Fashuo,
                ..ClientPreferences::default()
            };
            old_db.save_preferences(&prefs).expect("save legacy prefs");
        }

        let service = QingMeiService::initialize(dir.path().to_path_buf()).expect("init service");
        assert!(dir.path().join("qingmei.db").exists());

        let loaded = service.prefs_get().expect("load migrated prefs");
        assert_eq!(loaded.cbt_theme, CbtTheme::Theme3);
        assert_eq!(loaded.default_business_type, BusinessType::Fashuo);
        assert_eq!(loaded.ui_theme_mode, UiThemeMode::System);
        assert!(!loaded.sidebar_collapsed);
    }

    #[tokio::test]
    async fn dispatch_json_handles_local_prefs_theme_mode_and_cache() {
        let dir = tempfile::tempdir().expect("tempdir");
        let service = QingMeiService::initialize(dir.path().to_path_buf()).expect("init service");

        let default_prefs: ClientPreferences = serde_json::from_value(
            service
                .dispatch_json("prefs_get", "{}")
                .await
                .expect("prefs_get"),
        )
        .expect("decode prefs");
        assert_eq!(default_prefs.ui_theme_mode, UiThemeMode::System);

        let mut updated = default_prefs;
        updated.ui_theme_mode = UiThemeMode::Dark;
        updated.sidebar_collapsed = true;
        updated.cbt_theme = CbtTheme::Theme2;

        service
            .dispatch_json(
                "prefs_save",
                &serde_json::to_string(&json!({ "prefs": updated })).unwrap(),
            )
            .await
            .expect("prefs_save");

        let reloaded: ClientPreferences = serde_json::from_value(
            service
                .dispatch_json("prefs_get", "{}")
                .await
                .expect("prefs_get again"),
        )
        .expect("decode reloaded prefs");
        assert_eq!(reloaded, updated);

        // Verify QR generation and sync summary work offline through dispatch_json
        let qr: QrCodePayload = serde_json::from_value(
            service
                .dispatch_json("auth_fetch_qr", "{}")
                .await
                .expect("auth_fetch_qr"),
        )
        .expect("decode qr");
        assert!(qr.qr_content.contains("zhumavip.com"));

        // Enqueue offline draft and ensure cache_clear preserves it
        service
            .state()
            .sync_engine
            .enqueue_answer_draft(&SaveAnswerRequest {
                paper_id: "p1".into(),
                record_id: None,
                item: AnswerItemPayload {
                    question_id: "q1".into(),
                    sub_question_id: None,
                    answer: "B".into(),
                    elapsed_ms: 800,
                    is_marked: false,
                },
            })
            .expect("enqueue");

        let _cleared = service
            .dispatch_json("cache_clear", "{}")
            .await
            .expect("cache_clear");

        let summary: SyncQueueSummary = serde_json::from_value(
            service
                .dispatch_json("sync_get_summary", "{}")
                .await
                .expect("sync_get_summary"),
        )
        .expect("decode summary");
        assert_eq!(summary.pending_count, 1);

        // Unknown method yields structured ApiErrorDto
        let err = service
            .dispatch_json("no_such_method", "{}")
            .await
            .expect_err("unknown method should fail");
        assert_eq!(err.code, "UNKNOWN_METHOD");
    }

    #[test]
    fn rpc_contract_parameter_deserialization_matches_docs_and_clients() {
        // 1. qb_report_chapters: both Flutter (`parent_id`) and contract (`period`/`search_type`, omitted `parent_id`).
        let p1: QbReportChaptersParams = parse_params(
            "qb_report_chapters",
            json!({
                "business_type": "fakao",
                "question_type_id": "101",
                "parent_id": "202"
            }),
        )
        .expect("flutter qb_report_chapters payload");
        assert_eq!(p1.parent_id, "202");

        let p2: QbReportChaptersParams = parse_params(
            "qb_report_chapters",
            json!({
                "business_type": "fashuo",
                "question_type_id": "101",
                "period": "today",
                "search_type": 1
            }),
        )
        .expect("contract qb_report_chapters payload");
        assert!(p2.parent_id.is_empty());
        assert_eq!(p2.search_type, Some(1));

        // 2. qb_report_chapter_detail: `question_type_id` is optional.
        let p3: QbReportChapterDetailParams = parse_params(
            "qb_report_chapter_detail",
            json!({
                "business_type": "fakao",
                "catalog_id": "303"
            }),
        )
        .expect("qb_report_chapter_detail optional question_type_id");
        assert_eq!(p3.question_type_id, None);

        // 3. course_live_entry: accepts both `serial` and alias `lesson_id`, optional `product_id`.
        let p4: CourseLiveEntryParams = parse_params(
            "course_live_entry",
            json!({
                "serial": "live-99",
                "product_id": "prod-1",
                "sku_id": "sku-2"
            }),
        )
        .expect("flutter course_live_entry payload");
        assert_eq!(p4.serial, "live-99");
        assert_eq!(p4.product_id, "prod-1");

        let p5: CourseLiveEntryParams = parse_params(
            "course_live_entry",
            json!({
                "lesson_id": "lesson-88"
            }),
        )
        .expect("contract course_live_entry alias payload");
        assert_eq!(p5.serial, "lesson-88");
        assert!(p5.product_id.is_empty());

        // 4. study_qa_list: accepts both `keyword` and alias `word`.
        let p6: StudyQaListParams = parse_params(
            "study_qa_list",
            json!({
                "tab": "myQuestions",
                "word": "刑法",
                "page_num": 1,
                "page_size": 20
            }),
        )
        .expect("contract study_qa_list word alias");
        assert_eq!(p6.keyword.as_deref(), Some("刑法"));
        assert_eq!(p6.business_type, None);

        let p7: StudyQaListParams = parse_params(
            "study_qa_list",
            json!({
                "tab": "collected",
                "keyword": "民法",
                "product_id": "p-1",
                "page_num": 1,
                "page_size": 10
            }),
        )
        .expect("flutter study_qa_list keyword");
        assert_eq!(p7.keyword.as_deref(), Some("民法"));
        assert_eq!(p7.product_id.as_deref(), Some("p-1"));

        // 5. course_list_notes optional `spec_id` and study_task_calendar optional `calendar_type`.
        let p8: CourseListNotesParams = parse_params(
            "course_list_notes",
            json!({ "course_id": "c-1", "spec_id": "s-1", "page_num": 1, "page_size": 10 }),
        )
        .expect("course_list_notes with spec_id");
        assert_eq!(p8.spec_id.as_deref(), Some("s-1"));

        let p9: StudyTaskCalendarParams = parse_params(
            "study_task_calendar",
            json!({ "year_month": "2026-05" }),
        )
        .expect("study_task_calendar default calendar_type");
        assert_eq!(p9.calendar_type, 2);
    }

    #[tokio::test]
    async fn law_get_articles_with_zero_limit_returns_local_statutes() {
        let dir = tempfile::tempdir().expect("tempdir");
        let service = QingMeiService::initialize(dir.path().to_path_buf()).expect("init service");

        let articles = vec![LawArticle {
            id: "art-1".into(),
            law_id: "law-1".into(),
            law_title: "中华人民共和国民法典".into(),
            chapter_title: Some("第一编 总则".into()),
            article_no: "第一条".into(),
            title: None,
            content: "为了保护民事主体的合法权益".into(),
            content_html: Some("<p>为了保护民事主体的合法权益</p>".into()),
            sort_order: 1,
        }];
        service
            .state()
            .db
            .replace_statutes("2026.1", &articles)
            .expect("seed local statutes");

        let loaded = service
            .law_get_articles("law-1", None, true, None, 0, 0)
            .await
            .expect("law_get_articles with limit=0");
        assert_eq!(loaded.len(), 1);
        assert_eq!(loaded[0].id, "art-1");
    }

    #[tokio::test]
    async fn smart_volume_cache_requires_prefer_cache_and_clears_on_invalidation() {
        use qingmei_shared::{QuestionItem, QuestionKind};

        let dir = tempfile::tempdir().expect("tempdir");
        let service = QingMeiService::initialize(dir.path().to_path_buf()).expect("init service");

        let cached_paper = ExercisePaper {
            paper_id: "smart-1".into(),
            record_id: Some("rec-1".into()),
            title: "智能组卷测试".into(),
            business_type: BusinessType::Fakao,
            total_count: 1,
            questions: vec![QuestionItem {
                id: "q-1".into(),
                question_no: Some("1".into()),
                kind: QuestionKind::SingleChoice,
                stem_html: "题干".into(),
                correct_answer: Some("A".into()),
                ..QuestionItem::default()
            }],
            ..ExercisePaper::default()
        };

        let smart_key = format!("{}:{}:smart", BusinessType::Fakao.id(), "smart-1");
        service
            .state()
            .db
            .put_cached_json(
                "question",
                &smart_key,
                &serde_json::to_string(&cached_paper).unwrap(),
            )
            .expect("seed smart cache");

        let settings = PracticeSettings {
            code: Some(9),
            ..PracticeSettings::default()
        };

        // Explicit `prefer_cache = true` serves the cached paper immediately without network.
        let served = service
            .exercise_get_paper_with_options(BusinessType::Fakao, "smart-1", &settings, true)
            .await
            .expect("prefer_cache=true should serve cached smart paper");
        assert_eq!(served.paper_id, "smart-1");

        // Clearing smart volume cache (triggered on submit success) removes both paper_id & record_id keys.
        service.invalidate_smart_volume_cache("smart-1", Some("rec-1"));
        assert_eq!(
            service
                .state()
                .db
                .get_cached_json("question", &smart_key)
                .unwrap(),
            None
        );
    }

    #[tokio::test]
    async fn course_cache_ware_pdf_serves_offline_hit_via_core_without_network() {
        let dir = tempfile::tempdir().expect("tempdir");
        let service = QingMeiService::initialize(dir.path().to_path_buf()).expect("init service");

        let ware = LessonWareItem {
            id: "w-offline-1".into(),
            lesson_id: "lesson-1".into(),
            title: "民法讲义".into(),
            file_url: "https://osscdn2.zhongheschool.com/demo/w-offline-1.pdf".into(),
            file_type: Some("pdf".into()),
            file_size_bytes: None,
            local_cached_path: None,
            product_id: None,
            sku_id: None,
        };

        let expected_path = ware_cache_file_path(&service.state().wares_dir(), &ware);
        std::fs::create_dir_all(expected_path.parent().unwrap()).expect("wares dir");
        std::fs::write(&expected_path, b"%PDF-1.7 offline cached").expect("seed cached pdf");

        let cached = service
            .course_cache_ware_pdf(ware)
            .await
            .expect("offline ware hit should succeed without network");
        assert_eq!(
            cached.local_cached_path.as_deref(),
            Some(expected_path.to_string_lossy().as_ref())
        );
        assert_eq!(cached.file_size_bytes, Some(23));
        assert!(service
            .state()
            .db
            .get_cached_ware_path("w-offline-1")
            .unwrap()
            .is_some());
    }
}
