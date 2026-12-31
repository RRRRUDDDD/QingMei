import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPage;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../cupertino/pages/auth/cupertino_login_page.dart';
import '../../cupertino/pages/cbt/cupertino_cbt_exercise_page.dart';
import '../../cupertino/pages/courses/cupertino_course_detail_page.dart';
import '../../cupertino/pages/courses/cupertino_lesson_player_page.dart';
import '../../cupertino/pages/courses/cupertino_my_courses_page.dart';
import '../../cupertino/pages/discover/cupertino_experience_page.dart';
import '../../cupertino/pages/discover/cupertino_news_page.dart';
import '../../cupertino/pages/discover/cupertino_quizzes_page.dart';
import '../../cupertino/pages/home/cupertino_home_page.dart';
import '../../cupertino/pages/laws/cupertino_laws_recite_page.dart';
import '../../cupertino/pages/personal_bank/cupertino_personal_bank_page.dart';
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
import '../../features/courses/lesson_player_page.dart';
import '../../features/courses/my_courses_page.dart';
import '../../features/discover/experience_page.dart';
import '../../features/discover/news_page.dart';
import '../../features/discover/quizzes_page.dart';
import '../../features/home/home_page.dart';
import '../../features/laws/laws_recite_page.dart';
import '../../features/personal_bank/personal_bank_page.dart';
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

Page<void> _buildRoutePage(
  GoRouterState state,
  UiDesignStyle style, {
  required Widget materialChild,
  required Widget cupertinoChild,
}) {
  if (style == UiDesignStyle.cupertino) {
    return CupertinoPage<void>(
      key: state.pageKey,
      child: cupertinoChild,
    );
  }
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: materialChild,
    transitionDuration: const Duration(milliseconds: 160),
    transitionsBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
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
      // Standalone routes outside the shell (each renders its own WindowsTitleBar)
      GoRoute(
        path: '/login',
        pageBuilder: (context, state) {
          final redirect = state.uri.queryParameters['redirect'];
          return _buildRoutePage(
            state,
            designStyle,
            materialChild: LoginPage(redirectTo: redirect),
            cupertinoChild: CupertinoLoginPage(redirectTo: redirect),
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
          return _buildRoutePage(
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
            ),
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
          GoRoute(
            path: '/',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const HomePage(),
              cupertinoChild: const CupertinoHomePage(),
            ),
          ),
          GoRoute(
            path: '/question-bank',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const QuestionBankPage(),
              cupertinoChild: const CupertinoQuestionBankPage(),
            ),
          ),
          GoRoute(
            path: '/personal-bank',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const PersonalBankPage(),
              cupertinoChild: const CupertinoPersonalBankPage(),
            ),
          ),
          GoRoute(
            path: '/laws-recite',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const LawsRecitePage(),
              cupertinoChild: const CupertinoLawsRecitePage(),
            ),
          ),
          GoRoute(
            path: '/selected-case',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const SelectedCasePage(),
              cupertinoChild: const CupertinoSelectedCasePage(),
            ),
          ),
          GoRoute(
            path: '/search-question',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const SearchQuestionPage(),
              cupertinoChild: const CupertinoSearchQuestionPage(),
            ),
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const SettingsPage(),
              cupertinoChild: const CupertinoSettingsPage(),
            ),
          ),
          GoRoute(
            path: '/courses',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const MyCoursesPage(),
              cupertinoChild: const CupertinoMyCoursesPage(),
            ),
          ),
          GoRoute(
            path: '/course/:packageId',
            pageBuilder: (context, state) {
              final packageId =
                  Uri.decodeComponent(state.pathParameters['packageId'] ?? '');
              final title = state.uri.queryParameters['title'];
              final skuId = state.uri.queryParameters['skuId'];
              return _buildRoutePage(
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
            path: '/course/:packageId/lesson/:lessonId',
            pageBuilder: (context, state) {
              final packageId =
                  Uri.decodeComponent(state.pathParameters['packageId'] ?? '');
              final lessonId =
                  Uri.decodeComponent(state.pathParameters['lessonId'] ?? '');
              final courseId = state.uri.queryParameters['courseId'];
              final specId = state.uri.queryParameters['specId'];
              final title = state.uri.queryParameters['title'];
              return _buildRoutePage(
                state,
                designStyle,
                materialChild: LessonPlayerPage(
                  packageId: packageId,
                  lessonId: lessonId,
                  courseId: courseId,
                  specId: specId,
                  lessonTitle: title,
                ),
                cupertinoChild: CupertinoLessonPlayerPage(
                  packageId: packageId,
                  lessonId: lessonId,
                  courseId: courseId,
                  specId: specId,
                  lessonTitle: title,
                ),
              );
            },
          ),
          GoRoute(
            path: '/schedule',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const SchedulePage(),
              cupertinoChild: const CupertinoSchedulePage(),
            ),
          ),
          GoRoute(
            path: '/watch-history',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const WatchHistoryPage(),
              cupertinoChild: const CupertinoWatchHistoryPage(),
            ),
          ),
          GoRoute(
            path: '/course-notes',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const CourseNotesPage(),
              cupertinoChild: const CupertinoCourseNotesPage(),
            ),
          ),
          GoRoute(
            path: '/study-plan',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const StudyPlanPage(),
              cupertinoChild: const CupertinoStudyPlanPage(),
            ),
          ),
          GoRoute(
            path: '/qa',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const QaPage(),
              cupertinoChild: const CupertinoQaPage(),
            ),
          ),
          GoRoute(
            path: '/notices',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const NoticesPage(),
              cupertinoChild: const CupertinoNoticesPage(),
            ),
          ),
          GoRoute(
            path: '/quizzes',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const QuizzesPage(),
              cupertinoChild: const CupertinoQuizzesPage(),
            ),
          ),
          GoRoute(
            path: '/experience',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const ExperiencePage(),
              cupertinoChild: const CupertinoExperiencePage(),
            ),
          ),
          GoRoute(
            path: '/news',
            pageBuilder: (context, state) => _buildRoutePage(
              state,
              designStyle,
              materialChild: const NewsPage(),
              cupertinoChild: const CupertinoNewsPage(),
            ),
          ),
        ],
      ),
    ],
  );
}
