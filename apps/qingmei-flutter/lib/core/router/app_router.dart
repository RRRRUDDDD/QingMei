import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPage;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../cupertino/pages/auth/cupertino_login_page.dart';
import '../../cupertino/pages/cbt/cupertino_cbt_exercise_page.dart';
import '../../cupertino/pages/courses/cupertino_course_detail_page.dart';
import '../../cupertino/pages/courses/cupertino_daily_question_page.dart';
import '../../cupertino/pages/courses/cupertino_lesson_player_page.dart';
import '../../cupertino/pages/courses/cupertino_my_courses_page.dart';
import '../../cupertino/pages/discover/cupertino_experience_page.dart';
import '../../cupertino/pages/discover/cupertino_news_page.dart';
import '../../cupertino/pages/discover/cupertino_quizzes_page.dart';
import '../../cupertino/pages/home/cupertino_home_page.dart';
import '../../cupertino/pages/laws/cupertino_laws_recite_page.dart';
import '../../cupertino/pages/personal_bank/cupertino_personal_bank_page.dart';
import '../../cupertino/pages/question_bank/cupertino_data_report_page.dart';
import '../../cupertino/pages/question_bank/cupertino_question_bank_page.dart';
import '../../cupertino/pages/search_question/cupertino_search_question_page.dart';
import '../../cupertino/pages/selected_case/cupertino_selected_case_page.dart';
import '../../cupertino/pages/settings/cupertino_settings_page.dart';
import '../../cupertino/pages/study/cupertino_course_notes_page.dart';
import '../../cupertino/pages/study/cupertino_notices_page.dart';
import '../../cupertino/pages/study/cupertino_qa_page.dart';
import '../../cupertino/pages/study/cupertino_schedule_page.dart';
import '../../cupertino/pages/study/cupertino_study_plan_page.dart';
import '../../cupertino/pages/study/cupertino_watch_history_page.dart';
import '../../cupertino/widgets/cupertino_app_shell.dart';
import '../../features/auth/login_page.dart';
import '../../features/cbt/cbt_exercise_page.dart';
import '../../features/courses/course_detail_page.dart';
import '../../features/courses/daily_question_page.dart';
import '../../features/courses/lesson_player_page.dart';
import '../../features/courses/my_courses_page.dart';
import '../../features/discover/experience_page.dart';
import '../../features/discover/news_page.dart';
import '../../features/discover/quizzes_page.dart';
import '../../features/home/home_page.dart';
import '../../features/laws/laws_recite_page.dart';
import '../../features/personal_bank/personal_bank_page.dart';
import '../../features/question_bank/data_report_page.dart';
import '../../features/question_bank/question_bank_page.dart';
import '../../features/search_question/search_question_page.dart';
import '../../features/selected_case/selected_case_page.dart';
import '../../features/settings/settings_page.dart';
import '../../features/study/course_notes_page.dart';
import '../../features/study/notices_page.dart';
import '../../features/study/qa_page.dart';
import '../../features/study/schedule_page.dart';
import '../../features/study/study_plan_page.dart';
import '../../features/study/watch_history_page.dart';
import '../../widgets/app_shell.dart';
import '../models/common_models.dart';
import '../theme/cupertino_theme.dart';
import '../theme/qingmei_theme.dart';

/// Paints an opaque route background matching the active shell surface and
/// isolates each route into its own GPU repaint layer, eliminating bleed-through
/// / ghosting between outgoing and incoming pages during transitions.
class _OpaqueRouteSurface extends StatelessWidget {
  const _OpaqueRouteSurface({
    required this.style,
    required this.child,
  });

  final UiDesignStyle style;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bg = style == UiDesignStyle.cupertino
        ? context.qmCupertino.groupedBg
        : context.qmColors.surfacePaper;
    return RepaintBoundary(
      child: ColoredBox(
        color: bg,
        child: child,
      ),
    );
  }
}

