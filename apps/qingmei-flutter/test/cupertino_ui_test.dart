import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;
import 'package:qingmei/app.dart';
import 'package:qingmei/core/ffi/qingmei_ffi.dart';
import 'package:qingmei/core/models/models.dart';
import 'package:qingmei/core/state/app_providers.dart';
import 'package:qingmei/core/theme/cupertino_theme.dart';
import 'package:qingmei/core/theme/qingmei_theme.dart';
import 'package:qingmei/cupertino/pages/auth/cupertino_login_page.dart';
import 'package:qingmei/cupertino/widgets/cupertino_app_shell.dart';

class _CupertinoFakeTransport implements QingMeiTransport {
  final StreamController<SyncQueueSummary> _syncCtrl =
      StreamController<SyncQueueSummary>.broadcast();
  final List<String> invokedMethods = [];
  ClientPreferences storedPrefs;

  _CupertinoFakeTransport({
    this.storedPrefs = const ClientPreferences(
      uiDesignStyle: UiDesignStyle.cupertino,
    ),
  });

  @override
  Stream<SyncQueueSummary> get syncEvents => _syncCtrl.stream;

  @override
  Future<void> initialize(String appDataDir) async {}

  @override
  Future<dynamic> invoke(String method, [Map<String, dynamic>? params]) async {
    invokedMethods.add(method);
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
          'deviceId': 'dev-cupertino-01',
        };
      case 'auth_fetch_qr':
        return {
          'qrKey': 'qr-cupertino-123',
          'qrContent': 'https://www.zhumavip.com/scan?k=qr-cupertino-123',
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
            message: '请先完成安全验证',
            riskControlRequired: true,
            captchaRegion: 'cn',
            captchaSceneId: '134iaoa7',
            captchaPrefix: 'tc2dox',
          );
        }
        return {'success': true, 'riskControlRequired': false, 'message': '已发送'};
      case 'sync_get_summary':
      case 'sync_flush_now':
        return {'pendingCount': 0, 'failedCount': 0, 'isSyncing': false};
      case 'sync_list_pending':
        return [];
      case 'session_navbar_express':
        return {
          'businessType': 'fakao',
          'title': '2026 国家统一法律职业资格考试',
          'motto': '每天进步一点点',
          'countdownDays': 88,
          'shortcuts': [],
        };
      case 'qb_lobby':
        return {
          'businessType': 'fakao',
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
      case 'qb_past_exams':
      case 'qb_smart_volumes':
      case 'qb_selected_cases':
      case 'pb_list_by_knowledge':
      case 'law_search_offline':
      case 'law_recite_cards':
      case 'course_main_videos':
      case 'course_lesson_wares':
      case 'course_after_class_exercises':
      case 'study_today_tasks':
      case 'study_schedule_week':
      case 'study_schedule_month':
      case 'study_diagnostic_questions':
      case 'study_qa_subjects':
      case 'quiz_sku_list':
      case 'exp_category_tabs':
      case 'news_categories':
      case 'news_hot_tags':
        return [];
      case 'qb_smart_volume_filters':
        return {'subjects': [], 'years': [], 'questionTypes': [], 'difficulties': []};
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
      case 'exercise_get_paper':
        return {
          'paperId': 'p1',
          'title': '民法精选题',
          'businessType': 'fakao',
          'isSubjective': false,
          'totalCount': 1,
          'questions': [
            {
              'id': 'q1',
              'kind': 'singleChoice',
              'stemHtml': '<p>下列哪项属于善意取得要件？</p>',
              'options': [
                {'key': 'A', 'contentHtml': '受让人善意'},
                {'key': 'B', 'contentHtml': '无偿取得'},
              ],
              'correctAnswer': 'A',
            },
          ],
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
          'lessonId': 'l1',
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
      case 'study_schedule_cards':
        return {'date': '2026-12-31', 'statuses': [], 'items': []};
      case 'study_get_diagnostics':
        return {'hasPlan': false, 'businessType': 'fakao', 'stages': []};
      case 'law_check_version':
        return {'version': '2026.1', 'totalLaws': 120, 'totalArticles': 4200};
      case 'law_recite_stats':
        return {'totalCards': 0, 'graspedCount': 0, 'notGraspedCount': 0, 'unlearnedCount': 0};
      case 'cache_get_stats':
        return {
          'statuteVersion': '2026.1',
          'statuteArticleCount': 4200,
          'cachedQuestionCount': 30,
          'cachedWareCount': 2,
          'dbSizeBytes': 1048576,
        };
      case 'course_my_list':
      case 'course_open_list':
      case 'course_list_notes':
      case 'study_watch_history':
      case 'study_qa_list':
      case 'study_qa_collect_list':
      case 'study_notices_list':
      case 'quiz_list':
      case 'exp_list':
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
    await _syncCtrl.close();
  }
}

