//! Typed Tauri v2 IPC client (`window.__TAURI__.core.invoke`) matching `docs/ipc-contract.md` 1-to-1.
//!
//! Every argument struct uses `snake_case` field names matching `#[tauri::command(rename_all = "snake_case")]`.

use qingmei_shared::{
    AfterClassExerciseItem, AiSubjectiveScoreRequest, AiSubjectiveScoreResult, AiVideoSummary,
    ApiErrorDto, AuthSessionInfo, BusinessType, CacheStats, CatalogMode, CatalogNode,
    ClearRecordRequest, ClientPreferences, CourseChapterNode, CourseDurationRankBoard,
    CourseFilterTab, CourseLessonNode, CourseNoteItem, CoursePackageDetail, CourseSummary,
    DiagnosticAnswerInput, DiagnosticQuestion, ExercisePaper, ExperienceCategoryTab,
    ExperiencePostDetail, ExperiencePostSummary, ExportQuestionsRequest, ExportQuestionsResult,
    HotTagItem, LawSearchHit, LawSearchQuery, LawVersionInfo, LessonPlayInfo, LessonWareItem,
    NavbarExpressInfo, NewsCategory, NewsDetail, NewsSummary, NoticeItem, OfflineDraftItem,
    OpenCourseQuery, PageResult, PastExamYearGroup, PersonalBankGroupMode, PersonalBankGroupNode,
    PersonalBankSection, PersonalBankStats, PracticeHistoryItem, PracticeHistoryTab,
    PracticeReport, PracticeSettings, QaAskRequest, QaItem, QaSubjectFilter, QaTab, QaUnreadStatus,
    QrCodePayload, QrLoginPollResult, QuestionBankLobby, QuestionItem, QuestionNote,
    QuestionSearchItem, QuestionSearchRequest, QuizFilterParams, QuizItem, QuizSkuOption,
    RankPeriod, ReciteCardItem, ReciteGraspStats, SaveAnswerRequest, SaveCourseNoteRequest,
    SaveQuestionNoteRequest, ScheduleDayCard, SelectedCaseCatalogItem, SelectedCaseMode,
    SmartVolumeCatalogItem, SmartVolumeFilterOptions, SmartVolumeRequest, SmsLoginResult,
    StudyPlanSummary, SubmitPracticeRequest, SyncQueueSummary, TaskCalendarDay,
    TeacherVideoSignInfo, TeacherVideoSignRequest, TodayTaskItem, UpdateReciteCardStatusRequest,
    WatchHistoryItem, WrongRemovalRule,
};
use serde::de::DeserializeOwned;
use serde::Serialize;

#[cfg(target_arch = "wasm32")]
mod bridge {
    use js_sys::Promise;
    use wasm_bindgen::prelude::*;

    #[wasm_bindgen]
    extern "C" {
        #[wasm_bindgen(js_namespace = ["window", "__TAURI__", "core"], js_name = invoke, catch)]
        pub fn tauri_invoke(cmd: &str, args: JsValue) -> Result<Promise, JsValue>;
    }
}

#[derive(Serialize)]
struct EmptyArgs {}

#[cfg(target_arch = "wasm32")]
async fn invoke_cmd<A: Serialize, R: DeserializeOwned>(
    cmd: &str,
    args: &A,
) -> Result<R, ApiErrorDto> {
    let js_args = serde_wasm_bindgen::to_value(args).map_err(|e| ApiErrorDto {
        code: "IPC_ENCODE_ERROR".into(),
        message: e.to_string(),
        ..ApiErrorDto::default()
    })?;
    let promise = bridge::tauri_invoke(cmd, js_args).map_err(js_err_to_dto)?;
    let js_val = wasm_bindgen_futures::JsFuture::from(promise)
        .await
        .map_err(js_err_to_dto)?;
    serde_wasm_bindgen::from_value(js_val).map_err(|e| ApiErrorDto {
        code: "IPC_DECODE_ERROR".into(),
        message: e.to_string(),
        ..ApiErrorDto::default()
    })
}

