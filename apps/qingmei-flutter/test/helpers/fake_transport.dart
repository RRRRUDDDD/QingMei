import 'dart:async';

import 'package:qingmei/core/ffi/qingmei_ffi.dart';
import 'package:qingmei/core/models/models.dart';

typedef FakeInvokeHandler = FutureOr<dynamic> Function(
  String method,
  Map<String, dynamic>? params,
);

/// Unified deterministic in-memory fake transport shared across all Flutter test suites.
///
/// Supports per-test method overrides, custom initial preferences/auth state,
/// invocation logging, and proper [dispose] cleanup of its broadcast stream.
class FakeQingMeiTransport implements QingMeiTransport {
  FakeQingMeiTransport({
    this.authenticated = true,
    this.storedPrefs = const ClientPreferences(),
    this.businessType = BusinessType.fakao,
    Map<String, FakeInvokeHandler>? overrides,
  }) : _overrides = Map<String, FakeInvokeHandler>.from(
          overrides ?? const <String, FakeInvokeHandler>{},
        );

  final StreamController<SyncQueueSummary> _syncCtrl =
      StreamController<SyncQueueSummary>.broadcast();
  final List<String> invokedMethods = <String>[];
  final List<Map<String, dynamic>?> invokedParams = <Map<String, dynamic>?>[];
  final Map<String, FakeInvokeHandler> _overrides;

  bool authenticated;
  ClientPreferences storedPrefs;
  BusinessType businessType;
  bool _disposed = false;

  void on(String method, FakeInvokeHandler handler) {
    _overrides[method] = handler;
  }

  int countCalls(String method) =>
      invokedMethods.where((m) => m == method).length;

  Map<String, dynamic>? lastParamsFor(String method) {
    for (int i = invokedMethods.length - 1; i >= 0; i--) {
      if (invokedMethods[i] == method) return invokedParams[i];
    }
    return null;
  }

  @override
  Stream<SyncQueueSummary> get syncEvents => _syncCtrl.stream;

  @override
  Future<void> initialize(String appDataDir) async {}

