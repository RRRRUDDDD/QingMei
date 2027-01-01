# QingMei（青梅）— Service, FFI & IPC Contract (`qingmei-service` / `qingmei-ffi` / `src-tauri`)

> **Project**: **QingMei（青梅）** — 竹马第三方真原生多端（Windows + Android）去商城纯净学习客户端（[`https://github.com/RRRRUDDDD/QingMei`](https://github.com/RRRRUDDDD/QingMei)）
>
> **Architecture**:
> - **Primary Client (`apps/qingmei-flutter`)**: Invokes all **125** methods asynchronously via a dedicated Dart worker `Isolate` calling the C-ABI library `crates/qingmei-ffi` (`qingmei_ffi.dll` on Windows, `libqingmei_ffi.so` on Android), backed by `crates/qingmei-service`.
> - **Legacy Tauri Client (`apps/qingmei-app`)**: Frozen at the legacy 86-method Tauri v2 `#[tauri::command(rename_all = "snake_case")]` command set (new methods & optional parameters added to `qingmei-service` use `#[serde(default)]` and are not backported to `src-tauri`).
>
> **C-ABI Exports (`crates/qingmei-ffi`)**:
> 1. `qingmei_ffi_init(app_data_dir: *const c_char) -> *mut c_char` — initializes SQLite (`qingmei.db`, auto-migrating legacy `zhuma.db`), encrypted session store, HTTP client, and 30s background offline sync loop.
> 2. `qingmei_ffi_invoke(method: *const c_char, params_json: *const c_char) -> *mut c_char` — dispatches any of the **125** methods below and returns `{"ok":true,"data":...}` or `{"ok":false,"error":ApiErrorDto}`.
> 3. `qingmei_ffi_take_sync_event() -> *mut c_char` — pops the oldest queued `SyncQueueSummary` JSON event (or returns `NULL` when idle).
> 4. `qingmei_ffi_free_string(ptr: *mut c_char)` — releases heap strings returned by the above functions.
>
> **Conventions**:
> 1. Top-level parameter JSON keys for every method are `snake_case` (matching `qingmei-service::dispatch_json` and `#[tauri::command(rename_all = "snake_case")]`). Optional parameters added on `qingmei-service` use `#[serde(default)]` for backward compatibility.
> 2. Every method returns `Result<T, ApiErrorDto>` where `T` and `ApiErrorDto` live in `qingmei-shared` (`#[serde(rename_all = "camelCase")]`). User-facing `ApiErrorDto.message` strings (network/timeout/HTTP/sync/ware-download) are localized in concise Chinese. `ClientPreferences` includes `uiThemeMode` (`system` | `light` | `dark`) and `sidebarCollapsed` (`bool`) with `#[serde(default)]` backward compatibility.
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
| `qb_catalog_tree` | `{ business_type: BusinessType, subject_id: String, parent_id: Option<String>, mode: CatalogMode, is_subjective?: bool }` | `Vec<CatalogNode>` |
| `qb_past_exams` | `{ business_type: BusinessType, is_subjective: bool }` | `Vec<PastExamYearGroup>` |
| `qb_selected_cases` | `{ mode: SelectedCaseMode, parent_id: Option<String> }` | `Vec<SelectedCaseCatalogItem>` |
| `qb_smart_volume_filters` | `{ business_type: BusinessType }` | `SmartVolumeFilterOptions` |
| `qb_smart_volumes` | `{ business_type: BusinessType }` | `Vec<SmartVolumeCatalogItem>` |
| `qb_generate_smart_volume` | `{ request: SmartVolumeRequest }` | `SmartVolumeCatalogItem` |
| `qb_generate_smart_volume_paper` | `{ request: SmartVolumeRequest }` | `ExercisePaper` |
| `qb_search_questions` | `{ request: QuestionSearchRequest }` | `PageResult<QuestionSearchItem>` |
| `qb_clear_records` | `{ request: ClearRecordRequest, clean_up_type?: Option<String>, question_type_id?: Option<String>, after_class_exercises_ids?: Vec<String> }` | `()` |
| `qb_report_overview` | `{ business_type: BusinessType, period?: DataReportPeriod }` | `DataReportOverview` |
| `qb_report_chapters` | `{ business_type: BusinessType, question_type_id: String, parent_id?: String, period?: DataReportPeriod, search_type?: u8 }` | `Vec<DataReportChapterItem>` |
| `qb_report_chapter_detail` | `{ business_type: BusinessType, catalog_id: String, question_type_id?: Option<String>, period?: DataReportPeriod }` | `DataReportChapterDetail` |

> **Question Bank DTO Notes**: `CatalogNode`, `SelectedCaseCatalogItem`, and `PastExamPaperItem` carry optional `questionTypeId` so downstream `exercise_get_paper` calls preserve the exact question bank tree context.

## 3. Exercise & Offline Sync

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `exercise_get_paper` | `{ business_type: BusinessType, paper_or_catalog_id: String, settings: PracticeSettings, prefer_cache?: bool }` | `ExercisePaper` |
| `exercise_get_question_list` | `{ answer_id: String, question_ids: Vec<String> }` | `Vec<QuestionItem>` |
| `exercise_save_answer` | `{ request: SaveAnswerRequest }` | `SyncQueueSummary` |
| `exercise_submit_paper` | `{ request: SubmitPracticeRequest }` | `PracticeReport` |
| `exercise_get_report` | `{ record_id: String }` | `PracticeReport` |
| `exercise_ai_score` | `{ request: AiSubjectiveScoreRequest }` | `AiSubjectiveScoreResult` |
| `sync_get_summary` | `{}` | `SyncQueueSummary` |
| `sync_list_pending` | `{}` | `Vec<OfflineDraftItem>` |
| `sync_flush_now` | `{}` | `SyncQueueSummary` |

> **Exercise Notes**:
> - `PracticeSettings` supports optional `kindId`, `code`, `questionTypeId`, and `singleQuestionMode` (when `true`, loads a single-question paper directly via `/api/question/bank/selectQuestionByIds`, e.g. from search results).
> - `AiSubjectiveScoreRequest` accepts optional `paperId` and `recordId` to run the full async grading pipeline (`answerV2` with `executeAiScore: 1` -> `aiSemanticScoreStatus` polling -> `answerResule`).

## 4. Personal Bank & Export

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `pb_stats` | `{ business_type: BusinessType, is_subjective?: bool }` | `PersonalBankStats` |
| `pb_list_by_knowledge` | `{ business_type: BusinessType, section: PersonalBankSection, mode: PersonalBankGroupMode, is_subjective?: bool }` | `Vec<PersonalBankGroupNode>` |
| `pb_detail_by_knowledge` | `{ business_type: BusinessType, section: PersonalBankSection, mode?: PersonalBankGroupMode, group_id: String, question_type_id?: Option<String>, is_subjective?: bool, page_num: u32, page_size: u32 }` | `PageResult<QuestionItem>` |
| `pb_wrong_redo_paper` | `{ business_type: BusinessType, mode?: PersonalBankGroupMode, group_id: String, question_type_id?: Option<String>, is_subjective?: bool }` | `ExercisePaper` |
| `pb_delete_wrong_question` | `{ question_id: String, business_type?: Option<BusinessType>, question_type_id?: Option<String>, is_subjective?: bool }` | `()` |
| `pb_set_wrong_removal_rule` | `{ business_type: BusinessType, rule: WrongRemovalRule }` | `()` |
| `pb_toggle_favorite` | `{ question_id: String, favorited: bool, business_type?: Option<BusinessType>, question_type_id?: Option<String>, kind_id?: Option<i32> }` | `()` |
| `pb_save_note` | `{ request: SaveQuestionNoteRequest, business_type?: Option<BusinessType>, catalog_id?: Option<String>, kind_id?: Option<i32>, answer_id?: Option<String>, is_update?: bool }` | `QuestionNote` |
| `pb_practice_history` | `{ business_type: BusinessType, tab: PracticeHistoryTab, question_type_id?: Option<String>, page_num: u32, page_size: u32 }` | `PageResult<PracticeHistoryItem>` |
| `pb_teacher_video_sign` | `{ request: TeacherVideoSignRequest }` | `TeacherVideoSignInfo` |
| `pb_export_notes_or_wrong` | `{ request: ExportQuestionsRequest }` | `ExportQuestionsResult` |

## 5. Electronic Laws, Recite Cards & Suji (`kindId=3`)

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `law_check_version` | `{}` | `LawVersionInfo` |
| `law_sync_statutes` | `{}` | `LawVersionInfo` |
| `law_get_tree` | `{}` | `Vec<LawTreeNode>` |
| `law_get_articles` | `{ law_id: String, chapter_title?: Option<String>, is_leaf?: bool, law_title?: Option<String>, offset?: u32, limit?: u32 }` | `Vec<LawArticle>` |
| `law_search_offline` | `{ query: LawSearchQuery }` | `Vec<LawSearchHit>` |
| `law_recite_stats` | `{}` | `ReciteGraspStats` |
| `law_recite_subjects` | `{ business_type?: Option<BusinessType> }` | `Vec<ReciteSubjectGroup>` |
| `law_recite_cards` | `{ subject_id: Option<String> }` | `Vec<ReciteCardItem>` |
| `law_mark_recite_card` | `{ request: UpdateReciteCardStatusRequest, answer_id?: Option<String>, business_type?: Option<BusinessType> }` | `()` |
| `suji_overview` | `{ business_type: BusinessType }` | `SujiOverview` |
| `suji_children` | `{ business_type: BusinessType, parent_catalog_id: String, question_type_id: String }` | `Vec<SujiCatalogItem>` |
| `suji_question_list` | `{ business_type: BusinessType, catalog_id: String, question_type_id?: Option<String>, mine_type?: Option<String> }` | `SujiQuestionSet` |
| `suji_submit_answer` | `{ request: SujiSubmitRequest }` | `SujiCompletionStats` |
| `suji_restart_catalog` | `{ business_type: BusinessType, catalog_id: String, question_type_id: String }` | `()` |
| `suji_mine_catalog` | `{ business_type: BusinessType, mine_type: String, question_type_id?: Option<String>, parent_catalog_id?: Option<String> }` | `Vec<SujiCatalogItem>` |

> **Laws & Recite Notes**:
> - `law_check_version` backfills `totalLaws` / `totalArticles` from local SQLite (`statute_summary`) and gracefully falls back to the local summary when offline if statutes are already cached.
> - `LawSearchHit` returns both `snippetHtml` (highlighted excerpt) and `contentHtml` (full article body).
> - `law_recite_cards` transparently falls back to Fakao's `shorthandQuestionList` (`kindId=3`) deck when the active exam is Fakao or Fashuo's `kindId=4` tree has no published chapters.

## 6. Courses & Playback

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `course_my_types` | `{ business_type: BusinessType }` | `Vec<CourseProductType>` |
| `course_my_list` | `{ business_type: BusinessType, tab: CourseFilterTab, product_type_id: Option<String>, page_num: u32, page_size: u32 }` | `PageResult<CourseSummary>` |
| `course_open_filters` | `{ business_type: BusinessType }` | `OpenCourseFilterOptions` |
| `course_open_list` | `{ query: OpenCourseQuery }` | `PageResult<CourseSummary>` |
| `course_package_detail` | `{ package_id: String, sku_id?: Option<String> }` | `CoursePackageDetail` |
| `course_main_videos` | `{ package_id: String, parent_id: Option<String>, sku_id?: Option<String> }` | `Vec<CourseChapterNode>` |
| `course_sub_videos` | `{ package_id: String, lesson_id: String, sku_id?: Option<String> }` | `Vec<CourseLessonNode>` |
| `course_lesson_play_info` | `{ lesson_id: String, product_id: Option<String>, sku_id: Option<String>, is_sub_video: bool }` | `LessonPlayInfo` |
| `course_report_heartbeat` | `{ request: LessonHeartbeatRequest }` | `()` |
| `course_live_entry` | `{ serial (alias: lesson_id): String, product_id?: String, sku_id?: Option<String> }` | `LiveEntryInfo` |
| `course_lesson_wares` | `{ lesson_id: String, product_id?: Option<String>, sku_id?: Option<String> }` | `Vec<LessonWareItem>` |
| `course_cache_ware_pdf` | `{ ware: LessonWareItem }` | `LessonWareItem` |
| `course_ai_summary` | `{ file_id: String }` | `AiVideoSummary` |
| `course_after_class_exercises` | `{ lesson_id: String, product_id?: Option<String>, video_id?: Option<String>, is_sub_video?: bool }` | `Vec<AfterClassExerciseItem>` |
| `course_get_note` | `{ course_id: String, lesson_id: String, spec_id: Option<String> }` | `Option<CourseNoteItem>` |
| `course_save_note` | `{ request: SaveCourseNoteRequest }` | `CourseNoteItem` |
| `course_delete_note` | `{ note_id: String }` | `()` |
| `course_list_notes` | `{ course_id: Option<String>, spec_id?: Option<String>, page_num: u32, page_size: u32 }` | `PageResult<CourseNoteItem>` |
| `course_play_rank` | `{ course_id: String, spec_id: Option<String>, period: RankPeriod }` | `CourseDurationRankBoard` |
| `course_daily_questions` | `{ product_id: String, sku_id?: Option<String>, page_num?: u32, page_size?: u32 }` | `DailyQuestionPage` |
| `course_daily_question_detail` | `{ question_id: String, product_id?: Option<String> }` | `DailyQuestionDetail` |
| `course_daily_question_submit` | `{ request: DailyQuestionSubmitRequest }` | `()` |

> **Courses Notes**:
> - Optional parameters marked with `?` default via `#[serde(default)]` (`None` / `false`) on `qingmei-service`. When `sku_id` is omitted, `qingmei-core` resolves it via `GET /api/emall/product/detail/static`.
> - `CoursePackageDetail` includes `skuId`; `LessonWareItem` includes `productId` / `skuId`; `AfterClassExerciseItem` includes `questionTypeId` / `answerId`; `LessonPlayInfo` includes `videoMark` (`0` = main video, `1` = sub-video) with flexible numeric/string/bool deserialization.
> - `course_cache_ware_pdf` checks the local SQLite/disk cache offline-first, and on cache miss resolves watermarked download URLs via `/api/office/app/emall/getWareWithWatermarkV2` with strict `https://` + trusted CDN/OSS allowlist validation, bounded redirects, and a 100 MiB streaming size cap before caching atomically.
> - `course_get_note` forwards `spec_id` and falls back to paginated note listing (`/api/mynote/my/note/list/page`) when `/api/mynote/one` returns empty.

## 7. Study Center

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `study_today_tasks` | `{ date: Option<String>, product_id?: Option<String>, sku_id?: Option<String> }` | `Vec<TodayTaskItem>` |
| `study_task_calendar` | `{ year_month: String, product_id?: Option<String>, sku_id?: Option<String>, calendar_type?: i32 }` | `Vec<TaskCalendarDay>` |
| `study_schedule_week` | `{ anchor_date: String }` | `Vec<ScheduleDayCard>` |
| `study_schedule_month` | `{ anchor_date: String }` | `Vec<ScheduleDayCard>` |
| `study_schedule_cards` | `{ date: String }` | `ScheduleDayCard` |
| `study_watch_history` | `{ page_num: u32, page_size: u32 }` | `PageResult<WatchHistoryItem>` |
| `study_get_diagnostics` | `{ business_type: BusinessType }` | `StudyPlanSummary` |
| `study_diagnostic_questions` | `{ business_type: BusinessType }` | `Vec<DiagnosticQuestion>` |
| `study_submit_diagnostics` | `{ business_type: BusinessType, answers: Vec<DiagnosticAnswerInput> }` | `StudyPlanSummary` |
| `study_qa_list` | `{ tab: QaTab, business_type?: Option<BusinessType>, product_id?: Option<String>, sku_id?: Option<String>, subject_id: Option<String>, keyword? (alias: word): Option<String>, page_num: u32, page_size: u32 }` | `PageResult<QaItem>` |
| `study_qa_collect_list` | `{ business_type: BusinessType, page_num: u32, page_size: u32 }` | `PageResult<QaItem>` |
| `study_qa_unread` | `{}` | `QaUnreadStatus` |
| `study_qa_subjects` | `{}` | `Vec<QaSubjectFilter>` |
| `study_qa_ask` | `{ request: QaAskRequest, product_id?: Option<String>, sku_id?: Option<String>, lesson_id?: Option<String>, icon_list?: Vec<String> }` | `QaItem` |
| `study_qa_answer` | `{ request: QaAnswerRequest, sku_id?: Option<String>, icon_list?: Vec<String> }` | `()` |
| `study_qa_detail` | `{ parent_id: String, product_id?: Option<String>, sku_id?: Option<String>, page_num?: u32, page_size?: u32 }` | `QaThreadDetail` |
| `study_qa_replenish_ask` | `{ request: QaAnswerRequest, sku_id?: Option<String>, icon_list?: Vec<String> }` | `()` |
| `study_qa_unanswered_check` | `{ qa_id: String }` | `QaUnansweredCheck` |
| `study_qa_modify` | `{ request: QaModifyRequest }` | `()` |
| `study_qa_toggle_collect` | `{ qa_id: String, collected: bool }` | `()` |
| `study_qa_review_config` | `{}` | `QaReviewConfig` |
| `study_qa_submit_review` | `{ request: QaReviewSubmitRequest }` | `()` |
| `study_qa_thank_close` | `{ request: QaThankCloseRequest }` | `()` |
| `study_notice_groups` | `{}` | `Vec<NoticeGroupSummary>` |
| `study_notices_list` | `{ group_id: Option<String>, page_num: u32, page_size: u32 }` | `PageResult<NoticeItem>` |
| `study_notices_mark_all_read` | `{}` | `()` |

## 8. Learning Effect Quiz, Experience Posts & News

| Command | Parameters (`snake_case` JSON keys) | Return (`Ok(T)`) |
|---|---|---|
| `quiz_types` | `{ business_type: BusinessType }` | `Vec<QuizTypeOption>` |
| `quiz_list` | `{ params: QuizFilterParams, explicit_type_id?: Option<String>, keyword?: Option<String> }` | `PageResult<QuizItem>` |
| `quiz_sku_list` | `{ business_type: BusinessType, test_type?: Option<String> }` | `Vec<QuizSkuOption>` |
| `quiz_subjects` | `{ business_type: BusinessType }` | `Vec<QuizSubjectOption>` |
| `quiz_task_statuses` | `{ business_type: BusinessType }` | `Vec<QuizTaskStatusOption>` |
| `quiz_task_start` | `{ task_date_ms: i64, practice_id: String, practice_name?: String, sku_id?: Option<String>, task_type?: i32 }` | `QuizTaskStartResult` |
| `quiz_book_records` | `{ business_type: BusinessType, section?: QuizBookSection, group_mode?: QuizBookGroupMode, legal_question_type?: i32, subject_id?: Option<String>, sku_id?: Option<String>, quiz_type?: Option<String>, wrong_question_history?: bool, page_num?: u32, page_size?: u32 }` | `QuizBookPageResult` |
| `exp_category_tabs` | `{ business_type?: Option<BusinessType> }` | `Vec<ExperienceCategoryTab>` |
| `exp_list` | `{ business_type?: Option<BusinessType>, category_id: Option<String>, page_num: u32, page_size: u32 }` | `PageResult<ExperiencePostSummary>` |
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
