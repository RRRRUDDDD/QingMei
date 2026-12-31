import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingmei/app.dart';
import 'package:qingmei/core/ffi/qingmei_api.dart';
import 'package:qingmei/core/ffi/qingmei_ffi.dart';
import 'package:qingmei/core/models/models.dart';
import 'package:qingmei/core/state/app_providers.dart';
import 'package:qingmei/core/theme/qingmei_theme.dart';
import 'package:qingmei/features/auth/aliyun_captcha_dialog.dart';
import 'package:qingmei/features/auth/login_page.dart';
import 'package:qingmei/features/cbt/cbt_exercise_page.dart';
import 'package:qingmei/features/courses/daily_question_page.dart';
import 'package:qingmei/features/discover/quizzes_page.dart';
import 'package:qingmei/features/laws/laws_recite_page.dart';
import 'package:qingmei/features/personal_bank/personal_bank_page.dart';
import 'package:qingmei/features/question_bank/data_report_page.dart';
import 'package:qingmei/features/selected_case/selected_case_page.dart';
import 'package:qingmei/features/study/qa_page.dart';
import 'package:qingmei/widgets/app_shell.dart';
import 'package:qingmei/widgets/lesson_player_widget.dart';

/// Deterministic in-memory fake transport for headless Flutter widget & unit tests.
class FakeQingMeiTransport implements QingMeiTransport {
  final StreamController<SyncQueueSummary> _syncCtrl =
      StreamController<SyncQueueSummary>.broadcast();
  final List<String> invokedMethods = [];
  final List<Map<String, dynamic>?> invokedParams = [];
  ClientPreferences storedPrefs = const ClientPreferences();

  @override
  Stream<SyncQueueSummary> get syncEvents => _syncCtrl.stream;

  @override
  Future<void> initialize(String appDataDir) async {}