  @override
  Future<dynamic> invoke(String method, [Map<String, dynamic>? params]) async {
    invokedMethods.add(method);
    invokedParams.add(params);

    final override = _overrides[method];
    if (override != null) {
      return await override(method, params);
    }

    switch (method) {
      case 'prefs_get':
        return storedPrefs.toJson();
      case 'prefs_save':
        storedPrefs = ClientPreferences.fromJson(
          Map<String, dynamic>.from(params?['prefs'] as Map),
        );
        return null;
      case 'auth_status':
        return {
          'isAuthenticated': authenticated,
          'userId': authenticated ? '10001' : null,
          'nickname': authenticated ? '青梅考生' : null,
          'businessType': businessType.toJson(),
          'deviceId': 'dev-test-01',
        };
      case 'session_switch_business_type':
        final raw = params?['business_type']?.toString();
        businessType = BusinessType.fromJson(raw);
        return {
          'isAuthenticated': authenticated,
          'userId': authenticated ? '10001' : null,
          'nickname': authenticated ? '青梅考生' : null,
          'businessType': businessType.toJson(),
          'deviceId': 'dev-test-01',
        };
      case 'session_get_business_types':
        return ['fakao', 'fashuo'];
      case 'auth_fetch_qr':
        return {
          'qrKey': 'qr-key-test-123456789',
          'qrContent':
              'https://www.zhumavip.com/java-api/api/office/userLogin/scanQrCode?action=login&qrCode=qr-key-test-123456789',
          'expiresInSecs': 120,
        };
      case 'auth_poll_qr':
        return {
          'status': 'waiting',
          'rawCode': '30028',
          'message': '扫码登录未登录！',
          'session': null,
        };
      case 'auth_send_sms':
        final captcha = params?['captcha_verify_param'] as String?;
        if (captcha == null || captcha.isEmpty) {
          throw const ApiErrorDto(
            code: 'RISK_CONTROL_REQUIRED',
            message: '发送短信验证码前请先完成官方阿里云 Captcha 2.0 安全校验',
            riskControlRequired: true,
            captchaRegion: 'cn',
            captchaSceneId: '134iaoa7',
            captchaPrefix: 'tc2dox',
            captchaUrl:
                'https://o.alicdn.com/captcha-frontend/aliyunCaptcha/AliyunCaptcha.js',
          );
        }
        return {
          'success': true,
          'riskControlRequired': false,
          'message': '短信验证码已发送',
        };
      case 'auth_login_sms':
        authenticated = true;
        businessType = BusinessType.fashuo;
        return {
          'success': true,
          'riskControlRequired': false,
          'message': '登录成功',
          'session': {
            'isAuthenticated': true,
            'userId': '90001',
            'nickname': '法硕新考生',
            'businessType': 'fashuo',
            'deviceId': 'dev-test-01',
          },
        };
      case 'sync_get_summary':
      case 'sync_flush_now':
        return {'pendingCount': 0, 'failedCount': 0, 'isSyncing': false};
      case 'sync_list_pending':
        return [];
      case 'session_navbar_express':
        return {
          'businessType': businessType.toJson(),
          'title': '2026 国家统一法律职业资格考试',
          'motto': '每天进步一点点，法考必过！',
          'countdownDays': 88,
          'shortcuts': [],
        };
      case 'qb_lobby':
        return {
          'businessType': businessType.toJson(),
          'tabs': ['fakaoObjective1'],
          'subjects': [
            {
              'id': 's1',
              'name': '民法',
              'totalCount': 100,
              'doneCount': 45,
              'isSubjective': false,
            },
          ],
        };
      case 'qb_smart_volume_filters':
        return {
          'subjects': [],
          'years': [],
          'questionTypes': [],
          'difficulties': [],
        };
      case 'pb_stats':
        return {
          'businessType': businessType.toJson(),
          'wrongCount': 12,
          'favoriteCount': 8,
          'noteCount': 5,
          'historyCount': 19,
          'totalDoneCount': 320,
          'accuracyRate': 82.5,
          'wrongRemovalRule': 'never',
        };
      case 'study_today_tasks':
        return [
          {
            'id': 't1',
            'title': '民法总则精讲第 3 讲',
            'courseTitle': '2026 民法系统班',
            'status': 'unlearned',
          },
        ];
      case 'exp_list':
        return {
          'records': [
            {
              'id': 'e1',
              'title': '在职四个月高分通过法考主客观经验总结',
              'authorName': '上岸学长',
              'scoreBadge': '客观215 / 主观128',
              'readCount': 1280,
              'likeCount': 96,
              'isLiked': false,
            },
          ],
          'total': 1,
          'pageNum': 1,
          'pageSize': 20,
          'hasMore': false,
        };
      case 'cache_get_stats':
      case 'cache_clear':
        return {
          'statuteVersion': '2026.1',
          'statuteArticleCount': 4200,
          'cachedQuestionCount': 30,
          'cachedWareCount': 2,
          'dbSizeBytes': 1048576,
        };
      case 'exercise_get_paper':
        final paperId = params?['paper_or_catalog_id']?.toString() ??
            params?['paper_id']?.toString() ??
            'p-1';
        if (paperId == 'sub1') {
          return {
            'paperId': 'sub1',
            'title': '2026 主观题案例专项',
            'businessType': 'fakao',
            'isSubjective': true,
            'totalCount': 1,
            'questions': [
              {
                'id': 'sq1',
                'kind': 'caseAnalysis',
                'materialHtml': '<p>甲向乙借款100万元，丙提供一般保证。</p>',
                'stemHtml': '<p>请结合案情回答下列问题。</p>',
                'subQuestions': [
                  {
                    'id': 'sub-a',
                    'index': 1,
                    'promptHtml': '<p>丙是否享有先诉抗辩权？</p>',
                    'maxScore': 10.0,
                  },
                ],
              },
            ],
          };
        }
        if (paperId == 'sub-single') {
          return {
            'paperId': 'sub-single',
            'title': '2026 无子问主观题专项',
            'businessType': 'fakao',
            'isSubjective': true,
            'totalCount': 1,
            'questions': [
              {
                'id': 'sq-main-1',
                'kind': 'caseAnalysis',
                'materialHtml': '<p>甲未经乙同意将乙寄存的画作卖与善意第三人丙。</p>',
                'stemHtml': '<p>请论述丙能否善意取得该画作所有权。</p>',
                'correctAnswer': '<p>符合《民法典》第311条善意取得要件。</p>',
                'analysisHtml': '<p>须满足无权处分、善意、合理价格与交付要件。</p>',
                'subQuestions': [],
              },
            ],
          };
        }
        if (paperId == 'p1') {
          return {
            'paperId': 'p1',
            'title': '2026 民法高频真题',
            'businessType': 'fakao',
            'isSubjective': false,
            'totalCount': 2,
            'questions': [
              {
                'id': 'q1',
                'kind': 'singleChoice',
                'sourceName': '2025 法考真题',
                'stemHtml': '<p>下列哪项属于善意取得要件？</p>',
                'options': [
                  {'key': 'A', 'contentHtml': '受让人善意'},
                  {'key': 'B', 'contentHtml': '无偿取得'},
                ],
                'correctAnswer': 'A',
                'analysisHtml': '<p>依据《民法典》第311条，须有偿且善意。</p>',
                'knowledgePoints': ['善意取得', '物权变动'],
                'globalAccuracy': 78.0,
                'mostWrongOption': 'B',
              },
              {
                'id': 'q2',
                'kind': 'multiChoice',
                'stemHtml': '<p>下列哪些属于要约邀请？</p>',
                'options': [
                  {'key': 'A', 'contentHtml': '拍卖公告'},
                  {'key': 'B', 'contentHtml': '招标公告'},
                ],
                'correctAnswer': 'AB',
                'analysisHtml': '<p>拍卖公告与招标公告均属要约邀请。</p>',
              },
            ],
          };
        }
        return {
          'paperId': 'p-1',
          'recordId': 'rec-1',
          'title': '民法客观测试卷',
          'isSubjective': false,
          'elapsedSecs': 10,
          'questions': [
            {
              'id': 'q-1',
              'kind': 'singleChoice',
              'stemHtml': '<p>测试题干</p>',
              'options': [
                {'key': 'A', 'contentHtml': '选项A'},
                {'key': 'B', 'contentHtml': '选项B'},
              ],
              'correctAnswer': 'A',
            },
          ],
        };
      case 'exercise_save_answer':
        return {'pendingCount': 0, 'failedCount': 0, 'isSyncing': false};
      case 'exercise_submit_paper':
      case 'exercise_get_report':
        final req = (params?['request'] ?? params?['req']) as Map<String, dynamic>?;
        final pid = req?['paperId']?.toString() ?? 'p-1';
        if (pid == 'p1') {
          return {
            'recordId': 'rec-1',
            'paperId': 'p1',
            'title': '2026 民法高频真题',
            'totalCount': 2,
            'answeredCount': 1,
            'correctCount': 1,
            'wrongCount': 1,
            'accuracy': 50.0,
            'elapsedSecs': 42,
            'items': [
              {
                'questionId': 'q1',
                'index': 1,
                'userAnswer': 'A',
                'correctAnswer': 'A',
                'isCorrect': true,
              },
              {
                'questionId': 'q2',
                'index': 2,
                'userAnswer': '',
                'correctAnswer': 'AB',
                'isCorrect': false,
              },
            ],
          };
        }
        return {
          'recordId': 'rec-1',
          'paperId': pid,
          'title': '民法客观测试卷',
          'totalCount': 1,
          'answeredCount': 1,
          'correctCount': 1,
          'wrongCount': 0,
          'accuracy': 100.0,
          'elapsedSecs': 15,
          'score': 10.0,
          'maxScore': 10.0,
          'items': [
            {
              'questionId': 'q-1',
              'index': 1,
              'userAnswer': 'A',
              'correctAnswer': 'A',
              'isCorrect': true,
            },
          ],
        };
      case 'pb_list_by_knowledge':
        return [
          {
            'id': 'grp-1',
            'questionTypeId': '101',
            'name': '民法总则',
            'count': 1,
            'children': [],
          },
        ];
      case 'pb_detail_by_knowledge':
        return {
          'records': [
            {
              'id': 'q-wrong-1',
              'kind': 'singleChoice',
              'stemHtml': '<p>错题示例</p>',
              'options': [
                {'key': 'A', 'contentHtml': '选项A'},
              ],
              'correctAnswer': 'A',
              'userAnswer': 'B',
            },
          ],
          'total': 1,
          'pageNum': 1,
          'pageSize': 30,
          'hasMore': false,
        };
      case 'pb_delete_wrong_question':
        return null;
      case 'qb_report_overview':
        return {
          'businessType': businessType.toJson(),
          'user': {
            'nickname': '青梅考生',
            'joinedDays': 45,
            'totalAnswered': 420,
            'accuracyPercent': 78.5,
            'totalElapsedSecs': 3600,
          },
          'periodStats': {
            'totalAnswered': 75,
            'correctCount': 60,
            'wrongCount': 15,
            'accuracyPercent': 80.0,
          },
          'masteryTop10': [
            {
              'catalogId': 'cat-101',
              'title': '刑法总则',
              'masteryPercent': 80.0,
            },
          ],
          'distributionTop3': [
            {'title': '刑法总则', 'doneCount': 40, 'totalCount': 50},
          ],
          'chapterTabs': [
            {'questionTypeId': '101', 'catalogId': 'root-101', 'name': '真题'},
          ],
        };
      case 'qb_report_chapters':
        return [
          {
            'catalogId': 'cat-101',
            'questionTypeId': '101',
            'title': '刑法总则',
            'totalAnswered': 40,
            'masteryPercent': 68.0,
            'accuracyPercent': 62.5,
          },
        ];
      case 'law_check_version':
      case 'law_sync_statutes':
        return {'version': '2026.1', 'totalLaws': 12, 'totalArticles': 4200};
      case 'law_get_tree':
        return [
          {
            'id': 'cat-civil',
            'title': '民商法类',
            'nodeType': 0,
            'children': [
              {
                'id': 'law-civil-code',
                'title': '中华人民共和国民法典',
                'nodeType': 1,
                'articleCount': 1260,
                'children': [],
              },
            ],
          },
        ];
      case 'law_get_articles':
        return [
          {
            'id': 'art-1',
            'lawId': 'law-civil-code',
            'lawTitle': '中华人民共和国民法典',
            'articleNo': '第一条',
            'content': '为了保护民事主体的合法权益，调整民事关系...',
          },
        ];
      case 'law_recite_stats':
        return {
          'totalCards': 100,
          'graspedCount': 40,
          'notGraspedCount': 20,
          'unlearnedCount': 40,
          'todayReviewed': 8,
          'weekTrend': [3, 5, 8, 2, 6, 4, 8],
        };
      case 'law_recite_subjects':
        return [
          {'subjectId': 's-1', 'subjectName': '刑法学', 'totalCards': 50},
        ];
      case 'law_recite_cards':
        return [];
      case 'study_qa_unread':
        return {'hasUnread': true, 'unreadCount': 2};
      case 'study_qa_subjects':
        return [
          {'subjectId': 'sub-1', 'subjectName': '刑法', 'businessType': 'fakao'},
        ];
      case 'study_qa_list':
        return {
          'records': [
            {
              'id': 'qa-1',
              'title': '正当防卫与紧急避险的界限是什么？',
              'contentHtml': '<p>老师好，请区分二者</p>',
              'subjectName': '刑法',
              'replyCount': 1,
              'isResolved': true,
              'isCollected': false,
            },
          ],
          'total': 1,
          'pageNum': 1,
          'pageSize': 20,
          'hasMore': false,
        };
      case 'study_qa_detail':
        return {
          'parent': {
            'id': 'qa-1',
            'title': '正当防卫与紧急避险的界限是什么？',
            'contentHtml': '<p>老师好，请区分二者</p>',
            'subjectName': '刑法',
            'isResolved': true,
          },
          'replies': [
            {
              'id': 'ans-1',
              'authorName': '张老师',
              'authorRole': '刑法教研',
              'roleCode': 3,
              'showComment': 0,
              'contentHtml': '<p>主要区别在于危险来源与损害对象。</p>',
            },
          ],
          'btnStyle': 3,
          'showButton': true,
          'isClosed': false,
          'thankMessages': ['谢谢老师！'],
        };
      case 'study_qa_toggle_collect':
        return null;
      case 'study_notice_groups':
        return [
          {'groupId': 'sys', 'title': '系统通知', 'unreadCount': 1},
        ];
      case 'quiz_types':
        return [
          {'id': 'topic', 'name': '随堂测试'},
          {'id': 'daily', 'name': '每日打卡'},
        ];
      case 'quiz_subjects':
        return [
          {'id': 'sub-1', 'name': '刑法'},
        ];
      case 'quiz_task_statuses':
        return [
          {'status': '2', 'label': '未打卡'},
          {'status': '3', 'label': '已打卡'},
        ];
      case 'quiz_sku_list':
        return [
          {'skuId': 'sku-1', 'productId': 'prod-1', 'name': '2026全程班'},
        ];
      case 'quiz_list':
        return {
          'records': [
            {
              'id': 'qz-1',
              'paperId': 'p-1',
              'title': '刑法总则随堂测',
              'subjectName': '刑法',
              'questionCount': 20,
              'doneCount': 10,
            },
          ],
          'total': 1,
          'pageNum': 1,
          'pageSize': 20,
          'hasMore': false,
        };
      case 'quiz_book_records':
        return {
          'records': [
            {
              'id': 'br-1',
              'title': '刑法总则随堂测',
              'subjectName': '刑法',
              'wrongCount': 3,
            },
          ],
          'total': 1,
          'wrongDedupTotal': 9,
          'pageNum': 1,
          'pageSize': 20,
          'hasMore': false,
        };
      case 'suji_overview':
        return {
          'sumAnswerNum': 180,
          'todayAnswerNum': 15,
          'accuracyPercent': 86.5,
          'faultNum': 6,
          'collectNum': 4,
          'noteNum': 2,
          'questionTypeId': '301',
          'catalogs': [
            {
              'id': '3100',
              'questionTypeId': '301',
              'title': '刑法速记',
              'totalCount': 60,
              'doneCount': 20,
              'hasChildren': true,
            },
          ],
        };
      case 'course_daily_questions':
        return {
          'header': {
            'productId': 'prod-88',
            'skuId': 'sku-88',
            'productName': '2026民法系统班',
            'skuName': '尊享班',
          },
          'today': {
            'id': 'dq-1',
            'questionHtml': '<p>简述善意取得的构成要件。</p>',
            'answerCount': 38,
            'isAnswered': false,
          },
          'past': {
            'records': [
              {
                'id': 'dq-0',
                'questionHtml': '<p>简述表见代理的构成要件。</p>',
                'answerCount': 99,
                'isAnswered': true,
              },
            ],
            'total': 1,
            'pageNum': 1,
            'pageSize': 10,
            'hasMore': false,
          },
        };
      case 'course_package_detail':
        return {
          'packageId': 'pkg1',
          'courseId': 'c1',
          'title': '2026 民法系统精讲班',
          'totalLessons': 12,
          'learnedLessons': 4,
          'chapters': [],
        };
      case 'course_lesson_play_info':
        return {
          'lessonId': params?['lesson_id'] ?? 'l1',
          'title': '第 1 讲 民法总则概述',
          'playUrl': 'https://example.com/demo.mp4',
          'durationSecs': 1800,
          'lastPlayPosition': 120,
          'hasBuy': true,
        };
      case 'course_ai_summary':
        return {'fileId': 'f1', 'knowledgeNodes': []};
      case 'course_play_rank':
        return {'period': 'daily', 'entries': []};
      case 'course_report_heartbeat':
        return null;
      case 'study_schedule_cards':
        return {'date': '2026-12-31', 'statuses': [], 'items': []};
      case 'study_get_diagnostics':
        return {'hasPlan': false, 'businessType': businessType.toJson(), 'stages': []};
      case 'qb_past_exams':
      case 'qb_smart_volumes':
      case 'qb_selected_cases':
      case 'law_search_offline':
      case 'course_main_videos':
      case 'course_lesson_wares':
      case 'course_after_class_exercises':
      case 'study_schedule_week':
      case 'study_schedule_month':
      case 'study_diagnostic_questions':
      case 'exp_category_tabs':
      case 'news_categories':
      case 'news_hot_tags':
        return [];
      case 'course_my_list':
      case 'course_open_list':
      case 'course_list_notes':
      case 'study_watch_history':
      case 'study_qa_collect_list':
      case 'study_notices_list':
      case 'news_list':
      case 'pb_practice_history':
      case 'qb_search_questions':
        return {
          'records': [],
          'total': 0,
          'pageNum': 1,
          'pageSize': 20,
          'hasMore': false,
        };
      default:
        return {};
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _syncCtrl.close();
  }
}
