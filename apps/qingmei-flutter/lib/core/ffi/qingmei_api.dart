import '../models/models.dart';
import 'qingmei_ffi.dart';

/// Strongly-typed Flutter client exposing all 99 Rust `QingMeiService` methods.
class QingMeiApi {
  QingMeiApi(this.transport);

  final QingMeiTransport transport;

  Future<void> initialize(String appDataDir) => transport.initialize(appDataDir);
  Stream<SyncQueueSummary> get syncEvents => transport.syncEvents;

  Map<String, dynamic> _asMap(dynamic raw) =>
      raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};

  List<Map<String, dynamic>> _asMapList(dynamic raw) =>
      (raw is List ? raw : const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

  // =========================================================================
  // 1. Auth & Session (9)
  // =========================================================================

  Future<AuthSessionInfo> authStatus() async =>
      AuthSessionInfo.fromJson(_asMap(await transport.invoke('auth_status')));

  Future<QrCodePayload> authFetchQr() async =>
      QrCodePayload.fromJson(_asMap(await transport.invoke('auth_fetch_qr')));

  Future<QrLoginPollResult> authPollQr(String qrKey) async =>
      QrLoginPollResult.fromJson(_asMap(await transport.invoke('auth_poll_qr', {
        'qr_key': qrKey,
      })));

  Future<SmsLoginResult> authSendSms(String mobile, {String? captchaVerifyParam}) async =>
      SmsLoginResult.fromJson(_asMap(await transport.invoke('auth_send_sms', {
        'mobile': mobile,
        'captcha_verify_param': captchaVerifyParam,
      })));

  Future<SmsLoginResult> authLoginSms(String mobile, String smsCode) async =>
      SmsLoginResult.fromJson(_asMap(await transport.invoke('auth_login_sms', {
        'mobile': mobile,
        'sms_code': smsCode,
      })));

  Future<void> authLogout() async {
    await transport.invoke('auth_logout');
  }

  Future<List<BusinessType>> sessionGetBusinessTypes() async {
    final raw = await transport.invoke('session_get_business_types');
    return (raw is List ? raw : const []).map(BusinessType.fromJson).toList();
  }

  Future<void> sessionSwitchBusinessType(BusinessType businessType) async {
    await transport.invoke('session_switch_business_type', {
      'business_type': businessType.toJson(),
    });
  }

  Future<NavbarExpressInfo> sessionNavbarExpress(BusinessType businessType) async =>
      NavbarExpressInfo.fromJson(_asMap(await transport.invoke('session_navbar_express', {
        'business_type': businessType.toJson(),
      })));

  // =========================================================================
  // 2. Question Bank (9)
  // =========================================================================

  Future<QuestionBankLobby> qbLobby(BusinessType businessType) async =>
      QuestionBankLobby.fromJson(_asMap(await transport.invoke('qb_lobby', {
        'business_type': businessType.toJson(),
      })));

  Future<List<CatalogNode>> qbCatalogTree(
    BusinessType businessType,
    String subjectId, {
    String? parentId,
    CatalogMode mode = CatalogMode.knowledgeNetwork,
    bool isSubjective = false,
  }) async {
    final raw = await transport.invoke('qb_catalog_tree', {
      'business_type': businessType.toJson(),
      'subject_id': subjectId,
      'parent_id': parentId,
      'mode': mode.toJson(),
      'is_subjective': isSubjective,
    });
    return _asMapList(raw).map(CatalogNode.fromJson).toList();
  }

  Future<List<PastExamYearGroup>> qbPastExams(
    BusinessType businessType, {
    bool isSubjective = false,
  }) async {
    final raw = await transport.invoke('qb_past_exams', {
      'business_type': businessType.toJson(),
      'is_subjective': isSubjective,
    });
    return _asMapList(raw).map(PastExamYearGroup.fromJson).toList();
  }

  Future<List<SelectedCaseCatalogItem>> qbSelectedCases(
    SelectedCaseMode mode, {
    String? parentId,
  }) async {
    final raw = await transport.invoke('qb_selected_cases', {
      'mode': mode.toJson(),
      'parent_id': parentId,
    });
    return _asMapList(raw).map(SelectedCaseCatalogItem.fromJson).toList();
  }

  Future<SmartVolumeFilterOptions> qbSmartVolumeFilters(BusinessType businessType) async =>
      SmartVolumeFilterOptions.fromJson(
          _asMap(await transport.invoke('qb_smart_volume_filters', {
        'business_type': businessType.toJson(),
      })));

  Future<List<SmartVolumeCatalogItem>> qbSmartVolumes(BusinessType businessType) async {
    final raw = await transport.invoke('qb_smart_volumes', {
      'business_type': businessType.toJson(),
    });
    return _asMapList(raw).map(SmartVolumeCatalogItem.fromJson).toList();
  }

  Future<SmartVolumeCatalogItem> qbGenerateSmartVolume(SmartVolumeRequest request) async =>
      SmartVolumeCatalogItem.fromJson(
          _asMap(await transport.invoke('qb_generate_smart_volume', {
        'request': request.toJson(),
      })));

  Future<ExercisePaper> qbGenerateSmartVolumePaper(SmartVolumeRequest request) async =>
      ExercisePaper.fromJson(
          _asMap(await transport.invoke('qb_generate_smart_volume_paper', {
        'request': request.toJson(),
      })));

  Future<PageResult<QuestionSearchItem>> qbSearchQuestions(
      QuestionSearchRequest request) async {
    final raw = await transport.invoke('qb_search_questions', {
      'request': request.toJson(),
    });
    return PageResult.fromJson(_asMap(raw), QuestionSearchItem.fromJson);
  }

  Future<void> qbClearRecords(
    ClearRecordRequest request, {
    String? cleanUpType,
    String? questionTypeId,
    List<String> afterClassExercisesIds = const [],
  }) async {
    await transport.invoke('qb_clear_records', {
      'request': request.toJson(),
      'clean_up_type': ?cleanUpType,
      'question_type_id': ?questionTypeId,
      if (afterClassExercisesIds.isNotEmpty)
        'after_class_exercises_ids': afterClassExercisesIds,
    });
  }

  Future<DataReportOverview> qbReportOverview(
    BusinessType businessType, {
    DataReportPeriod period = DataReportPeriod.today,
  }) async =>
      DataReportOverview.fromJson(
          _asMap(await transport.invoke('qb_report_overview', {
        'business_type': businessType.toJson(),
        'period': period.toJson(),
      })));

  Future<List<DataReportChapterItem>> qbReportChapters(
    BusinessType businessType,
    String questionTypeId,
    String parentId,
  ) async {
    final raw = await transport.invoke('qb_report_chapters', {
      'business_type': businessType.toJson(),
      'question_type_id': questionTypeId,
      'parent_id': parentId,
    });
    return _asMapList(raw).map(DataReportChapterItem.fromJson).toList();
  }

  Future<DataReportChapterDetail> qbReportChapterDetail(
    BusinessType businessType,
    String catalogId, {
    String? questionTypeId,
    DataReportPeriod period = DataReportPeriod.today,
  }) async =>
      DataReportChapterDetail.fromJson(
          _asMap(await transport.invoke('qb_report_chapter_detail', {
        'business_type': businessType.toJson(),
        'catalog_id': catalogId,
        'question_type_id': ?questionTypeId,
        'period': period.toJson(),
      })));

  // =========================================================================
  // 3. Exercise & Offline Sync (9)
  // =========================================================================

  Future<ExercisePaper> exerciseGetPaper(
    BusinessType businessType,
    String paperOrCatalogId, {
    PracticeSettings settings = const PracticeSettings(),
  }) async =>
      ExercisePaper.fromJson(_asMap(await transport.invoke('exercise_get_paper', {
        'business_type': businessType.toJson(),
        'paper_or_catalog_id': paperOrCatalogId,
        'settings': settings.toJson(),
      })));

  Future<List<QuestionItem>> exerciseGetQuestionList(
    String answerId,
    List<String> questionIds,
  ) async {
    final raw = await transport.invoke('exercise_get_question_list', {
      'answer_id': answerId,
      'question_ids': questionIds,
    });
    return _asMapList(raw).map(QuestionItem.fromJson).toList();
  }

  Future<SyncQueueSummary> exerciseSaveAnswer(SaveAnswerRequest request) async =>
      SyncQueueSummary.fromJson(_asMap(await transport.invoke('exercise_save_answer', {
        'request': request.toJson(),
      })));

  Future<PracticeReport> exerciseSubmitPaper(SubmitPracticeRequest request) async =>
      PracticeReport.fromJson(_asMap(await transport.invoke('exercise_submit_paper', {
        'request': request.toJson(),
      })));

  Future<PracticeReport> exerciseGetReport(String recordId) async =>
      PracticeReport.fromJson(_asMap(await transport.invoke('exercise_get_report', {
        'record_id': recordId,
      })));

  Future<AiSubjectiveScoreResult> exerciseAiScore(AiSubjectiveScoreRequest request) async =>
      AiSubjectiveScoreResult.fromJson(_asMap(await transport.invoke('exercise_ai_score', {
        'request': request.toJson(),
      })));

  Future<SyncQueueSummary> syncGetSummary() async =>
      SyncQueueSummary.fromJson(_asMap(await transport.invoke('sync_get_summary')));

  Future<List<OfflineDraftItem>> syncListPending() async {
    final raw = await transport.invoke('sync_list_pending');
    return _asMapList(raw).map(OfflineDraftItem.fromJson).toList();
  }

  Future<SyncQueueSummary> syncFlushNow() async =>
      SyncQueueSummary.fromJson(_asMap(await transport.invoke('sync_flush_now')));

  // =========================================================================
  // 4. Personal Bank & Export (11)
  // =========================================================================

  Future<PersonalBankStats> pbStats(
    BusinessType businessType, {
    bool isSubjective = false,
  }) async =>
      PersonalBankStats.fromJson(_asMap(await transport.invoke('pb_stats', {
        'business_type': businessType.toJson(),
        'is_subjective': isSubjective,
      })));

  Future<List<PersonalBankGroupNode>> pbListByKnowledge(
    BusinessType businessType,
    PersonalBankSection section,
    PersonalBankGroupMode mode, {
    bool isSubjective = false,
  }) async {
    final raw = await transport.invoke('pb_list_by_knowledge', {
      'business_type': businessType.toJson(),
      'section': section.toJson(),
      'mode': mode.toJson(),
      'is_subjective': isSubjective,
    });
    return _asMapList(raw).map(PersonalBankGroupNode.fromJson).toList();
  }

  Future<PageResult<QuestionItem>> pbDetailByKnowledge(
    BusinessType businessType,
    PersonalBankSection section,
    String groupId, {
    PersonalBankGroupMode mode = PersonalBankGroupMode.byKnowledgePoint,
    String? questionTypeId,
    bool isSubjective = false,
    int pageNum = 1,
    int pageSize = 20,
  }) async {
    final raw = await transport.invoke('pb_detail_by_knowledge', {
      'business_type': businessType.toJson(),
      'section': section.toJson(),
      'mode': mode.toJson(),
      'group_id': groupId,
      'question_type_id': ?questionTypeId,
      'is_subjective': isSubjective,
      'page_num': pageNum,
      'page_size': pageSize,
    });
    return PageResult.fromJson(_asMap(raw), QuestionItem.fromJson);
  }

  Future<ExercisePaper> pbWrongRedoPaper(
    BusinessType businessType,
    String groupId, {
    PersonalBankGroupMode mode = PersonalBankGroupMode.byKnowledgePoint,
    String? questionTypeId,
    bool isSubjective = false,
  }) async =>
      ExercisePaper.fromJson(_asMap(await transport.invoke('pb_wrong_redo_paper', {
        'business_type': businessType.toJson(),
        'mode': mode.toJson(),
        'group_id': groupId,
        'question_type_id': ?questionTypeId,
        'is_subjective': isSubjective,
      })));

  Future<void> pbDeleteWrongQuestion(
    String questionId, {
    BusinessType? businessType,
    String? questionTypeId,
    bool isSubjective = false,
  }) async {
    await transport.invoke('pb_delete_wrong_question', {
      'question_id': questionId,
      if (businessType != null) 'business_type': businessType.toJson(),
      'question_type_id': ?questionTypeId,
      'is_subjective': isSubjective,
    });
  }

  Future<void> pbSetWrongRemovalRule(
      BusinessType businessType, WrongRemovalRule rule) async {
    await transport.invoke('pb_set_wrong_removal_rule', {
      'business_type': businessType.toJson(),
      'rule': rule.toJson(),
    });
  }

  Future<void> pbToggleFavorite(
    String questionId,
    bool favorited, {
    BusinessType? businessType,
    String? questionTypeId,
    int? kindId,
  }) async {
    await transport.invoke('pb_toggle_favorite', {
      'question_id': questionId,
      'favorited': favorited,
      if (businessType != null) 'business_type': businessType.toJson(),
      'question_type_id': ?questionTypeId,
      'kind_id': ?kindId,
    });
  }

  Future<QuestionNote> pbSaveNote(
    SaveQuestionNoteRequest request, {
    BusinessType? businessType,
    String? catalogId,
    int? kindId,
    String? answerId,
    bool isUpdate = false,
  }) async =>
      QuestionNote.fromJson(_asMap(await transport.invoke('pb_save_note', {
        'request': request.toJson(),
        if (businessType != null) 'business_type': businessType.toJson(),
        'catalog_id': ?catalogId,
        'kind_id': ?kindId,
        'answer_id': ?answerId,
        'is_update': isUpdate,
      })));

  Future<PageResult<PracticeHistoryItem>> pbPracticeHistory(
    BusinessType businessType,
    PracticeHistoryTab tab, {
    String? questionTypeId,
    int pageNum = 1,
    int pageSize = 20,
  }) async {
    final raw = await transport.invoke('pb_practice_history', {
      'business_type': businessType.toJson(),
      'tab': tab.toJson(),
      'question_type_id': ?questionTypeId,
      'page_num': pageNum,
      'page_size': pageSize,
    });
    return PageResult.fromJson(_asMap(raw), PracticeHistoryItem.fromJson);
  }

  Future<TeacherVideoSignInfo> pbTeacherVideoSign(TeacherVideoSignRequest request) async =>
      TeacherVideoSignInfo.fromJson(_asMap(await transport.invoke('pb_teacher_video_sign', {
        'request': request.toJson(),
      })));

  Future<ExportQuestionsResult> pbExportNotesOrWrong(ExportQuestionsRequest request) async =>
      ExportQuestionsResult.fromJson(
          _asMap(await transport.invoke('pb_export_notes_or_wrong', {
        'request': request.toJson(),
      })));

  // =========================================================================
  // 5. Electronic Laws & Recite Cards (6)
  // =========================================================================

  Future<LawVersionInfo> lawCheckVersion() async =>
      LawVersionInfo.fromJson(_asMap(await transport.invoke('law_check_version')));

  Future<LawVersionInfo> lawSyncStatutes() async =>
      LawVersionInfo.fromJson(_asMap(await transport.invoke('law_sync_statutes')));

  Future<List<LawTreeNode>> lawGetTree() async {
    final raw = await transport.invoke('law_get_tree');
    return _asMapList(raw).map(LawTreeNode.fromJson).toList();
  }

  Future<List<LawArticle>> lawGetArticles(
    String lawId, {
    String? chapterTitle,
    bool isLeaf = false,
    String? lawTitle,
    int offset = 0,
    int limit = 100,
  }) async {
    final raw = await transport.invoke('law_get_articles', {
      'law_id': lawId,
      'chapter_title': ?chapterTitle,
      'is_leaf': isLeaf,
      'law_title': ?lawTitle,
      'offset': offset,
      'limit': limit,
    });
    return _asMapList(raw).map(LawArticle.fromJson).toList();
  }

  Future<List<LawSearchHit>> lawSearchOffline(LawSearchQuery query) async {
    final raw = await transport.invoke('law_search_offline', {'query': query.toJson()});
    return _asMapList(raw).map(LawSearchHit.fromJson).toList();
  }

  Future<ReciteGraspStats> lawReciteStats() async =>
      ReciteGraspStats.fromJson(_asMap(await transport.invoke('law_recite_stats')));

  Future<List<ReciteSubjectOption>> lawReciteSubjects({
    BusinessType? businessType,
  }) async {
    final raw = await transport.invoke('law_recite_subjects', {
      if (businessType != null) 'business_type': businessType.toJson(),
    });
    return _asMapList(raw).map(ReciteSubjectOption.fromJson).toList();
  }

  Future<List<ReciteCardItem>> lawReciteCards({String? subjectId}) async {
    final raw = await transport.invoke('law_recite_cards', {'subject_id': subjectId});
    return _asMapList(raw).map(ReciteCardItem.fromJson).toList();
  }

  Future<void> lawMarkReciteCard(
    UpdateReciteCardStatusRequest request, {
    String? answerId,
    BusinessType? businessType,
  }) async {
    await transport.invoke('law_mark_recite_card', {
      'request': request.toJson(),
      'answer_id': ?answerId,
      if (businessType != null) 'business_type': businessType.toJson(),
    });
  }

  Future<SujiOverview> sujiOverview(BusinessType businessType) async =>
      SujiOverview.fromJson(_asMap(await transport.invoke('suji_overview', {
        'business_type': businessType.toJson(),
      })));

  Future<List<SujiCatalogItem>> sujiChildren(
    BusinessType businessType,
    String parentCatalogId,
    String questionTypeId,
  ) async {
    final raw = await transport.invoke('suji_children', {
      'business_type': businessType.toJson(),
      'parent_catalog_id': parentCatalogId,
      'question_type_id': questionTypeId,
    });
    return _asMapList(raw).map(SujiCatalogItem.fromJson).toList();
  }

  Future<SujiQuestionSet> sujiQuestionList(
    BusinessType businessType,
    String catalogId, {
    String? questionTypeId,
    String? mineType,
  }) async =>
      SujiQuestionSet.fromJson(
          _asMap(await transport.invoke('suji_question_list', {
        'business_type': businessType.toJson(),
        'catalog_id': catalogId,
        if (questionTypeId != null && questionTypeId.isNotEmpty)
          'question_type_id': questionTypeId,
        if (mineType != null && mineType.isNotEmpty) 'mine_type': mineType,
      })));

  Future<SujiCompletionStats> sujiSubmitAnswer(SujiSubmitRequest request) async =>
      SujiCompletionStats.fromJson(
          _asMap(await transport.invoke('suji_submit_answer', {
        'request': request.toJson(),
      })));

  Future<void> sujiRestartCatalog(
    BusinessType businessType,
    String catalogId,
    String questionTypeId,
  ) async {
    await transport.invoke('suji_restart_catalog', {
      'business_type': businessType.toJson(),
      'catalog_id': catalogId,
      'question_type_id': questionTypeId,
    });
  }

  Future<List<SujiCatalogItem>> sujiMineCatalog(
    BusinessType businessType,
    String mineType, {
    String? questionTypeId,
    String? parentCatalogId,
  }) async {
    final raw = await transport.invoke('suji_mine_catalog', {
      'business_type': businessType.toJson(),
      'mine_type': mineType,
      if (questionTypeId != null && questionTypeId.isNotEmpty)
        'question_type_id': questionTypeId,
      if (parentCatalogId != null && parentCatalogId.isNotEmpty)
        'parent_catalog_id': parentCatalogId,
    });
    return _asMapList(raw).map(SujiCatalogItem.fromJson).toList();
  }

  // =========================================================================
  // 6. Courses & Playback (19)
  // =========================================================================

  Future<List<CourseProductType>> courseMyTypes(BusinessType businessType) async {
    final raw = await transport.invoke('course_my_types', {
      'business_type': businessType.toJson(),
    });
    return _asMapList(raw).map(CourseProductType.fromJson).toList();
  }

  Future<PageResult<CourseSummary>> courseMyList(
    BusinessType businessType,
    CourseFilterTab tab, {
    String? productTypeId,
    int pageNum = 1,
    int pageSize = 20,
  }) async {
    final raw = await transport.invoke('course_my_list', {
      'business_type': businessType.toJson(),
      'tab': tab.toJson(),
      'product_type_id': productTypeId,
      'page_num': pageNum,
      'page_size': pageSize,
    });
    return PageResult.fromJson(_asMap(raw), CourseSummary.fromJson);
  }

  Future<OpenCourseFilterOptions> courseOpenFilters(
          BusinessType businessType) async =>
      OpenCourseFilterOptions.fromJson(
          _asMap(await transport.invoke('course_open_filters', {
        'business_type': businessType.toJson(),
      })));

  Future<PageResult<CourseSummary>> courseOpenList(OpenCourseQuery query) async {
    final raw = await transport.invoke('course_open_list', {'query': query.toJson()});
    return PageResult.fromJson(_asMap(raw), CourseSummary.fromJson);
  }

  Future<CoursePackageDetail> coursePackageDetail(String packageId,
          {String? skuId}) async =>
      CoursePackageDetail.fromJson(_asMap(await transport.invoke('course_package_detail', {
        'package_id': packageId,
        if (skuId != null && skuId.isNotEmpty) 'sku_id': skuId,
      })));

  Future<List<CourseChapterNode>> courseMainVideos(String packageId,
      {String? parentId, String? skuId}) async {
    final raw = await transport.invoke('course_main_videos', {
      'package_id': packageId,
      'parent_id': parentId,
      if (skuId != null && skuId.isNotEmpty) 'sku_id': skuId,
    });
    return _asMapList(raw).map(CourseChapterNode.fromJson).toList();
  }

  Future<List<CourseLessonNode>> courseSubVideos(
      String packageId, String lessonId,
      {String? skuId}) async {
    final raw = await transport.invoke('course_sub_videos', {
      'package_id': packageId,
      'lesson_id': lessonId,
      if (skuId != null && skuId.isNotEmpty) 'sku_id': skuId,
    });
    return _asMapList(raw).map(CourseLessonNode.fromJson).toList();
  }

  Future<LessonPlayInfo> courseLessonPlayInfo(
    String lessonId, {
    String? productId,
    String? skuId,
    bool isSubVideo = false,
  }) async =>
      LessonPlayInfo.fromJson(_asMap(await transport.invoke('course_lesson_play_info', {
        'lesson_id': lessonId,
        'product_id': productId,
        'sku_id': skuId,
        'is_sub_video': isSubVideo,
      })));

  Future<void> courseReportHeartbeat(LessonHeartbeatRequest request) async {
    await transport.invoke('course_report_heartbeat', {
      'request': request.toJson(),
    });
  }

  Future<LiveEntryInfo> courseLiveEntry(
    String serial,
    String productId, {
    String? skuId,
  }) async =>
      LiveEntryInfo.fromJson(_asMap(await transport.invoke('course_live_entry', {
        'serial': serial,
        'product_id': productId,
        if (skuId != null && skuId.isNotEmpty) 'sku_id': skuId,
      })));

  Future<List<LessonWareItem>> courseLessonWares(
    String lessonId, {
    String? productId,
    String? skuId,
  }) async {
    final raw = await transport.invoke('course_lesson_wares', {
      'lesson_id': lessonId,
      if (productId != null && productId.isNotEmpty) 'product_id': productId,
      if (skuId != null && skuId.isNotEmpty) 'sku_id': skuId,
    });
    return _asMapList(raw).map(LessonWareItem.fromJson).toList();
  }

  Future<LessonWareItem> courseCacheWarePdf(LessonWareItem ware) async =>
      LessonWareItem.fromJson(_asMap(await transport.invoke('course_cache_ware_pdf', {
        'ware': ware.toJson(),
      })));

  Future<AiVideoSummary> courseAiSummary(String fileId) async =>
      AiVideoSummary.fromJson(_asMap(await transport.invoke('course_ai_summary', {
        'file_id': fileId,
      })));

  Future<List<AfterClassExerciseItem>> courseAfterClassExercises(
    String lessonId, {
    String? productId,
    String? videoId,
    bool isSubVideo = false,
  }) async {
    final raw = await transport.invoke('course_after_class_exercises', {
      'lesson_id': lessonId,
      if (productId != null && productId.isNotEmpty) 'product_id': productId,
      if (videoId != null && videoId.isNotEmpty) 'video_id': videoId,
      'is_sub_video': isSubVideo,
    });
    return _asMapList(raw).map(AfterClassExerciseItem.fromJson).toList();
  }

  Future<CourseNoteItem?> courseGetNote(String courseId, String lessonId,
      {String? specId}) async {
    final raw = await transport.invoke('course_get_note', {
      'course_id': courseId,
      'lesson_id': lessonId,
      'spec_id': specId,
    });
    if (raw == null) return null;
    return CourseNoteItem.fromJson(_asMap(raw));
  }

  Future<CourseNoteItem> courseSaveNote(SaveCourseNoteRequest request) async =>
      CourseNoteItem.fromJson(_asMap(await transport.invoke('course_save_note', {
        'request': request.toJson(),
      })));

  Future<void> courseDeleteNote(String noteId) async {
    await transport.invoke('course_delete_note', {'note_id': noteId});
  }

  Future<PageResult<CourseNoteItem>> courseListNotes({
    String? courseId,
    String? specId,
    int pageNum = 1,
    int pageSize = 20,
  }) async {
    final raw = await transport.invoke('course_list_notes', {
      'course_id': courseId,
      if (specId != null && specId.isNotEmpty) 'spec_id': specId,
      'page_num': pageNum,
      'page_size': pageSize,
    });
    return PageResult.fromJson(_asMap(raw), CourseNoteItem.fromJson);
  }

  Future<CourseDurationRankBoard> coursePlayRank(
    String courseId, {
    String? specId,
    RankPeriod period = RankPeriod.daily,
  }) async =>
      CourseDurationRankBoard.fromJson(_asMap(await transport.invoke('course_play_rank', {
        'course_id': courseId,
        'spec_id': specId,
        'period': period.toJson(),
      })));

  Future<DailyQuestionPage> courseDailyQuestions(
    String productId, {
    String? skuId,
    int pageNum = 1,
    int pageSize = 10,
  }) async =>
      DailyQuestionPage.fromJson(
          _asMap(await transport.invoke('course_daily_questions', {
        'product_id': productId,
        if (skuId != null && skuId.isNotEmpty) 'sku_id': skuId,
        'page_num': pageNum,
        'page_size': pageSize,
      })));

  Future<DailyQuestionDetail> courseDailyQuestionDetail(
    String questionId, {
    String? productId,
  }) async =>
      DailyQuestionDetail.fromJson(
          _asMap(await transport.invoke('course_daily_question_detail', {
        'question_id': questionId,
        if (productId != null && productId.isNotEmpty) 'product_id': productId,
      })));

  Future<void> courseDailyQuestionSubmit(
    DailyQuestionSubmitRequest request,
  ) async {
    await transport.invoke('course_daily_question_submit', {
      'request': request.toJson(),
    });
  }

  // =========================================================================
  // 7. Study Center (18)
  // =========================================================================

  Future<List<TodayTaskItem>> studyTodayTasks({
    String? date,
    String? productId,
    String? skuId,
  }) async {
    final raw = await transport.invoke('study_today_tasks', {
      'date': date,
      if (productId != null && productId.isNotEmpty) 'product_id': productId,
      if (skuId != null && skuId.isNotEmpty) 'sku_id': skuId,
    });
    return _asMapList(raw).map(TodayTaskItem.fromJson).toList();
  }

  Future<List<TaskCalendarDay>> studyTaskCalendar(
    String yearMonth, {
    String? productId,
    String? skuId,
    int calendarType = 2,
  }) async {
    final raw = await transport.invoke('study_task_calendar', {
      'year_month': yearMonth,
      if (productId != null && productId.isNotEmpty) 'product_id': productId,
      if (skuId != null && skuId.isNotEmpty) 'sku_id': skuId,
      'calendar_type': calendarType,
    });
    return _asMapList(raw).map(TaskCalendarDay.fromJson).toList();
  }

  Future<List<ScheduleDayCard>> studyScheduleWeek(String anchorDate) async {
    final raw =
        await transport.invoke('study_schedule_week', {'anchor_date': anchorDate});
    return _asMapList(raw).map(ScheduleDayCard.fromJson).toList();
  }

  Future<List<ScheduleDayCard>> studyScheduleMonth(String anchorDate) async {
    final raw =
        await transport.invoke('study_schedule_month', {'anchor_date': anchorDate});
    return _asMapList(raw).map(ScheduleDayCard.fromJson).toList();
  }

  Future<ScheduleDayCard> studyScheduleCards(String date) async =>
      ScheduleDayCard.fromJson(_asMap(await transport.invoke('study_schedule_cards', {
        'date': date,
      })));

  Future<PageResult<WatchHistoryItem>> studyWatchHistory({
    int pageNum = 1,
    int pageSize = 20,
  }) async {
    final raw = await transport.invoke('study_watch_history', {
      'page_num': pageNum,
      'page_size': pageSize,
    });
    return PageResult.fromJson(_asMap(raw), WatchHistoryItem.fromJson);
  }

  Future<StudyPlanSummary> studyGetDiagnostics(BusinessType businessType) async =>
      StudyPlanSummary.fromJson(_asMap(await transport.invoke('study_get_diagnostics', {
        'business_type': businessType.toJson(),
      })));

  Future<List<DiagnosticQuestion>> studyDiagnosticQuestions(
      BusinessType businessType) async {
    final raw = await transport.invoke('study_diagnostic_questions', {
      'business_type': businessType.toJson(),
    });
    return _asMapList(raw).map(DiagnosticQuestion.fromJson).toList();
  }

  Future<StudyPlanSummary> studySubmitDiagnostics(
    BusinessType businessType,
    List<DiagnosticAnswerInput> answers,
  ) async =>
      StudyPlanSummary.fromJson(
          _asMap(await transport.invoke('study_submit_diagnostics', {
        'business_type': businessType.toJson(),
        'answers': answers.map((e) => e.toJson()).toList(),
      })));

  Future<PageResult<QaItem>> studyQaList(
    QaTab tab, {
    String? subjectId,
    BusinessType? businessType,
    String? productId,
    String? skuId,
    String? keyword,
    int pageNum = 1,
    int pageSize = 20,
  }) async {
    final raw = await transport.invoke('study_qa_list', {
      'tab': tab.toJson(),
      'subject_id': subjectId,
      if (businessType != null) 'business_type': businessType.toJson(),
      if (productId != null && productId.isNotEmpty) 'product_id': productId,
      if (skuId != null && skuId.isNotEmpty) 'sku_id': skuId,
      if (keyword != null && keyword.isNotEmpty) 'keyword': keyword,
      'page_num': pageNum,
      'page_size': pageSize,
    });
    return PageResult.fromJson(_asMap(raw), QaItem.fromJson);
  }

  Future<PageResult<QaItem>> studyQaCollectList(
    BusinessType businessType, {
    int pageNum = 1,
    int pageSize = 20,
  }) async {
    final raw = await transport.invoke('study_qa_collect_list', {
      'business_type': businessType.toJson(),
      'page_num': pageNum,
      'page_size': pageSize,
    });
    return PageResult.fromJson(_asMap(raw), QaItem.fromJson);
  }

  Future<QaUnreadStatus> studyQaUnread() async =>
      QaUnreadStatus.fromJson(_asMap(await transport.invoke('study_qa_unread')));

  Future<List<QaSubjectFilter>> studyQaSubjects() async {
    final raw = await transport.invoke('study_qa_subjects');
    return _asMapList(raw).map(QaSubjectFilter.fromJson).toList();
  }

  Future<QaItem> studyQaAsk(QaAskRequest request) async =>
      QaItem.fromJson(_asMap(await transport.invoke('study_qa_ask', {
        'request': request.toJson(),
      })));

  Future<void> studyQaAnswer(
    QaAnswerRequest request, {
    String? skuId,
    List<String> iconList = const [],
  }) async {
    await transport.invoke('study_qa_answer', {
      'request': request.toJson(),
      if (skuId != null && skuId.isNotEmpty) 'sku_id': skuId,
      if (iconList.isNotEmpty) 'icon_list': iconList,
    });
  }

  Future<QaThreadDetail> studyQaDetail(
    String parentId, {
    String? productId,
    String? skuId,
    int pageNum = 1,
    int pageSize = 20,
  }) async =>
      QaThreadDetail.fromJson(_asMap(await transport.invoke('study_qa_detail', {
        'parent_id': parentId,
        if (productId != null && productId.isNotEmpty) 'product_id': productId,
        if (skuId != null && skuId.isNotEmpty) 'sku_id': skuId,
        'page_num': pageNum,
        'page_size': pageSize,
      })));

  Future<void> studyQaReplenishAsk(
    QaAnswerRequest request, {
    String? skuId,
    List<String> iconList = const [],
  }) async {
    await transport.invoke('study_qa_replenish_ask', {
      'request': request.toJson(),
      if (skuId != null && skuId.isNotEmpty) 'sku_id': skuId,
      if (iconList.isNotEmpty) 'icon_list': iconList,
    });
  }

  Future<QaUnansweredCheck> studyQaUnansweredCheck(String qaId) async =>
      QaUnansweredCheck.fromJson(_asMap(await transport.invoke(
        'study_qa_unanswered_check',
        {'qa_id': qaId},
      )));

  Future<void> studyQaModify(QaModifyRequest request) async {
    await transport.invoke('study_qa_modify', {
      'request': request.toJson(),
    });
  }

  Future<void> studyQaToggleCollect(String qaId, bool collected) async {
    await transport.invoke('study_qa_toggle_collect', {
      'qa_id': qaId,
      'collected': collected,
    });
  }

  Future<QaReviewConfig> studyQaReviewConfig() async =>
      QaReviewConfig.fromJson(
        _asMap(await transport.invoke('study_qa_review_config')),
      );

  Future<void> studyQaSubmitReview(QaReviewSubmitRequest request) async {
    await transport.invoke('study_qa_submit_review', {
      'request': request.toJson(),
    });
  }

  Future<void> studyQaThankClose(QaThankCloseRequest request) async {
    await transport.invoke('study_qa_thank_close', {
      'request': request.toJson(),
    });
  }

  Future<List<NoticeGroupSummary>> studyNoticeGroups() async {
    final raw = await transport.invoke('study_notice_groups');
    return _asMapList(raw).map(NoticeGroupSummary.fromJson).toList();
  }

  Future<PageResult<NoticeItem>> studyNoticesList({
    String? groupId,
    int pageNum = 1,
    int pageSize = 20,
  }) async {
    final raw = await transport.invoke('study_notices_list', {
      'group_id': groupId,
      'page_num': pageNum,
      'page_size': pageSize,
    });
    return PageResult.fromJson(_asMap(raw), NoticeItem.fromJson);
  }

  Future<void> studyNoticesMarkAllRead() async {
    await transport.invoke('study_notices_mark_all_read');
  }

  // =========================================================================
  // 8. Learning Effect Quiz, Experience Posts & News (12)
  // =========================================================================

  Future<List<QuizTypeOption>> quizTypes(BusinessType businessType) async {
    final raw = await transport.invoke('quiz_types', {
      'business_type': businessType.toJson(),
    });
    return _asMapList(raw).map(QuizTypeOption.fromJson).toList();
  }

  Future<PageResult<QuizItem>> quizList(
    QuizFilterParams params, {
    String? explicitTypeId,
    String? keyword,
  }) async {
    final raw = await transport.invoke('quiz_list', {
      'params': params.toJson(),
      if (explicitTypeId != null && explicitTypeId.isNotEmpty)
        'explicit_type_id': explicitTypeId,
      if (keyword != null && keyword.isNotEmpty) 'keyword': keyword,
    });
    return PageResult.fromJson(_asMap(raw), QuizItem.fromJson);
  }

  Future<List<QuizSkuOption>> quizSkuList(
    BusinessType businessType, {
    String? testType,
  }) async {
    final raw = await transport.invoke('quiz_sku_list', {
      'business_type': businessType.toJson(),
      if (testType != null && testType.isNotEmpty) 'test_type': testType,
    });
    return _asMapList(raw).map(QuizSkuOption.fromJson).toList();
  }

  Future<List<QuizSubjectOption>> quizSubjects(BusinessType businessType) async {
    final raw = await transport.invoke('quiz_subjects', {
      'business_type': businessType.toJson(),
    });
    return _asMapList(raw).map(QuizSubjectOption.fromJson).toList();
  }

  Future<List<QuizTaskStatusOption>> quizTaskStatuses(
    BusinessType businessType,
  ) async {
    final raw = await transport.invoke('quiz_task_statuses', {
      'business_type': businessType.toJson(),
    });
    return _asMapList(raw).map(QuizTaskStatusOption.fromJson).toList();
  }

  Future<QuizTaskStartResult> quizTaskStart({
    required int taskDateMs,
    required String practiceId,
    String practiceName = '',
    String? skuId,
    int taskType = 1,
  }) async =>
      QuizTaskStartResult.fromJson(_asMap(await transport.invoke(
        'quiz_task_start',
        {
          'task_date_ms': taskDateMs,
          'practice_id': practiceId,
          'practice_name': practiceName,
          if (skuId != null && skuId.isNotEmpty) 'sku_id': skuId,
          'task_type': taskType,
        },
      )));

  Future<QuizBookPageResult> quizBookRecords({
    required BusinessType businessType,
    required QuizBookSection section,
    QuizBookGroupMode groupMode = QuizBookGroupMode.byTestPaper,
    int legalQuestionType = 0,
    String? subjectId,
    String? skuId,
    String? quizType,
    bool wrongQuestionHistory = false,
    int pageNum = 1,
    int pageSize = 20,
  }) async =>
      QuizBookPageResult.fromJson(_asMap(await transport.invoke(
        'quiz_book_records',
        {
          'business_type': businessType.toJson(),
          'section': section.toJson(),
          'group_mode': groupMode.toJson(),
          'legal_question_type': legalQuestionType,
          if (subjectId != null && subjectId.isNotEmpty)
            'subject_id': subjectId,
          if (skuId != null && skuId.isNotEmpty) 'sku_id': skuId,
          if (quizType != null && quizType.isNotEmpty) 'quiz_type': quizType,
          'wrong_question_history': wrongQuestionHistory,
          'page_num': pageNum,
          'page_size': pageSize,
        },
      )));

  Future<List<ExperienceCategoryTab>> expCategoryTabs({
    BusinessType? businessType,
  }) async {
    final raw = await transport.invoke('exp_category_tabs', {
      if (businessType != null) 'business_type': businessType.toJson(),
    });
    return _asMapList(raw).map(ExperienceCategoryTab.fromJson).toList();
  }

  Future<PageResult<ExperiencePostSummary>> expList({
    BusinessType? businessType,
    String? categoryId,
    int pageNum = 1,
    int pageSize = 20,
  }) async {
    final raw = await transport.invoke('exp_list', {
      if (businessType != null) 'business_type': businessType.toJson(),
      'category_id': categoryId,
      'page_num': pageNum,
      'page_size': pageSize,
    });
    return PageResult.fromJson(_asMap(raw), ExperiencePostSummary.fromJson);
  }

  Future<ExperiencePostDetail> expDetail(String postId) async =>
      ExperiencePostDetail.fromJson(_asMap(await transport.invoke('exp_detail', {
        'post_id': postId,
      })));

  Future<void> expLike(String postId, bool liked) async {
    await transport.invoke('exp_like', {'post_id': postId, 'liked': liked});
  }

  Future<List<NewsCategory>> newsCategories(BusinessType businessType) async {
    final raw = await transport.invoke('news_categories', {
      'business_type': businessType.toJson(),
    });
    return _asMapList(raw).map(NewsCategory.fromJson).toList();
  }

  Future<PageResult<NewsSummary>> newsList(
    BusinessType businessType, {
    String? categoryId,
    String? tag,
    int pageNum = 1,
    int pageSize = 20,
  }) async {
    final raw = await transport.invoke('news_list', {
      'business_type': businessType.toJson(),
      'category_id': categoryId,
      'tag': tag,
      'page_num': pageNum,
      'page_size': pageSize,
    });
    return PageResult.fromJson(_asMap(raw), NewsSummary.fromJson);
  }

  Future<NewsDetail> newsDetail(String newsId) async =>
      NewsDetail.fromJson(_asMap(await transport.invoke('news_detail', {
        'news_id': newsId,
      })));

  Future<List<NewsSummary>> newsHot(BusinessType businessType) async {
    final raw = await transport.invoke('news_hot', {
      'business_type': businessType.toJson(),
    });
    return _asMapList(raw).map(NewsSummary.fromJson).toList();
  }

  Future<List<HotTagItem>> newsHotTags(BusinessType businessType) async {
    final raw = await transport.invoke('news_hot_tags', {
      'business_type': businessType.toJson(),
    });
    return _asMapList(raw).map(HotTagItem.fromJson).toList();
  }

  // =========================================================================
  // 9. Local Preferences & Offline Cache (4)
  // =========================================================================

  Future<ClientPreferences> prefsGet() async =>
      ClientPreferences.fromJson(_asMap(await transport.invoke('prefs_get')));

  Future<void> prefsSave(ClientPreferences prefs) async {
    await transport.invoke('prefs_save', {'prefs': prefs.toJson()});
  }

  Future<CacheStats> cacheGetStats() async =>
      CacheStats.fromJson(_asMap(await transport.invoke('cache_get_stats')));

  Future<CacheStats> cacheClear() async =>
      CacheStats.fromJson(_asMap(await transport.invoke('cache_clear')));
}