void main() {
  group('Cupertino Design System & Live Switching Tests', () {
    test('UiDesignStyle JSON roundtrip & backward-compatible default', () {
      final legacy = ClientPreferences.fromJson(const {'uiThemeMode': 'dark'});
      expect(legacy.uiDesignStyle, UiDesignStyle.material);
      expect(legacy.uiThemeMode, UiThemeMode.dark);

      final cupertino = legacy.copyWith(uiDesignStyle: UiDesignStyle.cupertino);
      final encoded = cupertino.toJson();
      expect(encoded['uiDesignStyle'], 'cupertino');
      expect(
        ClientPreferences.fromJson(encoded).uiDesignStyle,
        UiDesignStyle.cupertino,
      );
    });

    test('QingMeiCupertinoTheme maps three brightness states with Apple systemBlue', () {
      final sys = QingMeiCupertinoTheme.build(UiThemeMode.system);
      final light = QingMeiCupertinoTheme.build(UiThemeMode.light);
      final dark = QingMeiCupertinoTheme.build(UiThemeMode.dark);

      expect(sys.brightness, isNull);
      expect(light.brightness, Brightness.light);
      expect(dark.brightness, Brightness.dark);
      expect(light.primaryColor, CupertinoColors.systemBlue);
      expect(dark.primaryColor, CupertinoColors.systemBlue);
    });

    testWidgets(
      'Live hot-switch Material 3 <-> Cupertino preserves /settings route without error',
      (tester) async {
        final fake = _CupertinoFakeTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.material,
          ),
        );
        final container = ProviderContainer(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const QingMeiApp(
              skipBootstrap: true,
              initialLocation: '/settings',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(MaterialApp), findsOneWidget);
        expect(find.byType(CupertinoApp), findsNothing);

        // Switch live to Cupertino
        await container
            .read(preferencesProvider.notifier)
            .setUiDesignStyle(UiDesignStyle.cupertino);
        await tester.pumpAndSettle();

        expect(find.byType(CupertinoApp), findsOneWidget);
        expect(find.byType(MaterialApp), findsNothing);
        expect(find.text('界面风格'), findsOneWidget);
        expect(fake.storedPrefs.uiDesignStyle, UiDesignStyle.cupertino);
        expect(tester.takeException(), isNull);

        // Switch live back to Material 3
        await container
            .read(preferencesProvider.notifier)
            .setUiDesignStyle(UiDesignStyle.material);
        await tester.pumpAndSettle();

        expect(find.byType(MaterialApp), findsOneWidget);
        expect(find.byType(CupertinoApp), findsNothing);
        expect(find.text('界面风格'), findsOneWidget);
        expect(fake.storedPrefs.uiDesignStyle, UiDesignStyle.material);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Cupertino Three-Device Adaptive Shell Viewport Tests', () {
    Future<void> pumpCupertinoApp(
      WidgetTester tester,
      Size size,
      _CupertinoFakeTransport fake, {
      String initialLocation = '/',
      bool forceWindowsTitleBar = false,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = ProviderContainer(
        overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);
      await container
          .read(preferencesProvider.notifier)
          .setUiDesignStyle(UiDesignStyle.cupertino);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: QingMeiApp(
            skipBootstrap: true,
            initialLocation: initialLocation,
            forceShowWindowsTitleBarForTest: forceWindowsTitleBar,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('Phone 360x780 renders CupertinoNavigationBar & 5-Tab CupertinoTabBar',
        (tester) async {
      final fake = _CupertinoFakeTransport();
      await pumpCupertinoApp(tester, const Size(360, 780), fake);

      expect(find.byType(CupertinoApp), findsOneWidget);
      expect(find.byType(CupertinoNavigationBar), findsOneWidget);
      expect(find.byType(CupertinoTabBar), findsOneWidget);
      expect(find.text('工作台'), findsWidgets);
      expect(find.text('题库'), findsWidgets);
      expect(find.text('课程'), findsWidgets);
      expect(find.text('错题本'), findsWidgets);
      expect(find.text('法条'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Pad 820x1180 renders compact sidebar rail without CupertinoTabBar',
        (tester) async {
      final fake = _CupertinoFakeTransport();
      await pumpCupertinoApp(tester, const Size(820, 1180), fake);

      expect(find.byType(CupertinoTabBar), findsNothing);
      expect(find.text('全部'), findsOneWidget);
      expect(find.text('设置'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'Desktop 1440x900 renders translucent titlebar, 17-item sidebar, collapse & Spotlight',
      (tester) async {
        final fake = _CupertinoFakeTransport();
        await pumpCupertinoApp(
          tester,
          const Size(1440, 900),
          fake,
          forceWindowsTitleBar: true,
        );

        expect(find.byType(CupertinoTabBar), findsNothing);
        expect(find.text('核心学习'), findsOneWidget);
        expect(find.text('学习中心'), findsOneWidget);
        expect(find.text('拓展与工具'), findsOneWidget);
        expect(find.text('Ctrl+K'), findsOneWidget);
        expect(kCupertinoNavDestinations.length, 17);

        // Open Ctrl+K Spotlight modal
        await tester.tap(find.text('Ctrl+K'));
        await tester.pumpAndSettle();
        expect(find.text('切换浅色/深色/系统'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Cupertino Full 21-Route Smoke & Login Flow Tests', () {
    const all21Routes = <String>[
      '/',
      '/login',
      '/exercise/p1?title=TestPaper',
      '/question-bank',
      '/personal-bank',
      '/laws-recite',
      '/selected-case',
      '/search-question',
      '/settings',
      '/courses',
      '/course/pkg1?title=DemoCourse',
      '/course/pkg1/lesson/l1?title=DemoLesson',
      '/schedule',
      '/watch-history',
      '/course-notes',
      '/study-plan',
      '/qa',
      '/notices',
      '/quizzes',
      '/experience',
      '/news',
    ];

    testWidgets('All 21 routes render cleanly in pure Cupertino mode without exceptions',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 840);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      for (final route in all21Routes) {
        final fake = _CupertinoFakeTransport();
        final container = ProviderContainer(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
        );
        await container
            .read(preferencesProvider.notifier)
            .setUiDesignStyle(UiDesignStyle.cupertino);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: QingMeiApp(
              skipBootstrap: true,
              initialLocation: route,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(
          tester.takeException(),
          isNull,
          reason: 'Route $route threw an exception in Cupertino mode',
        );
        container.dispose();
      }
    });

    testWidgets('CupertinoLoginPage preserves QR countdown and auto-resends SMS after captcha',
        (tester) async {
      final fake = _CupertinoFakeTransport();
      final container = ProviderContainer(
        overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      var captchaCount = 0;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: CupertinoApp(
            theme: QingMeiCupertinoTheme.build(UiThemeMode.light),
            home: CupertinoLoginPage(
              captchaDialogLauncher: (
                context, {
                required region,
                required sceneId,
                required prefix,
                scriptUrl,
                hintMessage,
              }) async {
                captchaCount += 1;
                return 'cupertino-captcha-token';
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));

      expect(find.textContaining('二维码有效期还剩'), findsOneWidget);

      await tester.tap(find.text('手机验证码登录'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(CupertinoTextField).first,
        '138 0013 8000',
      );
      await tester.tap(find.text('获取验证码'));
      await tester.pumpAndSettle();

      expect(captchaCount, 1);
      expect(
        fake.invokedMethods.where((m) => m == 'auth_send_sms').length,
        2,
      );
      expect(find.textContaining('重发'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('UI Performance, Theme Caching & Zero-Ghosting Tab Switching Tests', () {
    test('Material & Cupertino theme factories return cached identical instances', () {
      expect(identical(QingMeiTheme.light(), QingMeiTheme.light()), isTrue);
      expect(identical(QingMeiTheme.dark(), QingMeiTheme.dark()), isTrue);
      expect(
        identical(
          QingMeiCupertinoTheme.build(UiThemeMode.system),
          QingMeiCupertinoTheme.build(UiThemeMode.system),
        ),
        isTrue,
      );
      expect(
        identical(
          QingMeiCupertinoTheme.build(UiThemeMode.light),
          QingMeiCupertinoTheme.build(UiThemeMode.light),
        ),
        isTrue,
      );
      expect(
        identical(
          QingMeiCupertinoTheme.build(UiThemeMode.dark),
          QingMeiCupertinoTheme.build(UiThemeMode.dark),
        ),
        isTrue,
      );
    });

    testWidgets(
      'Cupertino desktop tab switching preserves visited tab state without re-fetching FFI',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fake = _CupertinoFakeTransport();
        final container = ProviderContainer(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);
        await container
            .read(preferencesProvider.notifier)
            .setUiDesignStyle(UiDesignStyle.cupertino);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const QingMeiApp(skipBootstrap: true, initialLocation: '/'),
          ),
        );
        await tester.pumpAndSettle();

        final initialExpressCalls = fake.invokedMethods
            .where((m) => m == 'session_navbar_express')
            .length;
        expect(initialExpressCalls, 1);

        // Switch to 题库 (/question-bank)
        await tester.tap(find.text('题库').first);
        await tester.pumpAndSettle();
        final qbLobbyCallsAfterFirstVisit =
            fake.invokedMethods.where((m) => m == 'qb_lobby').length;

        // Switch back to 工作台 (/) -> must reuse cached Home branch (zero extra express calls)
        await tester.tap(find.text('工作台').first);
        await tester.pumpAndSettle();
        expect(
          fake.invokedMethods.where((m) => m == 'session_navbar_express').length,
          initialExpressCalls,
        );

        // Switch back to 题库 -> must reuse cached QuestionBank branch (zero extra qb_lobby calls)
        await tester.tap(find.text('题库').first);
        await tester.pumpAndSettle();
        expect(
          fake.invokedMethods.where((m) => m == 'qb_lobby').length,
          qbLobbyCallsAfterFirstVisit,
        );

        // Ensure opaque surfaces are rendered and zero BackdropFilter remains in shell chrome
        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Material 3 desktop tab switching preserves visited tab state cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fake = _CupertinoFakeTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.material,
          ),
        );
        final container = ProviderContainer(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const QingMeiApp(skipBootstrap: true, initialLocation: '/'),
          ),
        );
        await tester.pumpAndSettle();

        final initialExpressCalls = fake.invokedMethods
            .where((m) => m == 'session_navbar_express')
            .length;
        expect(initialExpressCalls, 1);

        // Switch to 题库 then back to 工作台
        await tester.tap(find.text('题库').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('工作台').first);
        await tester.pumpAndSettle();

        expect(
          fake.invokedMethods.where((m) => m == 'session_navbar_express').length,
          initialExpressCalls,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