#[cfg(target_arch = "wasm32")]
fn js_err_to_dto(err: wasm_bindgen::JsValue) -> ApiErrorDto {
    if let Ok(dto) = serde_wasm_bindgen::from_value::<ApiErrorDto>(err.clone()) {
        if !dto.code.is_empty() || !dto.message.is_empty() {
            return dto;
        }
    }
    let message = err
        .as_string()
        .or_else(|| {
            js_sys::JSON::stringify(&err)
                .ok()
                .and_then(|s| s.as_string())
        })
        .unwrap_or_else(|| "unknown IPC error".into());
    ApiErrorDto {
        code: "IPC_ERROR".into(),
        message,
        ..ApiErrorDto::default()
    }
}

#[cfg(not(target_arch = "wasm32"))]
async fn invoke_cmd<A: Serialize, R: DeserializeOwned>(
    cmd: &str,
    _args: &A,
) -> Result<R, ApiErrorDto> {
    Err(ApiErrorDto {
        code: "UNSUPPORTED_TARGET".into(),
        message: format!("Tauri IPC command `{cmd}` requires wasm32 runtime"),
        ..ApiErrorDto::default()
    })
}

async fn invoke_unit<A: Serialize>(cmd: &str, args: &A) -> Result<(), ApiErrorDto> {
    invoke_cmd::<A, ()>(cmd, args).await
}

// ============================================================================
// 1. Auth & Session
// ============================================================================

pub async fn auth_status() -> Result<AuthSessionInfo, ApiErrorDto> {
    invoke_cmd("auth_status", &EmptyArgs {}).await
}

pub async fn auth_fetch_qr() -> Result<QrCodePayload, ApiErrorDto> {
    invoke_cmd("auth_fetch_qr", &EmptyArgs {}).await
}

pub async fn auth_poll_qr(qr_key: String) -> Result<QrLoginPollResult, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        qr_key: String,
    }
    invoke_cmd("auth_poll_qr", &Args { qr_key }).await
}

pub async fn auth_send_sms(
    mobile: String,
    captcha_verify_param: Option<String>,
) -> Result<SmsLoginResult, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        mobile: String,
        captcha_verify_param: Option<String>,
    }
    invoke_cmd(
        "auth_send_sms",
        &Args {
            mobile,
            captcha_verify_param,
        },
    )
    .await
}

pub async fn auth_login_sms(
    mobile: String,
    sms_code: String,
) -> Result<SmsLoginResult, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        mobile: String,
        sms_code: String,
    }
    invoke_cmd("auth_login_sms", &Args { mobile, sms_code }).await
}

pub async fn auth_logout() -> Result<(), ApiErrorDto> {
    invoke_unit("auth_logout", &EmptyArgs {}).await
}

pub async fn session_get_business_types() -> Result<Vec<BusinessType>, ApiErrorDto> {
    invoke_cmd("session_get_business_types", &EmptyArgs {}).await
}

pub async fn session_switch_business_type(business_type: BusinessType) -> Result<(), ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
    }
    invoke_unit("session_switch_business_type", &Args { business_type }).await
}

pub async fn session_navbar_express(
    business_type: BusinessType,
) -> Result<NavbarExpressInfo, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
    }
    invoke_cmd("session_navbar_express", &Args { business_type }).await
}

// ============================================================================
// 2. Question Bank
// ============================================================================

pub async fn qb_lobby(business_type: BusinessType) -> Result<QuestionBankLobby, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
    }
    invoke_cmd("qb_lobby", &Args { business_type }).await
}

pub async fn qb_catalog_tree(
    business_type: BusinessType,
    subject_id: String,
    parent_id: Option<String>,
    mode: CatalogMode,
) -> Result<Vec<CatalogNode>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
        subject_id: String,
        parent_id: Option<String>,
        mode: CatalogMode,
    }
    invoke_cmd(
        "qb_catalog_tree",
        &Args {
            business_type,
            subject_id,
            parent_id,
            mode,
        },
    )
    .await
}

