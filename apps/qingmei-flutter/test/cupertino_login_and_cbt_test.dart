import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingmei/core/models/models.dart';
import 'package:qingmei/core/state/app_providers.dart';
import 'package:qingmei/core/theme/cupertino_theme.dart';
import 'package:qingmei/cupertino/pages/auth/cupertino_login_page.dart';
import 'package:qingmei/cupertino/pages/cbt/cupertino_cbt_exercise_page.dart';
import 'package:qingmei/cupertino/widgets/cupertino_answer_sheet.dart';
import 'package:qingmei/cupertino/widgets/cupertino_window_titlebar.dart';

import 'helpers/fake_transport.dart';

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

        final fake = FakeQingMeiTransport(
          authenticated: false,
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
        expect(fake.countCalls('auth_send_sms'), 2);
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

        final fake = FakeQingMeiTransport(
          authenticated: false,
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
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

        final fake = FakeQingMeiTransport(
          authenticated: true,
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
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

        expect(find.byType(CupertinoWindowTitleBar), findsOneWidget);
        expect(find.byType(CupertinoAnswerSheetGrid), findsOneWidget);
        expect(find.text('第 1 题'), findsOneWidget);
        expect(find.text('单选题'), findsOneWidget);
        expect(find.text('法条'), findsOneWidget);
        expect(find.text('外观'), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);

        await tester.tap(find.text('A'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('查看解析'));
        await tester.pumpAndSettle();

        expect(find.text('回答正确'), findsOneWidget);
        expect(find.text('善意取得'), findsOneWidget);

        await tester.tap(find.text('外观'));
        await tester.pumpAndSettle();
        expect(find.text('外观与字号'), findsOneWidget);
        expect(find.text('风格五（深色夜览）'), findsOneWidget);
        await tester.tap(find.text('风格五（深色夜览）'));
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(CupertinoIcons.xmark_circle_fill));
        await tester.pumpAndSettle();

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

        final fake = FakeQingMeiTransport(
          authenticated: true,
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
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
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fake = FakeQingMeiTransport(
          authenticated: true,
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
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

        tester.view.physicalSize = const Size(960, 780);
        await tester.pumpAndSettle();
        expect(find.text('案情材料'), findsOneWidget);
        expect(find.text('第 1 问'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'P0-13 regression: Single-prompt subjective question preserves answer on submit & reveals analysis',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final fake = FakeQingMeiTransport(
          authenticated: true,
          storedPrefs: const ClientPreferences(
            uiDesignStyle: UiDesignStyle.cupertino,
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
            child: CupertinoApp(
              theme: QingMeiCupertinoTheme.build(UiThemeMode.light),
              home: const CupertinoCbtExercisePage(
                paperId: 'sub-single',
                title: '2026 无子问主观题专项',
                isSubjective: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        const userText = '丙构成善意取得，依据民法典第311条。';
        await tester.enterText(find.byType(CupertinoTextField).first, userText);
        await tester.pump();

        // Immediately submit (before 650ms debounce expires) -> must flush draft & send full text
        await tester.tap(find.text('交卷').first);
        await tester.pumpAndSettle();
        expect(find.textContaining('已作答 1/1 题'), findsOneWidget);

        await tester.tap(find.byType(CupertinoDialogAction).last);
        await tester.pumpAndSettle();

        expect(fake.countCalls('exercise_save_answer'), greaterThanOrEqualTo(1));
        expect(fake.countCalls('exercise_submit_paper'), 1);
        final submitParams = fake.lastParamsFor('exercise_submit_paper');
        final req = (submitParams?['request'] ?? submitParams?['req'])
            as Map<String, dynamic>?;
        final answers = (req?['answers'] as List?) ?? const [];
        expect(answers.length, 1);
        final firstAnswer = answers.first as Map<String, dynamic>;
        expect(firstAnswer['questionId'], 'sq-main-1');
        expect(firstAnswer['answer'], userText);

        // Switch to review mode and verify reference answer & analysis are shown
        await tester.tap(find.text('查看题目解析'));
        await tester.pumpAndSettle();
        expect(find.text('参考答案'), findsOneWidget);
        expect(find.text('解析'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