/// Instant, zero-ghosting page builder for top-level sidebar / bottom-tab routes.
Page<void> _buildTabPage(
  GoRouterState state,
  UiDesignStyle style, {
  required Widget materialChild,
  required Widget cupertinoChild,
}) {
  final child =
      style == UiDesignStyle.cupertino ? cupertinoChild : materialChild;
  return NoTransitionPage<void>(
    key: state.pageKey,
    child: _OpaqueRouteSurface(
      style: style,
      child: child,
    ),
  );
}

/// Opaque pushed-route page builder for hierarchical detail and standalone routes
/// (`/login`, `/exercise/:paperId`, `/course/:packageId`, `/course/:packageId/lesson/:lessonId`).
Page<void> _buildDetailPage(
  GoRouterState state,
  UiDesignStyle style, {
  required Widget materialChild,
  required Widget cupertinoChild,
  bool wrapOpaqueSurface = true,
}) {
  if (style == UiDesignStyle.cupertino) {
    return CupertinoPage<void>(
      key: state.pageKey,
      child: wrapOpaqueSurface
          ? _OpaqueRouteSurface(style: style, child: cupertinoChild)
          : cupertinoChild,
    );
  }
  final wrapped = wrapOpaqueSurface
      ? _OpaqueRouteSurface(style: style, child: materialChild)
      : materialChild;
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: wrapped,
    transitionDuration: const Duration(milliseconds: 140),
    reverseTransitionDuration: const Duration(milliseconds: 140),
    transitionsBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(opacity: curved, child: child);
    },
  );
}

/// Lazy, LRU-bounded branch container for `StatefulShellRoute`:
/// - Unvisited branches are never mounted (zero startup overhead / no eager FFI storms).
/// - Recently visited branches stay alive offstage with paused tickers and excluded focus
///   so switching tabs/sidebar destinations is instant (1 frame) with preserved scroll & data.
/// - Primary 5 branches (`0..4`) are prioritized during LRU eviction to keep core tabs warm.
class _LazyIndexedBranchStack extends StatefulWidget {
  const _LazyIndexedBranchStack({
    required this.currentIndex,
    required this.children,
  });

  final int currentIndex;
  final List<Widget> children;

  @override
  State<_LazyIndexedBranchStack> createState() =>
      _LazyIndexedBranchStackState();
}

class _LazyIndexedBranchStackState extends State<_LazyIndexedBranchStack> {
  static const int _maxCachedBranches = 8;
  static const int _primaryBranchCount = 5;

  final List<int> _lruOrder = <int>[];
  final Set<int> _mountedIndices = <int>{};

  @override
  void initState() {
    super.initState();
    _activateBranch(widget.currentIndex);
  }

