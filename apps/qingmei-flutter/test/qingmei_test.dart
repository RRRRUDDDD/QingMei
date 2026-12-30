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
import 'package:qingmei/widgets/app_shell.dart';

/// Deterministic in-memory fake transport for headless Flutter widget & unit tests.
class FakeQingMeiTransport implements QingMeiTransport {
  final StreamController<SyncQueueSummary> _syncCtrl =
      StreamController<SyncQueueSummary>.broadcast();
  final List<String> invokedMethods = [];
  ClientPreferences storedPrefs = const ClientPreferences();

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
}
