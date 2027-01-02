import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qingmei/app.dart';
import 'package:qingmei/core/ffi/qingmei_api.dart';
import 'package:qingmei/core/ffi/qingmei_ffi.dart';
import 'package:qingmei/core/models/models.dart';
import 'package:qingmei/core/player/player.dart';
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

import 'helpers/fake_transport.dart';

void main() {
  final hasNativeWindowsDll =
      Platform.isWindows && File('windows/native/qingmei_ffi.dll').existsSync();
  final runLiveNetworkTests =
      Platform.environment['RUN_LIVE_NETWORK_TESTS'] == '1';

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
      final prefs =
          ClientPreferences.fromJson(Map<String, dynamic>.from(okData as Map));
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

    test(
      'Native Windows FFI DLL local prefs roundtrip when library is present',
      () async {
        final transport = NativeFfiTransport();
        final tempDir =
            await Directory.systemTemp.createTemp('qingmei_flutter_ffi_test_');
        try {
          final api = QingMeiApi(transport);
          await api.initialize(tempDir.path);

          final initial = await api.prefsGet();
          expect(initial.uiThemeMode, UiThemeMode.system);

          await api.prefsSave(
            initial.copyWith(
              uiThemeMode: UiThemeMode.dark,
              sidebarCollapsed: true,
              cbtTheme: CbtTheme.theme3,
            ),
          );
          final reloaded = await api.prefsGet();
          expect(reloaded.uiThemeMode, UiThemeMode.dark);
          expect(reloaded.sidebarCollapsed, true);
          expect(reloaded.cbtTheme, CbtTheme.theme3);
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
      },
      skip: hasNativeWindowsDll
          ? false
          : 'Native Windows FFI DLL (windows/native/qingmei_ffi.dll) not present',
    );

    test(
      'Native Windows FFI DLL live QR fetch (opt-in via RUN_LIVE_NETWORK_TESTS=1)',
      () async {
        final transport = NativeFfiTransport();
        final tempDir =
            await Directory.systemTemp.createTemp('qingmei_flutter_ffi_net_');
        try {
          final api = QingMeiApi(transport);
          await api.initialize(tempDir.path);
          final qr = await api.authFetchQr();
          expect(qr.qrContent, contains('zhumavip.com'));
          expect(qr.expiresInSecs, 120);
        } finally {
          await transport.dispose();
          try {
            if (tempDir.existsSync()) {
              await tempDir.delete(recursive: true);
            }
          } catch (_) {}
        }
      },
      skip: (hasNativeWindowsDll && runLiveNetworkTests)
          ? false
          : 'Skipped in offline unit test runs (set RUN_LIVE_NETWORK_TESTS=1 with native DLL to enable)',
    );
  });

  group('QingMei MD3 × NotebookLM Three-State Theme & CBT Palette Tests', () {
    test(
      'Light & Dark themes match QingMei Jade Teal & NotebookLM surface tokens',
      () {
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

        final palettes = CbtTheme.values.map(CbtThemePalette.of).toList();
        expect(palettes.length, 5);
        expect(palettes.map((p) => p.background).toSet().length, 5);
        expect(CbtThemePalette.of(CbtTheme.theme5).isDark, isTrue);
        expect(CbtThemePalette.of(CbtTheme.theme2).isDark, isFalse);
      },
    );

    testWidgets(
      'Three-state UiThemeMode switches MaterialApp.themeMode and persists',
      (tester) async {
        final fake = FakeQingMeiTransport();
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

        MaterialApp app() =>
            tester.widget<MaterialApp>(find.byType(MaterialApp));
        expect(app().themeMode, ThemeMode.system);

        await container
            .read(preferencesProvider.notifier)
            .setUiThemeMode(UiThemeMode.dark);
        await tester.pumpAndSettle();
        expect(app().themeMode, ThemeMode.dark);
        expect(fake.storedPrefs.uiThemeMode, UiThemeMode.dark);

        await container
            .read(preferencesProvider.notifier)
            .setUiThemeMode(UiThemeMode.light);
        await tester.pumpAndSettle();
        expect(app().themeMode, ThemeMode.light);
        expect(fake.storedPrefs.uiThemeMode, UiThemeMode.light);
      },
    );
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

    testWidgets('Phone 360x780 renders 5-Tab NavigationBar without overflow',
        (tester) async {
      final fake = FakeQingMeiTransport();
      addTearDown(fake.dispose);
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

    testWidgets('Pad 820x1180 & 1180x820 renders 80dp NavigationRail',
        (tester) async {
      final fake = FakeQingMeiTransport();
      addTearDown(fake.dispose);
      await pumpAtSize(tester, const Size(820, 1180), fake);
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(tester.takeException(), isNull);

      await pumpAtSize(tester, const Size(1180, 820), fake);
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'Desktop 1440x900 renders custom titlebar, collapsible sidebar & Ctrl+K palette',
      (tester) async {
        final fake = FakeQingMeiTransport();
        addTearDown(fake.dispose);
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

        await tester.tap(find.byTooltip('折叠侧栏'));
        await tester.pumpAndSettle();
        expect(find.byType(NavigationRail), findsOneWidget);
        expect(fake.storedPrefs.sidebarCollapsed, isTrue);

        await tester.tap(find.text('Ctrl+K'));
        await tester.pumpAndSettle();
        expect(find.text('切换浅色/深色/系统'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Zhuma Login Flow Optimizations', () {
    test(
      'Phone normalization, safe redirect sanitization, and Aliyun Captcha HTML builder',
      () {
        expect(normalizeZhumaMobile(' 138 0013-8000 '), '13800138000');
        expect(normalizeZhumaMobile('+86 13800138000'), '13800138000');

        expect(sanitizeLoginRedirect('/courses'), '/courses');
        expect(
          sanitizeLoginRedirect('/course/123?title=abc'),
          '/course/123?title=abc',
        );
        expect(sanitizeLoginRedirect('/login'), '/');
        expect(sanitizeLoginRedirect('https://evil.example'), '/');
        expect(sanitizeLoginRedirect('//evil.example'), '/');
        expect(sanitizeLoginRedirect(null), '/');

        final html = buildAliyunCaptchaHtml(
          region: 'cn',
          sceneId: '134iaoa7',
          prefix: 'tc2dox',
          scriptUrl:
              'https://o.alicdn.com/captcha-frontend/aliyunCaptcha/AliyunCaptcha.js',
          isDark: false,
        );
        expect(html, contains('window.AliyunCaptchaConfig'));
        expect(html, contains('window.initAliyunCaptcha'));
        expect(html, contains('slideStyle'));
        expect(html, contains('rem: remScale'));
        expect(html, contains('134iaoa7'));
        expect(html, contains('tc2dox'));
        expect(html, contains('captchaVerifyCallback'));
      },
    );

    testWidgets(
      'QR countdown stays visible on 30028 waiting and SMS captcha auto-resends',
      (tester) async {
        final fake = FakeQingMeiTransport();
        addTearDown(fake.dispose);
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

        expect(fake.invokedMethods, contains('auth_poll_qr'));
        expect(find.textContaining('二维码有效期还剩'), findsOneWidget);
        expect(find.text('扫码登录未登录！'), findsNothing);

        await tester.tap(find.text('手机验证码登录'));
        await tester.pumpAndSettle();
        final pollsBeforeSms = fake.countCalls('auth_poll_qr');
        await tester.pump(const Duration(seconds: 3));
        final pollsAfterSms = fake.countCalls('auth_poll_qr');
        expect(pollsAfterSms, pollsBeforeSms);

        await tester.enterText(find.byType(TextField).first, '138 0013 8000');
        await tester.tap(find.text('获取验证码'));
        await tester.pumpAndSettle();

        expect(captchaLaunched, 1);
        expect(fake.countCalls('auth_send_sms'), 2);
        expect(find.textContaining('重发'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Unified Native media_kit Lesson & Teacher Player Tests', () {
    test(
      'LessonPlayInfo.fromTeacherVideoSign maps encrypted VOD and direct URLs',
      () {
        const vodSign = TeacherVideoSignInfo(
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

        const directSign = TeacherVideoSignInfo(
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
      },
    );

    test(
      'TencentVodResolver PlayInfo v4 URI builder, SimpleAES token injection, headless fallback & watermark text resolution',
      () {
        const vodInfo = LessonPlayInfo(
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

        final psignUri = TencentVodResolver.buildPlayInfoUri(
          appId: vodInfo.appId!,
          fileId: vodInfo.fileId!,
          psign: vodInfo.psign,
        );
        expect(
          psignUri.toString(),
          'https://playvideo.qcloud.com/getplayinfo/v4/1256142582/387702300000000888?psign=video.jwt.token',
        );

        final signUri = TencentVodResolver.buildPlayInfoUri(
          appId: vodInfo.appId!,
          fileId: vodInfo.fileId!,
          videoSign: vodInfo.videoSign,
        );
        expect(signUri.queryParameters['t'], '6953a100');
        expect(signUri.queryParameters['us'], 'nonce1');
        expect(signUri.queryParameters['sign'], 'sig1');

        final tokenized = TencentVodResolver.applySimpleAesDrmToken(
          'https://1256142582.vod2.myqcloud.com/abc/v.f100230.m3u8',
          'drm_tok_1',
        );
        expect(
          tokenized,
          'https://1256142582.vod2.myqcloud.com/abc/voddrm.token.drm_tok_1.v.f100230.m3u8',
        );

        final fallback = TencentVodResolver.headlessFallback(vodInfo);
        expect(fallback.qualities, hasLength(1));
        expect(fallback.audioStreamUrl, isNotEmpty);
        expect(fallback.httpHeaders['Referer'], 'https://www.zhumavip.com/');
        expect(
          LessonWatermarkOverlay.resolveWatermarkText(vodInfo),
          '用户138****8000',
        );

        const directInfo = LessonPlayInfo(
          lessonId: 'L2',
          title: '公开课直链',
          playUrl: 'https://cdn.example.com/course/stream.m3u8',
          audioUrl: 'https://cdn.example.com/course/audio.mp3',
          supportsAudioOnly: true,
        );
        final directFallback = TencentVodResolver.headlessFallback(directInfo);
        expect(directFallback.primaryUrl, contains('stream.m3u8'));
        expect(directFallback.audioStreamUrl, contains('audio.mp3'));
        expect(formatPlaybackSpeed(1.0), '1.0x');
        expect(formatPlaybackSpeed(1.25), '1.25x');
      },
    );

    testWidgets(
      'LessonPlayerWidget renders study toolbar, ±15s seek, audio toggle, and compact mode',
      (tester) async {
        final positions = <int>[];
        var insertTapped = 0;
        final ctrl = QingMeiLessonPlayerController();
        const info = LessonPlayInfo(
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
      },
    );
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
        addTearDown(fake.dispose);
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

        await tester.tap(find.text('交卷'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认交卷').last);
        await tester.pumpAndSettle();

        expect(fake.countCalls('exercise_submit_paper'), 1);
        expect(find.text('成绩报告'), findsOneWidget);

        Navigator.of(tester.element(find.text('成绩报告'))).pop();
        await tester.pumpAndSettle();

        expect(find.text('查看报告'), findsOneWidget);
        await tester.tap(find.text('查看报告'));
        await tester.pumpAndSettle();

        expect(find.text('成绩报告'), findsOneWidget);
        expect(fake.countCalls('exercise_submit_paper'), 1);
      },
    );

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
        addTearDown(fake.dispose);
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
      },
    );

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
        addTearDown(fake.dispose);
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
      },
    );

    testWidgets(
      'LessonPlayerWidget emits onHeartbeat on dispose with consistent seconds and isEnded=false',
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

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        expect(heartbeats, isNotEmpty);
        expect(heartbeats.last.$1, 120);
        expect(heartbeats.last.$2, 1800);
        expect(heartbeats.last.$5, isFalse);
      },
    );

    testWidgets(
      'SelectedCasePage guards Fashuo mode with clear Fakao-only notice',
      (tester) async {
        final fake = FakeQingMeiTransport();
        addTearDown(fake.dispose);
        final container = ProviderContainer(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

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
      },
    );
  });

  group('Upstream Core Learning Modules 1–5 Widget Regression Tests', () {
    testWidgets('Module 1: DataReportPage loads overview & chapter drilldown',
        (tester) async {
      final fake = FakeQingMeiTransport();
      addTearDown(fake.dispose);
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
        addTearDown(fake.dispose);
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
      },
    );

    testWidgets(
      'Module 3: QaPage opens full interactive thread detail with collect/edit/rate/close',
      (tester) async {
        final fake = FakeQingMeiTransport();
        addTearDown(fake.dispose);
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

        expect(fake.countCalls('study_qa_detail'), 1);
        expect(find.text('编辑原问'), findsOneWidget);
        expect(find.text('感谢并结束'), findsOneWidget);
        expect(find.text('继续追问'), findsOneWidget);
        expect(find.text('评价'), findsOneWidget);
      },
    );

    testWidgets(
      'Module 4: QuizzesPage renders subject filter & exclusive 4-books modal',
      (tester) async {
        final fake = FakeQingMeiTransport();
        addTearDown(fake.dispose);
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
      },
    );

    testWidgets(
      'Module 5B: DailyQuestionPage displays today question and past questions',
      (tester) async {
        final fake = FakeQingMeiTransport();
        addTearDown(fake.dispose);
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
      },
    );
  });
}