  @override
  void didUpdateWidget(covariant _LazyIndexedBranchStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.currentIndex != oldWidget.currentIndex ||
        !_mountedIndices.contains(widget.currentIndex)) {
      _activateBranch(widget.currentIndex);
    }
  }

  void _activateBranch(int index) {
    if (index < 0 || index >= widget.children.length) return;
    _lruOrder.remove(index);
    _lruOrder.add(index);
    _mountedIndices.add(index);

    while (_lruOrder.length > _maxCachedBranches) {
      // Prefer evicting the oldest non-primary inactive branch first.
      int evictIdx = _lruOrder.indexWhere(
        (i) => i != widget.currentIndex && i >= _primaryBranchCount,
      );
      if (evictIdx < 0) {
        evictIdx = _lruOrder.indexWhere((i) => i != widget.currentIndex);
      }
      if (evictIdx < 0) break;
      final removed = _lruOrder.removeAt(evictIdx);
      _mountedIndices.remove(removed);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < widget.children.length; i++)
          if (_mountedIndices.contains(i))
            Offstage(
              key: ValueKey<int>(i),
              offstage: i != widget.currentIndex,
              child: TickerMode(
                enabled: i == widget.currentIndex,
                child: ExcludeFocus(
                  excluding: i != widget.currentIndex,
                  child: IgnorePointer(
                    ignoring: i != widget.currentIndex,
                    child: RepaintBoundary(
                      child: widget.children[i],
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

StatefulShellBranch _tabBranch({
  required String path,
  required UiDesignStyle designStyle,
  required Widget Function() materialBuilder,
  required Widget Function() cupertinoBuilder,
}) {
  return StatefulShellBranch(
    routes: [
      GoRoute(
        path: path,
        pageBuilder: (context, state) => _buildTabPage(
          state,
          designStyle,
          materialChild: materialBuilder(),
          cupertinoChild: cupertinoBuilder(),
        ),
      ),
    ],
  );
}

/// Builds the GoRouter covering all 21 native QingMei pages in either Material 3
/// (`material_ui`) or pure Apple HIG Cupertino (`cupertino_ui`) mode.
GoRouter createQingMeiRouter({
  String initialLocation = '/',
  UiDesignStyle designStyle = UiDesignStyle.material,
  bool forceShowWindowsTitleBarForTest = false,
}) {
  final isCupertino = designStyle == UiDesignStyle.cupertino;
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      // Standalone routes outside the shell (each renders its own opaque Scaffold & TitleBar)
      GoRoute(
        path: '/login',
        pageBuilder: (context, state) {
          final redirect = state.uri.queryParameters['redirect'];
          return _buildDetailPage(
            state,
            designStyle,
            materialChild: LoginPage(redirectTo: redirect),
            cupertinoChild: CupertinoLoginPage(redirectTo: redirect),
            wrapOpaqueSurface: false,
          );
        },
      ),
      GoRoute(
        path: '/exercise/:paperId',
        pageBuilder: (context, state) {
          final paperId =
              Uri.decodeComponent(state.pathParameters['paperId'] ?? '');
          final recordId = state.uri.queryParameters['recordId'];
          final title = state.uri.queryParameters['title'];
          final isSubjective =
              state.uri.queryParameters['subjective'] == 'true';
          final questionTypeId = state.uri.queryParameters['questionTypeId'];
          final kindId =
              int.tryParse(state.uri.queryParameters['kindId'] ?? '');
          final code = int.tryParse(state.uri.queryParameters['code'] ?? '');
          final singleQuestion =
              state.uri.queryParameters['singleQuestion'] == 'true';
          final startYear =
              int.tryParse(state.uri.queryParameters['startYear'] ?? '');
          final endYear =
              int.tryParse(state.uri.queryParameters['endYear'] ?? '');
          final excludeDone =
              state.uri.queryParameters['excludeDone'] == 'true';
          final onlyWrong = state.uri.queryParameters['onlyWrong'] == 'true';
          final deduplicateKnowledge =
              state.uri.queryParameters['deduplicateKnowledge'] == 'true';
          final wrongRedo = state.uri.queryParameters['wrongRedo'] == 'true';
          final groupMode = state.uri.queryParameters['groupMode'];
          final viewReport = state.uri.queryParameters['viewReport'] == 'true';
          final questionCount =
              int.tryParse(state.uri.queryParameters['questionCount'] ?? '');
          return _buildDetailPage(
            state,
            designStyle,
            materialChild: CbtExercisePage(
              paperId: paperId,
              recordId: recordId,
              title: title,
              isSubjective: isSubjective,
              questionTypeId: questionTypeId,
              kindId: kindId,
              code: code,
              singleQuestionMode: singleQuestion,
              questionCount: questionCount,
              startYear: startYear,
              endYear: endYear,
              excludeDone: excludeDone,
              onlyWrong: onlyWrong,
              deduplicateKnowledge: deduplicateKnowledge,
              wrongRedoMode: wrongRedo,
              groupMode: groupMode,
              viewReportOnly: viewReport,
            ),
            cupertinoChild: CupertinoCbtExercisePage(
              paperId: paperId,
              recordId: recordId,
              title: title,
              isSubjective: isSubjective,
              questionTypeId: questionTypeId,
              kindId: kindId,
              code: code,
              singleQuestionMode: singleQuestion,
              questionCount: questionCount,
              startYear: startYear,
              endYear: endYear,
              excludeDone: excludeDone,
              onlyWrong: onlyWrong,
              deduplicateKnowledge: deduplicateKnowledge,
              wrongRedoMode: wrongRedo,
              groupMode: groupMode,
              viewReportOnly: viewReport,
            ),
            wrapOpaqueSurface: false,
          );
        },
      ),

      // Main adaptive shell wrapping the remaining 19 pages
      ShellRoute(
        builder: (context, state, child) {
          if (isCupertino) {
            return CupertinoAppShell(
              currentPath: state.uri.path,
              forceShowWindowsTitleBarForTest: forceShowWindowsTitleBarForTest,
              child: child,
            );
          }
          return QingMeiAppShell(
            currentPath: state.uri.path,
            forceShowWindowsTitleBarForTest: forceShowWindowsTitleBarForTest,
            child: child,
          );
        },
        routes: [
          // 17 top-level destinations with lazy state preservation & instant zero-ghosting switching
          StatefulShellRoute(
            pageBuilder: (context, state, navigationShell) =>
                NoTransitionPage<void>(
              key: state.pageKey,
              child: navigationShell,
            ),
            navigatorContainerBuilder: (context, navigationShell, children) =>
                _LazyIndexedBranchStack(
              currentIndex: navigationShell.currentIndex,
              children: children,
            ),
            branches: [
              // Primary 5 tabs (indices 0..4 — prioritized in LRU cache)
              _tabBranch(
                path: '/',
                designStyle: designStyle,
                materialBuilder: () => const HomePage(),
                cupertinoBuilder: () => const CupertinoHomePage(),
              ),
              _tabBranch(
                path: '/question-bank',
                designStyle: designStyle,
                materialBuilder: () => const QuestionBankPage(),
                cupertinoBuilder: () => const CupertinoQuestionBankPage(),
              ),
              _tabBranch(
                path: '/courses',
                designStyle: designStyle,
                materialBuilder: () => const MyCoursesPage(),
                cupertinoBuilder: () => const CupertinoMyCoursesPage(),
              ),
              _tabBranch(
                path: '/personal-bank',
                designStyle: designStyle,
                materialBuilder: () => const PersonalBankPage(),
                cupertinoBuilder: () => const CupertinoPersonalBankPage(),
              ),
              _tabBranch(
                path: '/laws-recite',
                designStyle: designStyle,
                materialBuilder: () => const LawsRecitePage(),
                cupertinoBuilder: () => const CupertinoLawsRecitePage(),
              ),

              // Secondary 12 destinations (indices 5..16)
              _tabBranch(
                path: '/schedule',
                designStyle: designStyle,
                materialBuilder: () => const SchedulePage(),
                cupertinoBuilder: () => const CupertinoSchedulePage(),
              ),
              _tabBranch(
                path: '/study-plan',
                designStyle: designStyle,
                materialBuilder: () => const StudyPlanPage(),
                cupertinoBuilder: () => const CupertinoStudyPlanPage(),
              ),
              _tabBranch(
                path: '/course-notes',
                designStyle: designStyle,
                materialBuilder: () => const CourseNotesPage(),
                cupertinoBuilder: () => const CupertinoCourseNotesPage(),
              ),
              _tabBranch(
                path: '/watch-history',
                designStyle: designStyle,
                materialBuilder: () => const WatchHistoryPage(),
                cupertinoBuilder: () => const CupertinoWatchHistoryPage(),
              ),
              _tabBranch(
                path: '/qa',
                designStyle: designStyle,
                materialBuilder: () => const QaPage(),
                cupertinoBuilder: () => const CupertinoQaPage(),
              ),
              _tabBranch(
                path: '/notices',
                designStyle: designStyle,
                materialBuilder: () => const NoticesPage(),
                cupertinoBuilder: () => const CupertinoNoticesPage(),
              ),
              _tabBranch(
                path: '/search-question',
                designStyle: designStyle,
                materialBuilder: () => const SearchQuestionPage(),
                cupertinoBuilder: () => const CupertinoSearchQuestionPage(),
              ),
              _tabBranch(
                path: '/selected-case',
                designStyle: designStyle,
                materialBuilder: () => const SelectedCasePage(),
                cupertinoBuilder: () => const CupertinoSelectedCasePage(),
              ),
              _tabBranch(
                path: '/quizzes',
                designStyle: designStyle,
                materialBuilder: () => const QuizzesPage(),
                cupertinoBuilder: () => const CupertinoQuizzesPage(),
              ),
              _tabBranch(
                path: '/experience',
                designStyle: designStyle,
                materialBuilder: () => const ExperiencePage(),
                cupertinoBuilder: () => const CupertinoExperiencePage(),
              ),
              _tabBranch(
                path: '/news',
                designStyle: designStyle,
                materialBuilder: () => const NewsPage(),
                cupertinoBuilder: () => const CupertinoNewsPage(),
              ),
              _tabBranch(
                path: '/settings',
                designStyle: designStyle,
                materialBuilder: () => const SettingsPage(),
                cupertinoBuilder: () => const CupertinoSettingsPage(),
              ),
            ],
          ),

          // Hierarchical detail & WebView media routes inside the shell
          // (kept outside StatefulShellRoute so switching tabs immediately disposes WebView2/video)
          GoRoute(
            path: '/data-report',
            pageBuilder: (context, state) => _buildDetailPage(
              state,
              designStyle,
              materialChild: const DataReportPage(),
              cupertinoChild: const CupertinoDataReportPage(),
            ),
          ),
          GoRoute(
            path: '/course/:packageId',
            pageBuilder: (context, state) {
              final packageId =
                  Uri.decodeComponent(state.pathParameters['packageId'] ?? '');
              final title = state.uri.queryParameters['title'];
              final skuId = state.uri.queryParameters['skuId'];
              return _buildDetailPage(
                state,
                designStyle,
                materialChild: CourseDetailPage(
                  packageId: packageId,
                  courseTitle: title,
                  skuId: skuId,
                ),
                cupertinoChild: CupertinoCourseDetailPage(
                  packageId: packageId,
                  courseTitle: title,
                  skuId: skuId,
                ),
              );
            },
          ),
          GoRoute(
            path: '/course/:packageId/daily-question',
            pageBuilder: (context, state) {
              final packageId =
                  Uri.decodeComponent(state.pathParameters['packageId'] ?? '');
              final skuId = state.uri.queryParameters['skuId'];
              final title = state.uri.queryParameters['title'];
              return _buildDetailPage(
                state,
                designStyle,
                materialChild: CourseDailyQuestionPage(
                  packageId: packageId,
                  skuId: skuId,
                  courseTitle: title,
                ),
                cupertinoChild: CupertinoDailyQuestionPage(
                  packageId: packageId,
                  skuId: skuId,
                  courseTitle: title,
                ),
              );
            },
          ),
          GoRoute(
            path: '/course/:packageId/lesson/:lessonId',
            pageBuilder: (context, state) {
              final packageId =
                  Uri.decodeComponent(state.pathParameters['packageId'] ?? '');
              final lessonId =
                  Uri.decodeComponent(state.pathParameters['lessonId'] ?? '');
              final courseId = state.uri.queryParameters['courseId'];
              final specId = state.uri.queryParameters['specId'] ??
                  state.uri.queryParameters['skuId'];
              final title = state.uri.queryParameters['title'];
              final isSubVideo =
                  state.uri.queryParameters['isSubVideo'] == 'true';
              final isLive = state.uri.queryParameters['isLive'] == 'true';
              final startPos =
                  int.tryParse(state.uri.queryParameters['startPos'] ?? '');
              return _buildDetailPage(
                state,
                designStyle,
                materialChild: LessonPlayerPage(
                  packageId: packageId,
                  lessonId: lessonId,
                  courseId: courseId,
                  specId: specId,
                  lessonTitle: title,
                  isSubVideo: isSubVideo,
                  isLive: isLive,
                  initialPositionSecs: startPos,
                ),
                cupertinoChild: CupertinoLessonPlayerPage(
                  packageId: packageId,
                  lessonId: lessonId,
                  courseId: courseId,
                  specId: specId,
                  lessonTitle: title,
                  isSubVideo: isSubVideo,
                  isLive: isLive,
                  initialPositionSecs: startPos,
                ),
              );
            },
          ),
        ],
      ),
    ],
  );
}