pub async fn qb_past_exams(
    business_type: BusinessType,
    is_subjective: bool,
) -> Result<Vec<PastExamYearGroup>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
        is_subjective: bool,
    }
    invoke_cmd(
        "qb_past_exams",
        &Args {
            business_type,
            is_subjective,
        },
    )
    .await
}

pub async fn qb_selected_cases(
    mode: SelectedCaseMode,
    parent_id: Option<String>,
) -> Result<Vec<SelectedCaseCatalogItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        mode: SelectedCaseMode,
        parent_id: Option<String>,
    }
    invoke_cmd("qb_selected_cases", &Args { mode, parent_id }).await
}

pub async fn qb_smart_volume_filters(
    business_type: BusinessType,
) -> Result<SmartVolumeFilterOptions, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
    }
    invoke_cmd("qb_smart_volume_filters", &Args { business_type }).await
}

pub async fn qb_smart_volumes(
    business_type: BusinessType,
) -> Result<Vec<SmartVolumeCatalogItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
    }
    invoke_cmd("qb_smart_volumes", &Args { business_type }).await
}

pub async fn qb_generate_smart_volume(
    request: SmartVolumeRequest,
) -> Result<SmartVolumeCatalogItem, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        request: SmartVolumeRequest,
    }
    invoke_cmd("qb_generate_smart_volume", &Args { request }).await
}

pub async fn qb_search_questions(
    request: QuestionSearchRequest,
) -> Result<PageResult<QuestionSearchItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        request: QuestionSearchRequest,
    }
    invoke_cmd("qb_search_questions", &Args { request }).await
}

pub async fn qb_clear_records(request: ClearRecordRequest) -> Result<(), ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        request: ClearRecordRequest,
    }
    invoke_unit("qb_clear_records", &Args { request }).await
}

// ============================================================================
// 3. Exercise & Offline Sync
// ============================================================================

pub async fn exercise_get_paper(
    business_type: BusinessType,
    paper_or_catalog_id: String,
    settings: PracticeSettings,
) -> Result<ExercisePaper, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
        paper_or_catalog_id: String,
        settings: PracticeSettings,
    }
    invoke_cmd(
        "exercise_get_paper",
        &Args {
            business_type,
            paper_or_catalog_id,
            settings,
        },
    )
    .await
}

pub async fn exercise_save_answer(
    request: SaveAnswerRequest,
) -> Result<SyncQueueSummary, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        request: SaveAnswerRequest,
    }
    invoke_cmd("exercise_save_answer", &Args { request }).await
}

pub async fn exercise_submit_paper(
    request: SubmitPracticeRequest,
) -> Result<PracticeReport, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        request: SubmitPracticeRequest,
    }
    invoke_cmd("exercise_submit_paper", &Args { request }).await
}

pub async fn exercise_get_report(record_id: String) -> Result<PracticeReport, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        record_id: String,
    }
    invoke_cmd("exercise_get_report", &Args { record_id }).await
}

pub async fn exercise_ai_score(
    request: AiSubjectiveScoreRequest,
) -> Result<AiSubjectiveScoreResult, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        request: AiSubjectiveScoreRequest,
    }
    invoke_cmd("exercise_ai_score", &Args { request }).await
}

pub async fn sync_get_summary() -> Result<SyncQueueSummary, ApiErrorDto> {
    invoke_cmd("sync_get_summary", &EmptyArgs {}).await
}

pub async fn sync_list_pending() -> Result<Vec<OfflineDraftItem>, ApiErrorDto> {
    invoke_cmd("sync_list_pending", &EmptyArgs {}).await
}

pub async fn sync_flush_now() -> Result<SyncQueueSummary, ApiErrorDto> {
    invoke_cmd("sync_flush_now", &EmptyArgs {}).await
}

