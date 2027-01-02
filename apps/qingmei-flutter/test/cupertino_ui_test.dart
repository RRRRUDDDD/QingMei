import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;
import 'package:qingmei/app.dart';
import 'package:qingmei/core/models/models.dart';
import 'package:qingmei/core/state/app_providers.dart';
import 'package:qingmei/core/theme/cupertino_theme.dart';
import 'package:qingmei/core/theme/qingmei_theme.dart';
import 'package:qingmei/core/webview/webview_env.dart';
import 'package:qingmei/cupertino/pages/auth/cupertino_login_page.dart';
import 'package:qingmei/cupertino/pages/laws/cupertino_laws_recite_page.dart';
import 'package:qingmei/cupertino/pages/personal_bank/cupertino_personal_bank_page.dart';
import 'package:qingmei/cupertino/pages/selected_case/cupertino_selected_case_page.dart';
import 'package:qingmei/cupertino/pages/study/cupertino_qa_page.dart';
import 'package:qingmei/cupertino/widgets/cupertino_app_shell.dart';
import 'package:qingmei/cupertino/widgets/cupertino_lesson_player.dart';
import 'package:qingmei/cupertino/widgets/cupertino_toast.dart';
import 'package:qingmei/widgets/lesson_player_widget.dart'
    show QingMeiLessonPlayerController;

