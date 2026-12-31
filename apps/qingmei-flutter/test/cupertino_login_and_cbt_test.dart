import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingmei/core/ffi/qingmei_ffi.dart';
import 'package:qingmei/core/models/models.dart';
import 'package:qingmei/core/state/app_providers.dart';
import 'package:qingmei/core/theme/cupertino_theme.dart';
import 'package:qingmei/cupertino/pages/auth/cupertino_login_page.dart';
import 'package:qingmei/cupertino/pages/cbt/cupertino_cbt_exercise_page.dart';
import 'package:qingmei/cupertino/widgets/cupertino_answer_sheet.dart';
import 'package:qingmei/cupertino/widgets/cupertino_window_titlebar.dart';

class _FakeTransport implements QingMeiTransport {
  final StreamController<SyncQueueSummary> _syncCtrl =
      StreamController<SyncQueueSummary>.broadcast();
  final List<String> invokedMethods = [];
  ClientPreferences storedPrefs = const ClientPreferences(
    uiDesignStyle: UiDesignStyle.cupertino,
  );
  bool authenticated;

  _FakeTransport({this.authenticated = false});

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
          'isAuthenticated': authenticated,
          'userId': authenticated ? '10001' : null,
          'nickname': authenticated ? '青梅考生' : null,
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
        return {
          'success': true,
          'riskControlRequired': false,
          'message': '验证码已发送',
        };
      case 'sync_get_summary':
      case 'sync_flush_now':
        return {'pendingCount': 0, 'failedCount': 0, 'isSyncing': false};
      case 'exercise_get_paper':
        if (params?['paper_id'] == 'sub1') {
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
      case 'exercise_save_answer':
        return {'ok': true};
      case 'exercise_submit_paper':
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
  group('CupertinoLoginPage UI & Flow Tests', () {
    testWidgets(
      'Desktop Windows titlebar mode renders single header (no duplicate back button) & QR/SMS flows work',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 840);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fake = _FakeTransport(authenticated: false);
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
                forceShowWindowsTitleBarForTest: true,
                captchaDialogLauncher: (
                  context, {
                  required region,
                  required sceneId,
                  required prefix,
                  scriptUrl,
                  hintMessage,
                }) async {
                  captchaCount += 1;
                  return 'captcha-ok';
                },
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));

        expect(find.byType(CupertinoWindowTitleBar), findsOneWidget);
        expect(find.byType(CupertinoNavigationBar), findsNothing);
        expect(find.text('稍后登录'), findsNothing);
        expect(find.text('返回首页'), findsOneWidget);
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
        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Phone viewport uses CupertinoNavigationBar without overflow in dark mode',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fake = _FakeTransport(authenticated: false);
        final container = ProviderContainer(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: CupertinoApp(
              theme: QingMeiCupertinoTheme.build(UiThemeMode.dark),
              home: const CupertinoLoginPage(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byType(CupertinoNavigationBar), findsOneWidget);
        expect(find.text('登录青梅'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('CupertinoCbtExercisePage UI & Interaction Tests', () {
    testWidgets(
      'Desktop Windows mode renders single unified bar, right answer-sheet rail, appearance modal, and review mode',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fake = _FakeTransport(authenticated: true);
        final container = ProviderContainer(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: CupertinoApp(
              theme: QingMeiCupertinoTheme.build(UiThemeMode.dark),
              home: const CupertinoCbtExercisePage(
                paperId: 'p1',
                title: '2026 民法高频真题',
                forceShowWindowsTitleBarForTest: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Single unified Windows titlebar + desktop right answer-sheet rail
        expect(find.byType(CupertinoWindowTitleBar), findsOneWidget);
        expect(find.byType(CupertinoAnswerSheetGrid), findsOneWidget);
        expect(find.text('第 1 题'), findsOneWidget);
        expect(find.text('单选题'), findsOneWidget);
        expect(find.text('法条'), findsOneWidget);
        expect(find.text('外观'), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);

        // Select option A and reveal analysis
        await tester.tap(find.text('A'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('查看解析'));
        await tester.pumpAndSettle();

        expect(find.text('回答正确'), findsOneWidget);
        expect(find.text('善意取得'), findsOneWidget);

        // Open Appearance & Font modal and switch to Theme 5 (dark night mode)
        await tester.tap(find.text('外观'));
        await tester.pumpAndSettle();
        expect(find.text('外观与字号'), findsOneWidget);
        expect(find.text('风格五（深色夜览）'), findsOneWidget);
        await tester.tap(find.text('风格五（深色夜览）'));
        await tester.pumpAndSettle();

        // Close modal via close button icon
        await tester.tap(find.byIcon(CupertinoIcons.xmark_circle_fill));
        await tester.pumpAndSettle();

        // Submit paper -> Report Summary -> switch back to Review Mode
        await tester.tap(find.text('交卷').first);
        await tester.pumpAndSettle();
        expect(find.text('确认交卷'), findsOneWidget);
        await tester.tap(find.byType(CupertinoDialogAction).last);
        await tester.pumpAndSettle();

        expect(find.text('50.0%'), findsOneWidget);
        expect(find.text('查看题目解析'), findsOneWidget);

        await tester.tap(find.text('查看题目解析'));
        await tester.pumpAndSettle();
        expect(find.text('成绩单'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Phone viewport 360x780 renders compact header cleanly without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fake = _FakeTransport(authenticated: true);
        final container = ProviderContainer(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: CupertinoApp(
              theme: QingMeiCupertinoTheme.build(UiThemeMode.light),
              home: const CupertinoCbtExercisePage(
                paperId: 'p1',
                title: '2026 民法高频真题',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(CupertinoWindowTitleBar), findsNothing);
        expect(find.text('第 1 题'), findsOneWidget);
        expect(find.text('上一题'), findsOneWidget);
        expect(find.text('下一题'), findsOneWidget);
        expect(find.text('交卷'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Subjective mode renders cleanly on both Phone segmented view and Pad split view',
      (tester) async {
        // Phone compact subjective view
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fake = _FakeTransport(authenticated: true);
        final container = ProviderContainer(
          overrides: [qingMeiTransportProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: CupertinoApp(
              theme: QingMeiCupertinoTheme.build(UiThemeMode.light),
              home: const CupertinoCbtExercisePage(
                paperId: 'sub1',
                title: '2026 主观题案例专项',
                isSubjective: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('案情材料'), findsOneWidget);
        expect(find.text('作答与 AI 批改'), findsOneWidget);
        await tester.tap(find.text('作答与 AI 批改'));
        await tester.pumpAndSettle();
        expect(find.text('第 1 问'), findsOneWidget);
        expect(find.text('AI 批改'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Pad / wide dual-pane subjective view
        tester.view.physicalSize = const Size(960, 780);
        await tester.pumpAndSettle();
        expect(find.text('案情材料'), findsOneWidget);
        expect(find.text('第 1 问'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