// ============================================================================
// 4. Personal Bank & Export
// ============================================================================

pub async fn pb_stats(business_type: BusinessType) -> Result<PersonalBankStats, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
    }
    invoke_cmd("pb_stats", &Args { business_type }).await
}

pub async fn pb_list_by_knowledge(
    business_type: BusinessType,
    section: PersonalBankSection,
    mode: PersonalBankGroupMode,
) -> Result<Vec<PersonalBankGroupNode>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
        section: PersonalBankSection,
        mode: PersonalBankGroupMode,
    }
    invoke_cmd(
        "pb_list_by_knowledge",
        &Args {
            business_type,
            section,
            mode,
        },
    )
    .await
}

pub async fn pb_detail_by_knowledge(
    business_type: BusinessType,
    section: PersonalBankSection,
    group_id: String,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<QuestionItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
        section: PersonalBankSection,
        group_id: String,
        page_num: u32,
        page_size: u32,
    }
    invoke_cmd(
        "pb_detail_by_knowledge",
        &Args {
            business_type,
            section,
            group_id,
            page_num,
            page_size,
        },
    )
    .await
}

pub async fn pb_set_wrong_removal_rule(
    business_type: BusinessType,
    rule: WrongRemovalRule,
) -> Result<(), ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
        rule: WrongRemovalRule,
    }
    invoke_unit(
        "pb_set_wrong_removal_rule",
        &Args {
            business_type,
            rule,
        },
    )
    .await
}

pub async fn pb_toggle_favorite(question_id: String, favorited: bool) -> Result<(), ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        question_id: String,
        favorited: bool,
    }
    invoke_unit(
        "pb_toggle_favorite",
        &Args {
            question_id,
            favorited,
        },
    )
    .await
}

pub async fn pb_save_note(request: SaveQuestionNoteRequest) -> Result<QuestionNote, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        request: SaveQuestionNoteRequest,
    }
    invoke_cmd("pb_save_note", &Args { request }).await
}

pub async fn pb_practice_history(
    business_type: BusinessType,
    tab: PracticeHistoryTab,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<PracticeHistoryItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
        tab: PracticeHistoryTab,
        page_num: u32,
        page_size: u32,
    }
    invoke_cmd(
        "pb_practice_history",
        &Args {
            business_type,
            tab,
            page_num,
            page_size,
        },
    )
    .await
}

pub async fn pb_teacher_video_sign(
    request: TeacherVideoSignRequest,
) -> Result<TeacherVideoSignInfo, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        request: TeacherVideoSignRequest,
    }
    invoke_cmd("pb_teacher_video_sign", &Args { request }).await
}

pub async fn pb_export_notes_or_wrong(
    request: ExportQuestionsRequest,
) -> Result<ExportQuestionsResult, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        request: ExportQuestionsRequest,
    }
    invoke_cmd("pb_export_notes_or_wrong", &Args { request }).await
}

// ============================================================================
// 5. Laws & Recite
// ============================================================================

pub async fn law_check_version() -> Result<LawVersionInfo, ApiErrorDto> {
    invoke_cmd("law_check_version", &EmptyArgs {}).await
}

pub async fn law_sync_statutes() -> Result<LawVersionInfo, ApiErrorDto> {
    invoke_cmd("law_sync_statutes", &EmptyArgs {}).await
}

pub async fn law_search_offline(query: LawSearchQuery) -> Result<Vec<LawSearchHit>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        query: LawSearchQuery,
    }
    invoke_cmd("law_search_offline", &Args { query }).await
}

pub async fn law_recite_stats() -> Result<ReciteGraspStats, ApiErrorDto> {
    invoke_cmd("law_recite_stats", &EmptyArgs {}).await
}

pub async fn law_recite_cards(
    subject_id: Option<String>,
) -> Result<Vec<ReciteCardItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        subject_id: Option<String>,
    }
    invoke_cmd("law_recite_cards", &Args { subject_id }).await
}