import 'helpers/fake_transport.dart';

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

    test(
      'QingMeiCupertinoTheme maps three brightness states with Apple systemBlue',
      () {
        final sys = QingMeiCupertinoTheme.build(UiThemeMode.system);
        final light = QingMeiCupertinoTheme.build(UiThemeMode.light);
        final dark = QingMeiCupertinoTheme.build(UiThemeMode.dark);

        expect(sys.brightness, isNull);
        expect(light.brightness, Brightness.light);
        expect(dark.brightness, Brightness.dark);
        expect(light.primaryColor, CupertinoColors.systemBlue);
        expect(dark.primaryColor, CupertinoColors.systemBlue);
      },
    );

    testWidgets(
      'Live hot-switch Material 3 <-> Cupertino preserves /settings route without error',
      (tester) async {
        final fake = FakeQingMeiTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.material,
          ),
        );
        addTearDown(fake.dispose);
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

        await container
            .read(preferencesProvider.notifier)
            .setUiDesignStyle(UiDesignStyle.cupertino);
        await tester.pumpAndSettle();

        expect(find.byType(CupertinoApp), findsOneWidget);
        expect(find.byType(MaterialApp), findsNothing);
        expect(find.text('界面风格'), findsOneWidget);
        expect(fake.storedPrefs.uiDesignStyle, UiDesignStyle.cupertino);
        expect(tester.takeException(), isNull);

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
      FakeQingMeiTransport fake, {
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

    testWidgets(
      'Phone 360x780 renders CupertinoNavigationBar & 5-Tab CupertinoTabBar',
      (tester) async {
        final fake = FakeQingMeiTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
          ),
        );
        addTearDown(fake.dispose);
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
      },
    );

    testWidgets(
      'Pad 820x1180 renders compact sidebar rail without CupertinoTabBar',
      (tester) async {
        final fake = FakeQingMeiTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
          ),
        );
        addTearDown(fake.dispose);
        await pumpCupertinoApp(tester, const Size(820, 1180), fake);

        expect(find.byType(CupertinoTabBar), findsNothing);
        expect(find.text('全部'), findsOneWidget);
        expect(find.text('设置'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Short landscape Pad 820x420 collapsed rail scrolls cleanly without RenderFlex overflow',
      (tester) async {
        final fake = FakeQingMeiTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
          ),
        );
        addTearDown(fake.dispose);
        await pumpCupertinoApp(tester, const Size(820, 420), fake);

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Desktop 1440x900 renders translucent titlebar, 17-item sidebar, collapse & Spotlight',
      (tester) async {
        final fake = FakeQingMeiTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
          ),
        );
        addTearDown(fake.dispose);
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

        await tester.tap(find.text('Ctrl+K'));
        await tester.pumpAndSettle();
        expect(find.text('切换浅色/深色/系统'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Cupertino Full 23-Route Smoke & Login Flow Tests', () {
    const all23Routes = <String>[
      '/',
      '/login',
      '/exercise/p1?title=TestPaper',
      '/question-bank',
      '/data-report',
      '/personal-bank',
      '/laws-recite',
      '/selected-case',
      '/search-question',
      '/settings',
      '/courses',
      '/course/pkg1?title=DemoCourse',
      '/course/pkg1/daily-question?skuId=sku-88&title=DemoCourse',
      '/course/pkg1/lesson/l1?title=DemoLesson&skuId=sku-1&startPos=90&isLive=true',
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

    testWidgets(
      'All 23 routes render cleanly in pure Cupertino mode without exceptions',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 840);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        for (final route in all23Routes) {
          final fake = FakeQingMeiTransport(
            storedPrefs: const ClientPreferences(
              uiDesignStyle: UiDesignStyle.cupertino,
            ),
          );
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
          await tester.pumpWidget(const SizedBox.shrink());
          container.dispose();
          await fake.dispose();
        }
      },
    );

    testWidgets(
      'CupertinoLoginPage preserves QR countdown and auto-resends SMS after captcha',
      (tester) async {
        final fake = FakeQingMeiTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
          ),
        );
        addTearDown(fake.dispose);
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
        expect(fake.countCalls('auth_send_sms'), 2);
        expect(find.textContaining('重发'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Cupertino P0/P1 Regression Tests', () {
    testWidgets(
      'P0-12: CupertinoQaPage detail modal fetches study_qa_detail exactly once (no microtask storm)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fake = FakeQingMeiTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
          ),
        );
        addTearDown(fake.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
            child: CupertinoApp(
              theme: QingMeiCupertinoTheme.build(UiThemeMode.light),
              home: const CupertinoPageScaffold(child: CupertinoQaPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('正当防卫与紧急避险的界限是什么？'), findsOneWidget);
        await tester.tap(find.text('正当防卫与紧急避险的界限是什么？'));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 300));

        expect(fake.countCalls('study_qa_detail'), 1);
        expect(find.text('编辑原问'), findsOneWidget);
        expect(find.text('感谢并结束'), findsOneWidget);
        expect(find.text('继续追问'), findsOneWidget);
        expect(find.text('评价'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'P0-14: Consecutive showCupertinoToast calls never leave a toast permanently stuck',
      (tester) async {
        late BuildContext hostCtx;
        await tester.pumpWidget(
          CupertinoApp(
            theme: QingMeiCupertinoTheme.build(UiThemeMode.light),
            home: CupertinoPageScaffold(
              child: Builder(
                builder: (ctx) {
                  hostCtx = ctx;
                  return const Center(child: Text('ToastHost'));
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        showCupertinoToast(
          hostCtx,
          '第一条提示',
          duration: const Duration(milliseconds: 400),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('第一条提示'), findsOneWidget);

        // Immediately trigger a second toast before the first expires
        showCupertinoToast(
          hostCtx,
          '第二条提示',
          duration: const Duration(milliseconds: 400),
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('第一条提示'), findsNothing);
        expect(find.text('第二条提示'), findsOneWidget);

        // After the second toast duration elapses, it must cleanly disappear
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('第二条提示'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'P0-15: CupertinoLessonPlayerWidget binds controller seekTo and emits non-ended heartbeat on dispose',
      (tester) async {
        final ctrl = QingMeiLessonPlayerController();
        final positions = <int>[];
        final heartbeats = <(int, int, bool)>[];
        const info = LessonPlayInfo(
          lessonId: 'L-CUP',
          title: 'Cupertino 播放测试',
          fileId: '387702300000000222',
          psign: 'jwt',
          lastPlayPosition: 90,
          durationSecs: 1200,
        );

        await tester.pumpWidget(
          ProviderScope(
            child: CupertinoApp(
              theme: QingMeiCupertinoTheme.build(UiThemeMode.light),
              home: CupertinoPageScaffold(
                child: CupertinoLessonPlayerWidget(
                  playInfo: info,
                  controller: ctrl,
                  onPositionChanged: positions.add,
                  onHeartbeat: ({
                    required positionSecs,
                    required durationSecs,
                    required playbackRate,
                    required isPaused,
                    required isEnded,
                    required viewTimeMs,
                  }) {
                    heartbeats.add((positionSecs, durationSecs, isEnded));
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('01:30 / 20:00'), findsOneWidget);

        // External AI timestamp seek via QingMeiLessonPlayerController.seekTo
        await ctrl.seekTo(240);
        await tester.pumpAndSettle();
        expect(find.text('04:00 / 20:00'), findsOneWidget);
        expect(positions.last, 240);
        expect(ctrl.currentPositionSecs, 240);

        // Dispose must emit heartbeat with pos=240, dur=1200, isEnded=false
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(heartbeats, isNotEmpty);
        expect(heartbeats.last.$1, 240);
        expect(heartbeats.last.$2, 1200);
        expect(heartbeats.last.$3, isFalse);
      },
    );

    testWidgets(
      'P0-16: CupertinoQuestionBankPage forwards practiceSettings (count/excludeDone/onlyWrong) into exercise route',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fake = FakeQingMeiTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
          ),
        );
        addTearDown(fake.dispose);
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
            child: const QingMeiApp(
              skipBootstrap: true,
              initialLocation: '/question-bank',
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.textContaining('出题 '));
        await tester.pumpAndSettle();
        expect(find.text('出题设置'), findsOneWidget);

        // Toggle "跳过已做题目" and "仅刷错题"
        final switches = find.byType(CupertinoSwitch);
        expect(switches, findsNWidgets(2));
        await tester.tap(switches.at(0));
        await tester.tap(switches.at(1));
        await tester.pumpAndSettle();

        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();

        // Launch exercise from subject card
        await tester.tap(find.text('刷题').first);
        await tester.pumpAndSettle();

        final paperParams = fake.lastParamsFor('exercise_get_paper');
        final settings = paperParams?['settings'] as Map<String, dynamic>?;
        expect(settings, isNotNull);
        expect(settings!['excludeDone'], isTrue);
        expect(settings['onlyWrong'], isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'P0-18: Captcha URL whitelist sanitizes untrusted URLs and navigation policies enforce allowed hosts',
      () {
        expect(
          QingMeiWebViewEnv.sanitizeAliyunCaptchaScriptUrl(
            'https://o.alicdn.com/captcha-frontend/aliyunCaptcha/AliyunCaptcha.js',
          ),
          'https://o.alicdn.com/captcha-frontend/aliyunCaptcha/AliyunCaptcha.js',
        );
        expect(
          QingMeiWebViewEnv.sanitizeAliyunCaptchaScriptUrl(
            'http://o.alicdn.com/captcha-frontend/aliyunCaptcha/AliyunCaptcha.js',
          ),
          QingMeiWebViewEnv.defaultAliyunCaptchaScriptUrl,
        );
        expect(
          QingMeiWebViewEnv.sanitizeAliyunCaptchaScriptUrl(
            'https://evil.example.com/malicious.js',
          ),
          QingMeiWebViewEnv.defaultAliyunCaptchaScriptUrl,
        );
        expect(
          QingMeiWebViewEnv.sanitizeAliyunCaptchaScriptUrl(
            'https://user:pass@o.alicdn.com/evil.js',
          ),
          QingMeiWebViewEnv.defaultAliyunCaptchaScriptUrl,
        );
        expect(
          QingMeiWebViewEnv.sanitizeAliyunCaptchaScriptUrl('javascript:alert(1)'),
          QingMeiWebViewEnv.defaultAliyunCaptchaScriptUrl,
        );

        expect(
          QingMeiWebViewEnv.isAllowedCaptchaNavigation(
            Uri.parse('http://127.0.0.1:45678/token/index.html'),
            loopbackPort: 45678,
          ),
          isTrue,
        );
        expect(
          QingMeiWebViewEnv.isAllowedCaptchaNavigation(
            Uri.parse('https://evil.example.com/phish'),
            loopbackPort: 45678,
          ),
          isFalse,
        );
        expect(
          QingMeiWebViewEnv.isAllowedPlayerNavigation(
            Uri.parse('https://cdn.jsdelivr.net/npm/hls.js'),
            loopbackPort: 45678,
          ),
          isTrue,
        );
        expect(
          QingMeiWebViewEnv.isAllowedPlayerNavigation(
            Uri.parse('https://evil.example.com/redirect'),
            loopbackPort: 45678,
          ),
          isFalse,
        );
      },
    );

    testWidgets(
      'P0-19: CupertinoLawsRecitePage refreshes law tree after sync, shows phone sync button & reacts to exam switch',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        var synced = false;
        final fake = FakeQingMeiTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
          ),
          overrides: {
            'law_get_tree': (_, _) => synced
                ? [
                    {
                      'id': 'cat-civil',
                      'title': '民商法类',
                      'nodeType': 0,
                      'children': [],
                    },
                  ]
                : <dynamic>[],
            'law_sync_statutes': (_, _) {
              synced = true;
              return {'version': '2026.2', 'totalLaws': 1, 'totalArticles': 10};
            },
          },
        );
        addTearDown(fake.dispose);
        final container = ProviderContainer(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: CupertinoApp(
              theme: QingMeiCupertinoTheme.build(UiThemeMode.light),
              home: const CupertinoPageScaffold(
                child: CupertinoLawsRecitePage(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('暂无法条目录树'), findsOneWidget);
        expect(find.text('同步'), findsOneWidget);
        final treeCallsBeforeSync = fake.countCalls('law_get_tree');

        await tester.tap(find.text('同步'));
        await tester.pumpAndSettle();

        expect(fake.countCalls('law_sync_statutes'), 1);
        expect(fake.countCalls('law_get_tree'), greaterThan(treeCallsBeforeSync));
        expect(find.text('民商法类'), findsOneWidget);

        // Switching business type reloads recite data
        final reciteCallsBefore = fake.countCalls('law_recite_subjects');
        container.read(sessionProvider.notifier).state = const AuthSessionInfo(
          isAuthenticated: true,
          businessType: BusinessType.fashuo,
        );
        await tester.pumpAndSettle();
        expect(
          fake.countCalls('law_recite_subjects'),
          greaterThan(reciteCallsBefore),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Router skuId/specId compatibility passes specId & startPos to CupertinoLessonPlayerPage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fake = FakeQingMeiTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
          ),
        );
        addTearDown(fake.dispose);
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
            child: const QingMeiApp(
              skipBootstrap: true,
              initialLocation:
                  '/course/pkg1/lesson/l1?skuId=sku-legacy-99&startPos=180&isLive=true&title=Demo',
            ),
          ),
        );
        await tester.pumpAndSettle();

        final playParams = fake.lastParamsFor('course_lesson_play_info');
        expect(playParams?['sku_id'], 'sku-legacy-99');
        expect(find.text('03:00 / 30:00'), findsAtLeastNWidgets(1));
        expect(find.text('进入直播间'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Material & Cupertino parity contract: PersonalBank wrong delete & SelectedCase Fashuo guard',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        // 1. CupertinoPersonalBankPage supports wrong-redo and single wrong deletion
        final fakePb = FakeQingMeiTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
          ),
        );
        addTearDown(fakePb.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [qingMeiTransportProvider.overrideWithValue(fakePb)],
            child: CupertinoApp(
              theme: QingMeiCupertinoTheme.build(UiThemeMode.light),
              home: const CupertinoPageScaffold(
                child: CupertinoPersonalBankPage(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('错题整组重刷'), findsOneWidget);
        await tester.tap(find.byIcon(CupertinoIcons.trash).first);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(CupertinoDialogAction).last);
        await tester.pumpAndSettle();
        expect(fakePb.invokedMethods, contains('pb_delete_wrong_question'));

        // 2. CupertinoSelectedCasePage guards Fashuo mode identically to Material SelectedCasePage
        final fakeSc = FakeQingMeiTransport(
          businessType: BusinessType.fashuo,
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
          ),
        );
        addTearDown(fakeSc.dispose);
        final container = ProviderContainer(
          overrides: [qingMeiTransportProvider.overrideWithValue(fakeSc)],
        );
        addTearDown(container.dispose);
        container.read(sessionProvider.notifier).state = const AuthSessionInfo(
          isAuthenticated: true,
          businessType: BusinessType.fashuo,
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: CupertinoApp(
              theme: QingMeiCupertinoTheme.build(UiThemeMode.light),
              home: const CupertinoPageScaffold(
                child: CupertinoSelectedCasePage(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('精选案例仅适用于法考主观题'), findsOneWidget);
        expect(find.text('切换至法考'), findsOneWidget);

        // 3. Cross-style contract test over QingMeiApp for both Material and Cupertino
        for (final style in UiDesignStyle.values) {
          final fakeStyle = FakeQingMeiTransport(
            storedPrefs: ClientPreferences(uiDesignStyle: style),
          );
          final c = ProviderContainer(
            overrides: [qingMeiTransportProvider.overrideWithValue(fakeStyle)],
          );
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: c,
              child: const QingMeiApp(
                skipBootstrap: true,
                initialLocation: '/selected-case',
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            fakeStyle.invokedMethods,
            contains('qb_selected_cases'),
            reason: 'SelectedCase contract failed for $style',
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          c.dispose();
          await fakeStyle.dispose();
        }
      },
    );
  });

  group('UI Performance, Theme Caching & Zero-Ghosting Tab Switching Tests', () {
    test(
      'Cupertino & core/player modules strictly avoid package:flutter/material.dart and material_ui imports',
      () {
        final forbiddenPatterns = <RegExp>[
          RegExp(r'''import\s+['"]package:flutter/material\.dart['"]'''),
          RegExp(r'''import\s+['"]package:material_ui/'''),
          RegExp(r'''export\s+['"]package:flutter/material\.dart['"]'''),
          RegExp(r'''export\s+['"]package:material_ui/'''),
        ];

        for (final dirPath in <String>['lib/cupertino', 'lib/core/player']) {
          final dir = Directory(dirPath);
          expect(dir.existsSync(), isTrue, reason: 'Missing directory $dirPath');
          final dartFiles = dir
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'))
              .toList();
          expect(dartFiles, isNotEmpty, reason: 'No Dart files in $dirPath');
          for (final file in dartFiles) {
            final content = file.readAsStringSync();
            for (final pattern in forbiddenPatterns) {
              expect(
                pattern.hasMatch(content),
                isFalse,
                reason:
                    '${file.path} violates Cupertino purity by importing/exporting Material UI',
              );
            }
          }
        }
      },
    );

    test('Material & Cupertino theme factories return cached identical instances',
        () {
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

        final fake = FakeQingMeiTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
          ),
        );
        addTearDown(fake.dispose);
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

        final initialExpressCalls = fake.countCalls('session_navbar_express');
        expect(initialExpressCalls, 1);

        await tester.tap(find.text('题库').first);
        await tester.pumpAndSettle();
        final qbLobbyCallsAfterFirstVisit = fake.countCalls('qb_lobby');

        await tester.tap(find.text('工作台').first);
        await tester.pumpAndSettle();
        expect(
          fake.countCalls('session_navbar_express'),
          initialExpressCalls,
        );

        await tester.tap(find.text('题库').first);
        await tester.pumpAndSettle();
        expect(fake.countCalls('qb_lobby'), qbLobbyCallsAfterFirstVisit);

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

        final fake = FakeQingMeiTransport(
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.material,
          ),
        );
        addTearDown(fake.dispose);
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

        final initialExpressCalls = fake.countCalls('session_navbar_express');
        expect(initialExpressCalls, 1);

        await tester.tap(find.text('题库').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('工作台').first);
        await tester.pumpAndSettle();

        expect(
          fake.countCalls('session_navbar_express'),
          initialExpressCalls,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