  @override
  Future<dynamic> invoke(String method, [Map<String, dynamic>? params]) async {
    invokedMethods.add(method);
    invokedParams.add(params);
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
          'isAuthenticated': true,
          'userId': '10001',
          'nickname': '青梅考生',
          'businessType': 'fakao',
          'deviceId': 'dev-test-01',
        };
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
        return {
          'pendingCount': 0,
          'failedCount': 0,
          'isSyncing': false,
        };
      case 'session_navbar_express':
        return {
          'businessType': 'fakao',
          'title': '2026 国家统一法律职业资格考试',
          'motto': '每天进步一点点，法考必过！',
          'countdownDays': 88,
          'shortcuts': [],
        };
      case 'pb_stats':
        return {
          'businessType': 'fakao',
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
      case 'sync_list_pending':
        return [];
      case 'session_get_business_types':
        return ['fakao', 'fashuo'];
      case 'exercise_get_paper':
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
        return {
          'recordId': 'rec-1',
          'paperId': 'p-1',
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
      // --- Module 1: Data Report ---
      case 'qb_report_overview':
        return {
          'businessType': 'fakao',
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
      // --- Module 2: Law Tree & Recite ---
      case 'law_check_version':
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
      // --- Module 3: QA Full Interactions ---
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
      // --- Module 4: Quiz Advanced ---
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
      // --- Module 5A: Suji ---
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
      // --- Module 5B: Course Daily Question ---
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
      default:
        return {};
    }
  }

  @override
  Future<void> dispose() async {
    await _syncCtrl.close();
  }
}

void main() {
  group('FFI Codec & DTO Roundtrip Tests', () {
    test('FfiCodec encodes params and decodes success / error envelopes', () {
      expect(FfiCodec.encodeParams(null), '{}');
      expect(FfiCodec.encodeParams({}), '{}');
      expect(
        FfiCodec.encodeParams({'business_type': 'fakao', 'page_num': 1}),
        '{"business_type":"fakao","page_num":1}',
      );

      final okData = FfiCodec.decodeEnvelope(
        '{"ok":true,"data":{"uiThemeMode":"dark","sidebarCollapsed":true,"cbtTheme":"theme2"}}',
      );
      final prefs = ClientPreferences.fromJson(Map<String, dynamic>.from(okData as Map));
      expect(prefs.uiThemeMode, UiThemeMode.dark);
      expect(prefs.sidebarCollapsed, true);
      expect(prefs.cbtTheme, CbtTheme.theme2);

      expect(
        () => FfiCodec.decodeEnvelope(
          '{"ok":false,"error":{"code":"SESSION_EXPIRED","message":"登录已失效","sessionExpired":true,"riskControlRequired":false}}',
        ),
        throwsA(
          isA<ApiErrorDto>()
              .having((e) => e.code, 'code', 'SESSION_EXPIRED')
              .having((e) => e.sessionExpired, 'sessionExpired', true),
        ),
      );
    });

    test('Native Windows FFI DLL roundtrip (prefs & QR) when library is present', () async {
      if (!Platform.isWindows) return;
      final dllFile = File('windows/native/qingmei_ffi.dll');
      if (!dllFile.existsSync()) return;

      final transport = NativeFfiTransport();
      final tempDir = await Directory.systemTemp.createTemp('qingmei_flutter_ffi_test_');
      try {
        final api = QingMeiApi(transport);
        await api.initialize(tempDir.path);

        final initial = await api.prefsGet();
        expect(initial.uiThemeMode, UiThemeMode.system);

        await api.prefsSave(initial.copyWith(
          uiThemeMode: UiThemeMode.dark,
          sidebarCollapsed: true,
          cbtTheme: CbtTheme.theme3,
        ));
        final reloaded = await api.prefsGet();
        expect(reloaded.uiThemeMode, UiThemeMode.dark);
        expect(reloaded.sidebarCollapsed, true);
        expect(reloaded.cbtTheme, CbtTheme.theme3);

        final qr = await api.authFetchQr();
        expect(qr.qrContent, contains('zhumavip.com'));
        expect(qr.expiresInSecs, 120);
      } finally {
        await transport.dispose();
        try {
          if (tempDir.existsSync()) {
            await tempDir.delete(recursive: true);
          }
        } catch (_) {
          // Static Rust SQLite handle inside qingmei_ffi.dll remains open until process exit on Windows.
        }
      }
    });
  });

  group('QingMei MD3 × NotebookLM Three-State Theme & CBT Palette Tests', () {
    test('Light & Dark themes match QingMei Jade Teal & NotebookLM surface tokens', () {
      final light = QingMeiTheme.light();
      final dark = QingMeiTheme.dark();

      expect(light.useMaterial3, isTrue);
      expect(dark.useMaterial3, isTrue);
      expect(light.colorScheme.primary, const Color(0xFF006A60));
      expect(dark.colorScheme.primary, const Color(0xFF7FD5C7));

      final lightExt = light.extension<QingMeiColors>()!;
      final darkExt = dark.extension<QingMeiColors>()!;
      expect(lightExt.canvas, const Color(0xFFEFF4F3));
      expect(lightExt.surfacePaper, const Color(0xFFFFFFFF));
      expect(darkExt.canvas, const Color(0xFF0E1413));
      expect(darkExt.surfacePaper, const Color(0xFF161D1C));

      // All 5 CBT palettes exist and remain independent of UI theme mode
      final palettes = CbtTheme.values.map(CbtThemePalette.of).toList();
      expect(palettes.length, 5);
      expect(palettes.map((p) => p.background).toSet().length, 5);
      expect(CbtThemePalette.of(CbtTheme.theme5).isDark, isTrue);
      expect(CbtThemePalette.of(CbtTheme.theme2).isDark, isFalse);
    });

    testWidgets('Three-state UiThemeMode switches MaterialApp.themeMode and persists',
        (tester) async {
      final fake = FakeQingMeiTransport();
      final container = ProviderContainer(
        overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const QingMeiApp(skipBootstrap: true, initialLocation: '/settings'),
        ),
      );
      await tester.pumpAndSettle();

      MaterialApp app() => tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app().themeMode, ThemeMode.system);

      await container.read(preferencesProvider.notifier).setUiThemeMode(UiThemeMode.dark);
      await tester.pumpAndSettle();
      expect(app().themeMode, ThemeMode.dark);
      expect(fake.storedPrefs.uiThemeMode, UiThemeMode.dark);

      await container.read(preferencesProvider.notifier).setUiThemeMode(UiThemeMode.light);
      await tester.pumpAndSettle();
      expect(app().themeMode, ThemeMode.light);
      expect(fake.storedPrefs.uiThemeMode, UiThemeMode.light);
    });
  });

  group('Three-Device Viewport Breakpoint Adaptive Shell Tests', () {
    Future<void> pumpAtSize(
      WidgetTester tester,
      Size size,
      FakeQingMeiTransport fake, {
      bool forceWindowsTitleBar = false,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
          child: QingMeiApp(
            skipBootstrap: true,
            forceShowWindowsTitleBarForTest: forceWindowsTitleBar,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Phone 360x780 renders 5-Tab NavigationBar without overflow', (tester) async {
      final fake = FakeQingMeiTransport();
      await pumpAtSize(tester, const Size(360, 780), fake);

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);
      expect(find.text('工作台'), findsWidgets);
      expect(find.text('题库'), findsWidgets);
      expect(find.text('课程'), findsWidgets);
      expect(find.text('错题本'), findsWidgets);
      expect(find.text('法条'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Pad 820x1180 & 1180x820 renders 80dp NavigationRail', (tester) async {
      final fake = FakeQingMeiTransport();
      await pumpAtSize(tester, const Size(820, 1180), fake);
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(tester.takeException(), isNull);

      await pumpAtSize(tester, const Size(1180, 820), fake);
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Desktop 1440x900 renders custom titlebar, collapsible sidebar & Ctrl+K palette',
        (tester) async {
      final fake = FakeQingMeiTransport();
      await pumpAtSize(
        tester,
        const Size(1440, 900),
        fake,
        forceWindowsTitleBar: true,
      );

      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('核心学习'), findsOneWidget);
      expect(find.text('学习中心'), findsOneWidget);
      expect(find.text('拓展与工具'), findsOneWidget);
      expect(find.text('Ctrl+K'), findsOneWidget);
      expect(kAllNavDestinations.length, 17);

      // Collapse sidebar to 80dp NavigationRail
      await tester.tap(find.byTooltip('折叠侧栏'));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(fake.storedPrefs.sidebarCollapsed, isTrue);

      // Open Ctrl+K command palette via titlebar pill
      await tester.tap(find.text('Ctrl+K'));
      await tester.pumpAndSettle();
      expect(find.text('切换浅色/深色/系统'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Zhuma Login Flow Optimizations', () {
    test('Phone normalization, safe redirect sanitization, and Aliyun Captcha HTML builder', () {
      expect(normalizeZhumaMobile(' 138 0013-8000 '), '13800138000');
      expect(normalizeZhumaMobile('+86 13800138000'), '13800138000');

      expect(sanitizeLoginRedirect('/courses'), '/courses');
      expect(sanitizeLoginRedirect('/course/123?title=abc'), '/course/123?title=abc');
      expect(sanitizeLoginRedirect('/login'), '/');
      expect(sanitizeLoginRedirect('https://evil.example'), '/');
      expect(sanitizeLoginRedirect('//evil.example'), '/');
      expect(sanitizeLoginRedirect(null), '/');

      final html = buildAliyunCaptchaHtml(
        region: 'cn',
        sceneId: '134iaoa7',
        prefix: 'tc2dox',
        scriptUrl: 'https://o.alicdn.com/captcha-frontend/aliyunCaptcha/AliyunCaptcha.js',
        isDark: false,
      );
      expect(html, contains('window.AliyunCaptchaConfig'));
      expect(html, contains('window.initAliyunCaptcha'));
      expect(html, contains('slideStyle'));
      expect(html, contains('rem: remScale'));
      expect(html, contains('134iaoa7'));
      expect(html, contains('tc2dox'));
      expect(html, contains('captchaVerifyCallback'));
    });

    testWidgets('QR countdown stays visible on 30028 waiting and SMS captcha auto-resends',
        (tester) async {
      final fake = FakeQingMeiTransport();
      final container = ProviderContainer(
        overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      var captchaLaunched = 0;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: QingMeiTheme.light(),
            home: LoginPage(
              captchaDialogLauncher: (
                context, {
                required region,
                required sceneId,
                required prefix,
                scriptUrl,
                hintMessage,
              }) async {
                captchaLaunched += 1;
                expect(region, 'cn');
                expect(sceneId, '134iaoa7');
                expect(prefix, 'tc2dox');
                return 'verified-aliyun-param-token';
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));

      // QR poll returned 30028 ("扫码登录未登录！"), yet countdown MUST remain visible!
      expect(fake.invokedMethods, contains('auth_poll_qr'));
      expect(find.textContaining('二维码有效期还剩'), findsOneWidget);
      expect(find.text('扫码登录未登录！'), findsNothing);

      // Switch to SMS tab -> QR polling pauses
      await tester.tap(find.text('手机验证码登录'));
      await tester.pumpAndSettle();
      final pollsBeforeSms =
          fake.invokedMethods.where((m) => m == 'auth_poll_qr').length;
      await tester.pump(const Duration(seconds: 3));
      final pollsAfterSms =
          fake.invokedMethods.where((m) => m == 'auth_poll_qr').length;
      expect(pollsAfterSms, pollsBeforeSms);

      // Enter formatted phone number and tap "获取验证码" -> auto-launches captcha and resends
      await tester.enterText(find.byType(TextField).first, '138 0013 8000');
      await tester.tap(find.text('获取验证码'));
      await tester.pumpAndSettle();

      expect(captchaLaunched, 1);
      expect(
        fake.invokedMethods.where((m) => m == 'auth_send_sms').length,
        2,
      );
      expect(find.textContaining('重发'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Unified InAppWebView Lesson & Teacher Player Tests', () {
    test('LessonPlayInfo.fromTeacherVideoSign maps encrypted VOD and direct URLs', () {
      final vodSign = const TeacherVideoSignInfo(
        appId: '1256142582',
        fileId: '387702300000000999',
        t: '6953a100',
        us: 'nonce_abc',
        sign: 'sig_xyz',
        title: '刑法总论真题解析',
        durationSecs: 420,
      );
      final vodInfo = LessonPlayInfo.fromTeacherVideoSign(
        vodSign,
        questionId: 'q100',
      );
      expect(vodInfo.isEncryptedTencentVod, isTrue);
      expect(vodInfo.isDirectStream, isFalse);
      expect(vodInfo.isPlayable, isTrue);
      expect(vodInfo.fileId, '387702300000000999');
      expect(vodInfo.videoSign?.sign, 'sig_xyz');
      expect(vodInfo.title, '刑法总论真题解析');
      expect(vodInfo.durationSecs, 420);

      final directSign = const TeacherVideoSignInfo(
        videoUrl: 'https://cdn.example.com/explain.mp4',
      );
      final directInfo = LessonPlayInfo.fromTeacherVideoSign(
        directSign,
        questionId: 'q101',
      );
      expect(directInfo.isDirectStream, isTrue);
      expect(directInfo.isEncryptedTencentVod, isFalse);
      expect(directInfo.isPlayable, isTrue);
      expect(directInfo.title, '名师视频解析');
    });

    test('buildLessonPlayerHtml builds compliant TCPlayer and direct HLS/MP4 payloads', () {
      final vodInfo = const LessonPlayInfo(
        lessonId: 'L1',
        title: '民法精讲第 1 讲',
        appId: '1256142582',
        fileId: '387702300000000888',
        videoSign: TencentVodSign(
          appId: '1256142582',
          t: '6953a100',
          us: 'nonce1',
          sign: 'sig1',
        ),
        psign: 'video.jwt.token',
        audioPsign: 'audio.jwt.token',
        waterMarkDto: WaterMarkDto(
          waterSelfMark: true,
          waterThirdMark: true,
          phone: '138****8000',
        ),
        lastPlayPosition: 95,
        durationSecs: 1800,
        saleModel: 1,
        supportsAudioOnly: true,
      );

      final vodHtml = buildLessonPlayerHtml(vodInfo);
      expect(vodHtml, contains('"mode":"tcplayer"'));
      expect(vodHtml, contains('"fileID":"387702300000000888"'));
      expect(vodHtml, contains('"videoPsign":"video.jwt.token"'));
      expect(vodHtml, contains('"audioPsign":"audio.jwt.token"'));
      expect(vodHtml, contains('v_cube.license'));
      expect(vodHtml, contains('用户138****8000'));
      expect(vodHtml, contains('flutter_inappwebview.callHandler'));
      expect(vodHtml, contains('window.__qmSwitchAudioMode'));

      final directInfo = const LessonPlayInfo(
        lessonId: 'L2',
        title: '公开课直链',
        playUrl: 'https://cdn.example.com/course/stream.m3u8',
        audioUrl: 'https://cdn.example.com/course/audio.mp3',
        supportsAudioOnly: true,
      );
      final directHtml = buildLessonPlayerHtml(
        directInfo,
        audioOnly: true,
        startPositionSecs: 45,
      );
      expect(directHtml, contains('"mode":"direct"'));
      expect(directHtml, contains('stream.m3u8'));
      expect(directHtml, contains('audio.mp3'));
      expect(directHtml, contains('hls.min.js'));
      expect(directHtml, contains('"audioOnly":true'));
      expect(directHtml, contains('"startTime":45'));
    });

    testWidgets('LessonPlayerWidget renders study toolbar, ±15s seek, audio toggle, and compact mode',
        (tester) async {
      final positions = <int>[];
      var insertTapped = 0;
      final ctrl = QingMeiLessonPlayerController();
      final info = const LessonPlayInfo(
        lessonId: 'L3',
        title: '刑法总则第 2 讲',
        fileId: '387702300000000777',
        psign: 'video.jwt',
        audioPsign: 'audio.jwt',
        lastPlayPosition: 60,
        durationSecs: 600,
        supportsAudioOnly: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: QingMeiTheme.light(),
            home: Scaffold(
              body: LessonPlayerWidget(
                playInfo: info,
                controller: ctrl,
                onPositionChanged: positions.add,
                onInsertTimestamp: () => insertTapped += 1,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('01:00 / 10:00'), findsOneWidget);
      expect(find.text('记时间戳'), findsOneWidget);
      expect(find.text('纯音频'), findsOneWidget);

      await tester.tap(find.byTooltip('快进 15 秒'));
      await tester.pumpAndSettle();
      expect(find.text('01:15 / 10:00'), findsOneWidget);
      expect(positions.last, 75);

      await tester.tap(find.byTooltip('后退 15 秒'));
      await tester.pumpAndSettle();
      expect(find.text('01:00 / 10:00'), findsOneWidget);

      await tester.tap(find.text('记时间戳'));
      await tester.pumpAndSettle();
      expect(insertTapped, 1);

      await tester.tap(find.text('纯音频'));
      await tester.pumpAndSettle();
      expect(find.text('纯音频中'), findsOneWidget);

      // Compact mode hides outer study toolbar
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: QingMeiTheme.light(),
            home: Scaffold(
              body: LessonPlayerWidget(
                playInfo: info,
                compact: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('记时间戳'), findsNothing);
      expect(find.byTooltip('快进 15 秒'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('P0 & P1 Client Flow Regression Tests', () {
    testWidgets(
        'CBT post-submit "查看报告" reopens report without calling exercise_submit_paper again',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final fake = FakeQingMeiTransport();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
          child: MaterialApp(
            theme: QingMeiTheme.light(),
            home: const CbtExercisePage(paperId: 'p-1', title: '民法客观测试卷'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap submit -> confirm
      await tester.tap(find.text('交卷'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认交卷').last);
      await tester.pumpAndSettle();

      expect(
        fake.invokedMethods.where((m) => m == 'exercise_submit_paper').length,
        1,
      );
      expect(find.text('成绩报告'), findsOneWidget);

      // Dismiss report modal
      Navigator.of(tester.element(find.text('成绩报告'))).pop();
      await tester.pumpAndSettle();

      // Button now says "查看报告"; tapping it must NOT trigger a 2nd submit
      expect(find.text('查看报告'), findsOneWidget);
      await tester.tap(find.text('查看报告'));
      await tester.pumpAndSettle();

      expect(find.text('成绩报告'), findsOneWidget);
      expect(
        fake.invokedMethods.where((m) => m == 'exercise_submit_paper').length,
        1,
      );
    });

    testWidgets(
        'CBT viewReportOnly invokes exercise_get_report without submitting',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final fake = FakeQingMeiTransport();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
          child: MaterialApp(
            theme: QingMeiTheme.light(),
            home: const CbtExercisePage(
              paperId: 'p-1',
              recordId: 'rec-1',
              viewReportOnly: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(fake.invokedMethods, contains('exercise_get_report'));
      expect(fake.invokedMethods, isNot(contains('exercise_submit_paper')));
      expect(find.text('成绩报告'), findsOneWidget);
    });

    testWidgets(
        'PersonalBank wrong tab renders wrong-redo and deletes single wrong question via pb_delete_wrong_question',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final fake = FakeQingMeiTransport();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
          child: MaterialApp(
            theme: QingMeiTheme.light(),
            home: const Scaffold(body: PersonalBankPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('重刷错题'), findsOneWidget);
      expect(find.byTooltip('删除错题'), findsOneWidget);

      await tester.tap(find.byTooltip('删除错题'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();

      expect(fake.invokedMethods, contains('pb_delete_wrong_question'));
    });

    testWidgets(
        'LessonPlayerWidget emits onHeartbeat on dispose with consistent seconds',
        (tester) async {
      final heartbeats = <(int, int, int, double, bool)>[];
      const info = LessonPlayInfo(
        lessonId: 'L-HB',
        title: '心跳测试课时',
        fileId: '387702300000000111',
        psign: 'jwt',
        lastPlayPosition: 120,
        durationSecs: 1800,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: QingMeiTheme.light(),
            home: Scaffold(
              body: LessonPlayerWidget(
                playInfo: info,
                onHeartbeat: ({
                  required positionSecs,
                  required durationSecs,
                  required playbackRate,
                  required isPaused,
                  required isEnded,
                  required viewTimeMs,
                }) {
                  heartbeats.add((
                    positionSecs,
                    durationSecs,
                    isPaused ? 0 : 1,
                    playbackRate,
                    isEnded,
                  ));
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Unmount widget -> must trigger terminal heartbeat with pos=120, dur=1800
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      expect(heartbeats, isNotEmpty);
      expect(heartbeats.last.$1, 120);
      expect(heartbeats.last.$2, 1800);
      expect(heartbeats.last.$5, isTrue);
    });

    testWidgets('SelectedCasePage guards Fashuo mode with clear Fakao-only notice',
        (tester) async {
      final fake = FakeQingMeiTransport();
      final container = ProviderContainer(
        overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      // Force session to Fashuo
      container.read(sessionProvider.notifier).state = const AuthSessionInfo(
        isAuthenticated: true,
        businessType: BusinessType.fashuo,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: QingMeiTheme.light(),
            home: const Scaffold(body: SelectedCasePage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('精选案例仅适用于法考主观题'), findsOneWidget);
      expect(find.text('切换至法考'), findsOneWidget);
    });
  });

  group('Upstream Core Learning Modules 1–5 Widget Regression Tests', () {
    testWidgets('Module 1: DataReportPage loads overview & chapter drilldown',
        (tester) async {
      final fake = FakeQingMeiTransport();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
          child: MaterialApp(
            theme: QingMeiTheme.light(),
            home: const Scaffold(body: DataReportPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(fake.invokedMethods, contains('qb_report_overview'));
      expect(fake.invokedMethods, contains('qb_report_chapters'));
      expect(find.textContaining('刷题数据报告'), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.text('刑法总则'), findsWidgets);
    });

    testWidgets(
        'Module 2 & 5A: LawsRecitePage renders law catalog tree and Suji practice tab',
        (tester) async {
      final fake = FakeQingMeiTransport();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
          child: MaterialApp(
            theme: QingMeiTheme.light(),
            home: const Scaffold(body: LawsRecitePage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(fake.invokedMethods, contains('law_get_tree'));
      expect(find.text('民商法类'), findsOneWidget);

      await tester.tap(find.text('速记刷题'));
      await tester.pumpAndSettle();

      expect(fake.invokedMethods, contains('suji_overview'));
      expect(find.text('刑法速记'), findsOneWidget);
    });

    testWidgets(
        'Module 3: QaPage opens full interactive thread detail with collect/edit/rate/close',
        (tester) async {
      final fake = FakeQingMeiTransport();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
          child: MaterialApp(
            theme: QingMeiTheme.light(),
            home: const QaPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('正当防卫与紧急避险的界限是什么？'), findsOneWidget);
      await tester.tap(find.text('正当防卫与紧急避险的界限是什么？'));
      await tester.pumpAndSettle();

      expect(fake.invokedMethods, contains('study_qa_detail'));
      expect(find.text('编辑原问'), findsOneWidget);
      expect(find.text('感谢并结束'), findsOneWidget);
      expect(find.text('继续追问'), findsOneWidget);
      expect(find.text('评价'), findsOneWidget);
    });

    testWidgets(
        'Module 4: QuizzesPage renders subject filter & exclusive 4-books modal',
        (tester) async {
      final fake = FakeQingMeiTransport();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
          child: MaterialApp(
            theme: QingMeiTheme.light(),
            home: const Scaffold(body: QuizzesPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(fake.invokedMethods, contains('quiz_subjects'));
      expect(find.text('错题/收藏/笔记'), findsOneWidget);

      await tester.tap(find.text('错题/收藏/笔记'));
      await tester.pumpAndSettle();

      expect(fake.invokedMethods, contains('quiz_book_records'));
      expect(find.text('去重错题共 9 题'), findsOneWidget);
    });

    testWidgets(
        'Module 5B: DailyQuestionPage displays today question and past questions',
        (tester) async {
      final fake = FakeQingMeiTransport();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
          child: MaterialApp(
            theme: QingMeiTheme.light(),
            home: const Scaffold(
              body: CourseDailyQuestionPage(
                packageId: 'prod-88',
                skuId: 'sku-88',
                courseTitle: '2026民法系统班',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(fake.invokedMethods, contains('course_daily_questions'));
      expect(find.text('今日一题'), findsOneWidget);
      expect(find.textContaining('善意取得'), findsOneWidget);
      expect(find.textContaining('表见代理'), findsOneWidget);
    });
  });
}