pub async fn law_mark_recite_card(
    request: UpdateReciteCardStatusRequest,
) -> Result<(), ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        request: UpdateReciteCardStatusRequest,
    }
    invoke_unit("law_mark_recite_card", &Args { request }).await
}

// ============================================================================
// 6. Courses
// ============================================================================

pub async fn course_my_list(
    business_type: BusinessType,
    tab: CourseFilterTab,
    product_type_id: Option<String>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<CourseSummary>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
        tab: CourseFilterTab,
        product_type_id: Option<String>,
        page_num: u32,
        page_size: u32,
    }
    invoke_cmd(
        "course_my_list",
        &Args {
            business_type,
            tab,
            product_type_id,
            page_num,
            page_size,
        },
    )
    .await
}

pub async fn course_open_list(
    query: OpenCourseQuery,
) -> Result<PageResult<CourseSummary>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        query: OpenCourseQuery,
    }
    invoke_cmd("course_open_list", &Args { query }).await
}

pub async fn course_package_detail(package_id: String) -> Result<CoursePackageDetail, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        package_id: String,
    }
    invoke_cmd("course_package_detail", &Args { package_id }).await
}

pub async fn course_main_videos(
    package_id: String,
    parent_id: Option<String>,
) -> Result<Vec<CourseChapterNode>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        package_id: String,
        parent_id: Option<String>,
    }
    invoke_cmd(
        "course_main_videos",
        &Args {
            package_id,
            parent_id,
        },
    )
    .await
}

pub async fn course_sub_videos(
    package_id: String,
    lesson_id: String,
) -> Result<Vec<CourseLessonNode>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        package_id: String,
        lesson_id: String,
    }
    invoke_cmd(
        "course_sub_videos",
        &Args {
            package_id,
            lesson_id,
        },
    )
    .await
}

pub async fn course_lesson_play_info(
    lesson_id: String,
    product_id: Option<String>,
    sku_id: Option<String>,
    is_sub_video: bool,
) -> Result<LessonPlayInfo, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        lesson_id: String,
        product_id: Option<String>,
        sku_id: Option<String>,
        is_sub_video: bool,
    }
    invoke_cmd(
        "course_lesson_play_info",
        &Args {
            lesson_id,
            product_id,
            sku_id,
            is_sub_video,
        },
    )
    .await
}

pub async fn course_lesson_wares(lesson_id: String) -> Result<Vec<LessonWareItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        lesson_id: String,
    }
    invoke_cmd("course_lesson_wares", &Args { lesson_id }).await
}

pub async fn course_cache_ware_pdf(ware: LessonWareItem) -> Result<LessonWareItem, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        ware: LessonWareItem,
    }
    invoke_cmd("course_cache_ware_pdf", &Args { ware }).await
}

pub async fn course_ai_summary(file_id: String) -> Result<AiVideoSummary, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        file_id: String,
    }
    invoke_cmd("course_ai_summary", &Args { file_id }).await
}

pub async fn course_after_class_exercises(
    lesson_id: String,
) -> Result<Vec<AfterClassExerciseItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        lesson_id: String,
    }
    invoke_cmd("course_after_class_exercises", &Args { lesson_id }).await
}

pub async fn course_get_note(
    course_id: String,
    lesson_id: String,
    spec_id: Option<String>,
) -> Result<Option<CourseNoteItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        course_id: String,
        lesson_id: String,
        spec_id: Option<String>,
    }
    invoke_cmd(
        "course_get_note",
        &Args {
            course_id,
            lesson_id,
            spec_id,
        },
    )
    .await
}

pub async fn course_save_note(
    request: SaveCourseNoteRequest,
) -> Result<CourseNoteItem, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        request: SaveCourseNoteRequest,
    }
    invoke_cmd("course_save_note", &Args { request }).await
}

