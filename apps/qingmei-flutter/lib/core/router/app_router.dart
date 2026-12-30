import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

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

Page<void> _fadePage(GoRouterState state, Widget child) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: const Duration(milliseconds: 160),
    transitionsBuilder: (_, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
  );
}

/// Builds the GoRouter covering all 21 native QingMei pages.
GoRouter createQingMeiRouter({
  String initialLocation = '/',
  bool forceShowWindowsTitleBarForTest = false,
}) {
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      // Standalone routes outside the shell (each renders its own WindowsTitleBar)
      GoRoute(
        path: '/login',
        pageBuilder: (context, state) => _fadePage(
          state,
          LoginPage(redirectTo: state.uri.queryParameters['redirect']),
        ),
      ),
      GoRoute(
        path: '/exercise/:paperId',
        pageBuilder: (context, state) {
          final paperId = Uri.decodeComponent(state.pathParameters['paperId'] ?? '');
          final recordId = state.uri.queryParameters['recordId'];
          final title = state.uri.queryParameters['title'];
          final isSubjective = state.uri.queryParameters['subjective'] == 'true';
          final questionTypeId = state.uri.queryParameters['questionTypeId'];
          final kindId = int.tryParse(state.uri.queryParameters['kindId'] ?? '');
          final code = int.tryParse(state.uri.queryParameters['code'] ?? '');
          final singleQuestion = state.uri.queryParameters['singleQuestion'] == 'true';
          return _fadePage(
            state,
            CbtExercisePage(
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
          return QingMeiAppShell(
            currentPath: state.uri.path,
            forceShowWindowsTitleBarForTest: forceShowWindowsTitleBarForTest,
            child: child,
          );
        },
        routes: [
          GoRoute(
            path: '/',
            pageBuilder: (context, state) => _fadePage(state, const HomePage()),
          ),
          GoRoute(
            path: '/question-bank',
            pageBuilder: (context, state) =>
                _fadePage(state, const QuestionBankPage()),
          ),
          GoRoute(
            path: '/personal-bank',
            pageBuilder: (context, state) =>
                _fadePage(state, const PersonalBankPage()),
          ),
          GoRoute(
            path: '/laws-recite',
            pageBuilder: (context, state) =>
                _fadePage(state, const LawsRecitePage()),
          ),
          GoRoute(
            path: '/selected-case',
            pageBuilder: (context, state) =>
                _fadePage(state, const SelectedCasePage()),
          ),
          GoRoute(
            path: '/search-question',
            pageBuilder: (context, state) =>
                _fadePage(state, const SearchQuestionPage()),
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (context, state) => _fadePage(state, const SettingsPage()),
          ),
          GoRoute(
            path: '/courses',
            pageBuilder: (context, state) => _fadePage(state, const MyCoursesPage()),
          ),
          GoRoute(
            path: '/course/:packageId',
            pageBuilder: (context, state) {
              final packageId =
                  Uri.decodeComponent(state.pathParameters['packageId'] ?? '');
              final title = state.uri.queryParameters['title'];
              final skuId = state.uri.queryParameters['skuId'];
              return _fadePage(
                state,
                CourseDetailPage(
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
              return _fadePage(
                state,
                LessonPlayerPage(
                  packageId: packageId,
                  lessonId: lessonId,
                  courseId: state.uri.queryParameters['courseId'],
                  specId: state.uri.queryParameters['specId'],
                  lessonTitle: state.uri.queryParameters['title'],
                ),
              );
            },
          ),
          GoRoute(
            path: '/schedule',
            pageBuilder: (context, state) => _fadePage(state, const SchedulePage()),
          ),
          GoRoute(
            path: '/watch-history',
            pageBuilder: (context, state) =>
                _fadePage(state, const WatchHistoryPage()),
          ),
          GoRoute(
            path: '/course-notes',
            pageBuilder: (context, state) =>
                _fadePage(state, const CourseNotesPage()),
          ),
          GoRoute(
            path: '/study-plan',
            pageBuilder: (context, state) => _fadePage(state, const StudyPlanPage()),
          ),
          GoRoute(
            path: '/qa',
            pageBuilder: (context, state) => _fadePage(state, const QaPage()),
          ),
          GoRoute(
            path: '/notices',
            pageBuilder: (context, state) => _fadePage(state, const NoticesPage()),
          ),
          GoRoute(
            path: '/quizzes',
            pageBuilder: (context, state) => _fadePage(state, const QuizzesPage()),
          ),
          GoRoute(
            path: '/experience',
            pageBuilder: (context, state) =>
                _fadePage(state, const ExperiencePage()),
          ),
          GoRoute(
            path: '/news',
            pageBuilder: (context, state) => _fadePage(state, const NewsPage()),
          ),
        ],
      ),
    ],
  );
}
