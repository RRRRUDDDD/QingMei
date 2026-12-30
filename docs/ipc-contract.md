# QingMei（青梅）— Service, FFI & IPC Contract (`qingmei-service` / `qingmei-ffi` / `src-tauri`)

> **Project**: **QingMei（青梅）** — 竹马第三方真原生多端（Windows + Android）去商城纯净学习客户端（[`https://github.com/RRRRUDDDD/QingMei`](https://github.com/RRRRUDDDD/QingMei)）
>
> **Architecture**:
> - **Primary Client (`apps/qingmei-flutter`)**: Invokes all 86 methods asynchronously via a dedicated Dart worker `Isolate` calling the C-ABI library `crates/qingmei-ffi` (`qingmei_ffi.dll` on Windows, `libqingmei_ffi.so` on Android), backed by `crates/qingmei-service`.
> - **Legacy Tauri Client (`apps/qingmei-app`)**: Exposes the exact same 86 methods over Tauri v2 `#[tauri::command(rename_all = "snake_case")]`.
>
> **C-ABI Exports (`crates/qingmei-ffi`)**:
> 1. `qingmei_ffi_init(app_data_dir: *const c_char) -> *mut c_char` — initializes SQLite (`qingmei.db`, auto-migrating legacy `zhuma.db`), encrypted session store, HTTP client, and 30s background offline sync loop.
> 2. `qingmei_ffi_invoke(method: *const c_char, params_json: *const c_char) -> *mut c_char` — dispatches any of the 86 methods below and returns `{"ok":true,"data":...}` or `{"ok":false,"error":ApiErrorDto}`.
> 3. `qingmei_ffi_take_sync_event() -> *mut c_char` — pops the oldest queued `SyncQueueSummary` JSON event (or returns `NULL` when idle).
> 4. `qingmei_ffi_free_string(ptr: *mut c_char)` — releases heap strings returned by the above functions.
>
> **Conventions**:
> 1. Top-level parameter JSON keys for every method are `snake_case` (matching `qingmei-service::dispatch_json` and `#[tauri::command(rename_all = "snake_case")]` **1-to-1**).
> 2. Every method returns `Result<T, ApiErrorDto>` where `T` and `ApiErrorDto` live in `qingmei-shared` (`#[serde(rename_all = "camelCase")]`). `ClientPreferences` includes `uiThemeMode` (`system` | `light` | `dark`) and `sidebarCollapsed` (`bool`) with `#[serde(default)]` backward compatibility.
> 3. Zero mall/store/cart/orders/coupons/VIP/Meiqia/Baidu/Sentry commands exist in this contract.

---

## 1. Auth & Session

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `auth_status` | `{}` | `AuthSessionInfo` |
| `auth_fetch_qr` | `{}` | `QrCodePayload` |
| `auth_poll_qr` | `{ qr_key: String }` | `QrLoginPollResult` |
| `auth_send_sms` | `{ mobile: String, captcha_verify_param: Option<String> }` | `SmsLoginResult` |
| `auth_login_sms` | `{ mobile: String, sms_code: String }` | `SmsLoginResult` |
| `auth_logout` | `{}` | `()` |
| `session_get_business_types` | `{}` | `Vec<BusinessType>` _(first = active)_ |
| `session_switch_business_type` | `{ business_type: BusinessType }` | `()` |
| `session_navbar_express` | `{ business_type: BusinessType }` | `NavbarExpressInfo` |

> **Auth Notes**:
> - `auth_status` preserves cached local credentials on transient non-`SessionExpired` probe errors (offline / upstream hiccup tolerance) and clears the session on `30007`/`30008`.
> - `auth_poll_qr` and `auth_login_sms` hydrate both user profile (`getSimpleUserByTokenV2`) and active `BusinessType` (`selectBusinessV2`) upon login; `auth_send_sms` normalizes Mainland China phone inputs and distinguishes Aliyun Captcha 2.0 challenges (`RISK_CONTROL_REQUIRED` / `riskControlRequired: true`) from SMS rate-limit errors.

## 2. Question Bank

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `qb_lobby` | `{ business_type: BusinessType }` | `QuestionBankLobby` |
| `qb_catalog_tree` | `{ business_type: BusinessType, subject_id: String, parent_id: Option<String>, mode: CatalogMode }` | `Vec<CatalogNode>` |
| `qb_past_exams` | `{ business_type: BusinessType, is_subjective: bool }` | `Vec<PastExamYearGroup>` |
| `qb_selected_cases` | `{ mode: SelectedCaseMode, parent_id: Option<String> }` | `Vec<SelectedCaseCatalogItem>` |
| `qb_smart_volume_filters` | `{ business_type: BusinessType }` | `SmartVolumeFilterOptions` |
| `qb_smart_volumes` | `{ business_type: BusinessType }` | `Vec<SmartVolumeCatalogItem>` |
| `qb_generate_smart_volume` | `{ request: SmartVolumeRequest }` | `SmartVolumeCatalogItem` |
| `qb_search_questions` | `{ request: QuestionSearchRequest }` | `PageResult<QuestionSearchItem>` |
| `qb_clear_records` | `{ request: ClearRecordRequest }` | `()` |

## 3. Exercise & Offline Sync

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `exercise_get_paper` | `{ business_type: BusinessType, paper_or_catalog_id: String, settings: PracticeSettings }` | `ExercisePaper` |
| `exercise_save_answer` | `{ request: SaveAnswerRequest }` | `SyncQueueSummary` |
| `exercise_submit_paper` | `{ request: SubmitPracticeRequest }` | `PracticeReport` |
| `exercise_get_report` | `{ record_id: String }` | `PracticeReport` |
| `exercise_ai_score` | `{ request: AiSubjectiveScoreRequest }` | `AiSubjectiveScoreResult` |
| `sync_get_summary` | `{}` | `SyncQueueSummary` |
| `sync_list_pending` | `{}` | `Vec<OfflineDraftItem>` |
| `sync_flush_now` | `{}` | `SyncQueueSummary` |

## 4. Personal Bank & Export

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `pb_stats` | `{ business_type: BusinessType }` | `PersonalBankStats` |
| `pb_list_by_knowledge` | `{ business_type: BusinessType, section: PersonalBankSection, mode: PersonalBankGroupMode }` | `Vec<PersonalBankGroupNode>` |
| `pb_detail_by_knowledge` | `{ business_type: BusinessType, section: PersonalBankSection, group_id: String, page_num: u32, page_size: u32 }` | `PageResult<QuestionItem>` |
| `pb_set_wrong_removal_rule` | `{ business_type: BusinessType, rule: WrongRemovalRule }` | `()` |
| `pb_toggle_favorite` | `{ question_id: String, favorited: bool }` | `()` |
| `pb_save_note` | `{ request: SaveQuestionNoteRequest }` | `QuestionNote` |
| `pb_practice_history` | `{ business_type: BusinessType, tab: PracticeHistoryTab, page_num: u32, page_size: u32 }` | `PageResult<PracticeHistoryItem>` |
| `pb_teacher_video_sign` | `{ request: TeacherVideoSignRequest }` | `TeacherVideoSignInfo` |
| `pb_export_notes_or_wrong` | `{ request: ExportQuestionsRequest }` | `ExportQuestionsResult` |

## 5. Electronic Laws & Recite Cards

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `law_check_version` | `{}` | `LawVersionInfo` |
| `law_sync_statutes` | `{}` | `LawVersionInfo` |
| `law_search_offline` | `{ query: LawSearchQuery }` | `Vec<LawSearchHit>` |
| `law_recite_stats` | `{}` | `ReciteGraspStats` |
| `law_recite_cards` | `{ subject_id: Option<String> }` | `Vec<ReciteCardItem>` |
| `law_mark_recite_card` | `{ request: UpdateReciteCardStatusRequest }` | `()` |

## 6. Courses & Playback

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `course_my_list` | `{ business_type: BusinessType, tab: CourseFilterTab, product_type_id: Option<String>, page_num: u32, page_size: u32 }` | `PageResult<CourseSummary>` |
| `course_open_list` | `{ query: OpenCourseQuery }` | `PageResult<CourseSummary>` |
| `course_package_detail` | `{ package_id: String }` | `CoursePackageDetail` |
| `course_main_videos` | `{ package_id: String, parent_id: Option<String> }` | `Vec<CourseChapterNode>` |
| `course_sub_videos` | `{ package_id: String, lesson_id: String }` | `Vec<CourseLessonNode>` |
| `course_lesson_play_info` | `{ lesson_id: String, product_id: Option<String>, sku_id: Option<String>, is_sub_video: bool }` | `LessonPlayInfo` |
| `course_lesson_wares` | `{ lesson_id: String }` | `Vec<LessonWareItem>` |
| `course_cache_ware_pdf` | `{ ware: LessonWareItem }` | `LessonWareItem` |
| `course_ai_summary` | `{ file_id: String }` | `AiVideoSummary` |
| `course_after_class_exercises` | `{ lesson_id: String }` | `Vec<AfterClassExerciseItem>` |
| `course_get_note` | `{ course_id: String, lesson_id: String, spec_id: Option<String> }` | `Option<CourseNoteItem>` |
| `course_save_note` | `{ request: SaveCourseNoteRequest }` | `CourseNoteItem` |
| `course_list_notes` | `{ course_id: Option<String>, page_num: u32, page_size: u32 }` | `PageResult<CourseNoteItem>` |
| `course_play_rank` | `{ course_id: String, spec_id: Option<String>, period: RankPeriod }` | `CourseDurationRankBoard` |

## 7. Study Center

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `study_today_tasks` | `{ date: Option<String> }` | `Vec<TodayTaskItem>` |
| `study_task_calendar` | `{ year_month: String }` | `Vec<TaskCalendarDay>` |
| `study_schedule_week` | `{ anchor_date: String }` | `Vec<ScheduleDayCard>` |
| `study_schedule_month` | `{ anchor_date: String }` | `Vec<ScheduleDayCard>` |
| `study_schedule_cards` | `{ date: String }` | `ScheduleDayCard` |
| `study_watch_history` | `{ page_num: u32, page_size: u32 }` | `PageResult<WatchHistoryItem>` |
| `study_get_diagnostics` | `{ business_type: BusinessType }` | `StudyPlanSummary` |
| `study_diagnostic_questions` | `{ business_type: BusinessType }` | `Vec<DiagnosticQuestion>` |
| `study_submit_diagnostics` | `{ business_type: BusinessType, answers: Vec<DiagnosticAnswerInput> }` | `StudyPlanSummary` |
| `study_qa_list` | `{ tab: QaTab, subject_id: Option<String>, page_num: u32, page_size: u32 }` | `PageResult<QaItem>` |
| `study_qa_collect_list` | `{ business_type: BusinessType, page_num: u32, page_size: u32 }` | `PageResult<QaItem>` |
| `study_qa_unread` | `{}` | `QaUnreadStatus` |
| `study_qa_subjects` | `{}` | `Vec<QaSubjectFilter>` |
| `study_qa_ask` | `{ request: QaAskRequest }` | `QaItem` |
| `study_notices_list` | `{ group_id: Option<String>, page_num: u32, page_size: u32 }` | `PageResult<NoticeItem>` |
| `study_notices_mark_all_read` | `{}` | `()` |

## 8. Learning Effect Quiz, Experience Posts & News

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `quiz_list` | `{ params: QuizFilterParams }` | `PageResult<QuizItem>` |
| `quiz_sku_list` | `{ business_type: BusinessType }` | `Vec<QuizSkuOption>` |
| `exp_category_tabs` | `{}` | `Vec<ExperienceCategoryTab>` |
| `exp_list` | `{ category_id: Option<String>, page_num: u32, page_size: u32 }` | `PageResult<ExperiencePostSummary>` |
| `exp_detail` | `{ post_id: String }` | `ExperiencePostDetail` |
| `exp_like` | `{ post_id: String, liked: bool }` | `()` |
| `news_categories` | `{ business_type: BusinessType }` | `Vec<NewsCategory>` |
| `news_list` | `{ business_type: BusinessType, category_id: Option<String>, tag: Option<String>, page_num: u32, page_size: u32 }` | `PageResult<NewsSummary>` |
| `news_detail` | `{ news_id: String }` | `NewsDetail` |
| `news_hot` | `{ business_type: BusinessType }` | `Vec<NewsSummary>` |
| `news_hot_tags` | `{ business_type: BusinessType }` | `Vec<HotTagItem>` |

## 9. Local Preferences & Offline Cache

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `prefs_get` | `{}` | `ClientPreferences` |
| `prefs_save` | `{ prefs: ClientPreferences }` | `()` |
| `cache_get_stats` | `{}` | `CacheStats` |
| `cache_clear` | `{}` | `CacheStats` |

---

## 10. Stage 2 File Ownership Matrix (`apps/qingmei-app/ui`)

- **Frozen Contract Files** (do NOT conflict): `Cargo.toml`, `Trunk.toml`, `index.html`, `src/main.rs`, `src/state.rs`, `src/ipc.rs`, `src/components/mod.rs`, `src/pages/mod.rs`.
- **Worker C (Question / CBT / Laws / Personal Bank / Shell)**: `styles/app.css`, `src/app.rs`, `src/components/common/**`, `src/pages/question/**`.
- **Worker D (Courses / TCPlayer / Study Center / Quiz / Experience / News)**: `styles/courses.css`, `public/tcplayer-bridge.js`, `src/components/tcplayer.rs`, `src/pages/course/**`.