pub async fn course_list_notes(
    course_id: Option<String>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<CourseNoteItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        course_id: Option<String>,
        page_num: u32,
        page_size: u32,
    }
    invoke_cmd(
        "course_list_notes",
        &Args {
            course_id,
            page_num,
            page_size,
        },
    )
    .await
}

pub async fn course_play_rank(
    course_id: String,
    spec_id: Option<String>,
    period: RankPeriod,
) -> Result<CourseDurationRankBoard, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        course_id: String,
        spec_id: Option<String>,
        period: RankPeriod,
    }
    invoke_cmd(
        "course_play_rank",
        &Args {
            course_id,
            spec_id,
            period,
        },
    )
    .await
}

// ============================================================================
// 7. Study Center
// ============================================================================

pub async fn study_today_tasks(date: Option<String>) -> Result<Vec<TodayTaskItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        date: Option<String>,
    }
    invoke_cmd("study_today_tasks", &Args { date }).await
}

pub async fn study_task_calendar(year_month: String) -> Result<Vec<TaskCalendarDay>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        year_month: String,
    }
    invoke_cmd("study_task_calendar", &Args { year_month }).await
}

pub async fn study_schedule_week(anchor_date: String) -> Result<Vec<ScheduleDayCard>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        anchor_date: String,
    }
    invoke_cmd("study_schedule_week", &Args { anchor_date }).await
}

pub async fn study_schedule_month(
    anchor_date: String,
) -> Result<Vec<ScheduleDayCard>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        anchor_date: String,
    }
    invoke_cmd("study_schedule_month", &Args { anchor_date }).await
}

pub async fn study_schedule_cards(date: String) -> Result<ScheduleDayCard, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        date: String,
    }
    invoke_cmd("study_schedule_cards", &Args { date }).await
}

pub async fn study_watch_history(
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<WatchHistoryItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        page_num: u32,
        page_size: u32,
    }
    invoke_cmd(
        "study_watch_history",
        &Args {
            page_num,
            page_size,
        },
    )
    .await
}

pub async fn study_get_diagnostics(
    business_type: BusinessType,
) -> Result<StudyPlanSummary, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
    }
    invoke_cmd("study_get_diagnostics", &Args { business_type }).await
}

pub async fn study_diagnostic_questions(
    business_type: BusinessType,
) -> Result<Vec<DiagnosticQuestion>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
    }
    invoke_cmd("study_diagnostic_questions", &Args { business_type }).await
}

pub async fn study_submit_diagnostics(
    business_type: BusinessType,
    answers: Vec<DiagnosticAnswerInput>,
) -> Result<StudyPlanSummary, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
        answers: Vec<DiagnosticAnswerInput>,
    }
    invoke_cmd(
        "study_submit_diagnostics",
        &Args {
            business_type,
            answers,
        },
    )
    .await
}

pub async fn study_qa_list(
    tab: QaTab,
    subject_id: Option<String>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<QaItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        tab: QaTab,
        subject_id: Option<String>,
        page_num: u32,
        page_size: u32,
    }
    invoke_cmd(
        "study_qa_list",
        &Args {
            tab,
            subject_id,
            page_num,
            page_size,
        },
    )
    .await
}

pub async fn study_qa_collect_list(
    business_type: BusinessType,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<QaItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
        page_num: u32,
        page_size: u32,
    }
    invoke_cmd(
        "study_qa_collect_list",
        &Args {
            business_type,
            page_num,
            page_size,
        },
    )
    .await
}

pub async fn study_qa_unread() -> Result<QaUnreadStatus, ApiErrorDto> {
    invoke_cmd("study_qa_unread", &EmptyArgs {}).await
}

pub async fn study_qa_subjects() -> Result<Vec<QaSubjectFilter>, ApiErrorDto> {
    invoke_cmd("study_qa_subjects", &EmptyArgs {}).await
}

pub async fn study_qa_ask(request: QaAskRequest) -> Result<QaItem, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        request: QaAskRequest,
    }
    invoke_cmd("study_qa_ask", &Args { request }).await
}

pub async fn study_notices_list(
    group_id: Option<String>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<NoticeItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        group_id: Option<String>,
        page_num: u32,
        page_size: u32,
    }
    invoke_cmd(
        "study_notices_list",
        &Args {
            group_id,
            page_num,
            page_size,
        },
    )
    .await
}

pub async fn study_notices_mark_all_read() -> Result<(), ApiErrorDto> {
    invoke_unit("study_notices_mark_all_read", &EmptyArgs {}).await
}

// ============================================================================
// 8. Quiz, Experience & News
// ============================================================================

pub async fn quiz_list(params: QuizFilterParams) -> Result<PageResult<QuizItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        params: QuizFilterParams,
    }
    invoke_cmd("quiz_list", &Args { params }).await
}

pub async fn quiz_sku_list(business_type: BusinessType) -> Result<Vec<QuizSkuOption>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
    }
    invoke_cmd("quiz_sku_list", &Args { business_type }).await
}

pub async fn exp_category_tabs() -> Result<Vec<ExperienceCategoryTab>, ApiErrorDto> {
    invoke_cmd("exp_category_tabs", &EmptyArgs {}).await
}

pub async fn exp_list(
    category_id: Option<String>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<ExperiencePostSummary>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        category_id: Option<String>,
        page_num: u32,
        page_size: u32,
    }
    invoke_cmd(
        "exp_list",
        &Args {
            category_id,
            page_num,
            page_size,
        },
    )
    .await
}

pub async fn exp_detail(post_id: String) -> Result<ExperiencePostDetail, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        post_id: String,
    }
    invoke_cmd("exp_detail", &Args { post_id }).await
}

pub async fn exp_like(post_id: String, liked: bool) -> Result<(), ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        post_id: String,
        liked: bool,
    }
    invoke_unit("exp_like", &Args { post_id, liked }).await
}

pub async fn news_categories(
    business_type: BusinessType,
) -> Result<Vec<NewsCategory>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
    }
    invoke_cmd("news_categories", &Args { business_type }).await
}

pub async fn news_list(
    business_type: BusinessType,
    category_id: Option<String>,
    tag: Option<String>,
    page_num: u32,
    page_size: u32,
) -> Result<PageResult<NewsSummary>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
        category_id: Option<String>,
        tag: Option<String>,
        page_num: u32,
        page_size: u32,
    }
    invoke_cmd(
        "news_list",
        &Args {
            business_type,
            category_id,
            tag,
            page_num,
            page_size,
        },
    )
    .await
}

pub async fn news_detail(news_id: String) -> Result<NewsDetail, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        news_id: String,
    }
    invoke_cmd("news_detail", &Args { news_id }).await
}

pub async fn news_hot(business_type: BusinessType) -> Result<Vec<NewsSummary>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
    }
    invoke_cmd("news_hot", &Args { business_type }).await
}

pub async fn news_hot_tags(business_type: BusinessType) -> Result<Vec<HotTagItem>, ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        business_type: BusinessType,
    }
    invoke_cmd("news_hot_tags", &Args { business_type }).await
}

// ============================================================================
// 9. Local Preferences & Cache
// ============================================================================

pub async fn prefs_get() -> Result<ClientPreferences, ApiErrorDto> {
    invoke_cmd("prefs_get", &EmptyArgs {}).await
}

pub async fn prefs_save(prefs: ClientPreferences) -> Result<(), ApiErrorDto> {
    #[derive(Serialize)]
    struct Args {
        prefs: ClientPreferences,
    }
    invoke_unit("prefs_save", &Args { prefs }).await
}

pub async fn cache_get_stats() -> Result<CacheStats, ApiErrorDto> {
    invoke_cmd("cache_get_stats", &EmptyArgs {}).await
}

pub async fn cache_clear() -> Result<CacheStats, ApiErrorDto> {
    invoke_cmd("cache_clear", &EmptyArgs {}).await
}
