import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/controllers/controllers.dart';
import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/state_views.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  final RequestGenerationGuard _requestGuard = RequestGenerationGuard();
  bool _loading = true;
  Object? _error;

  NavbarExpressInfo? _express;
  PersonalBankStats? _pbStats;
  QuestionBankLobby? _lobby;
  List<TodayTaskItem> _todayTasks = const [];
  List<ExperiencePostSummary> _experiences = const [];

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadAll);
  }

  Future<void> _loadAll() async {
    final token = _requestGuard.next();
    final session = ref.read(sessionProvider);
    final biz = session.businessType;

    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    final api = ref.read(qingMeiApiProvider);
    NavbarExpressInfo? express;
    PersonalBankStats? stats;
    QuestionBankLobby? lobby;
    List<TodayTaskItem> tasks = const [];
    List<ExperiencePostSummary> expPosts = const [];
    int successCount = 0;
    Object? firstError;

    Future<void> safeCall(Future<void> Function() task) async {
      try {
        await task();
        successCount += 1;
      } catch (e) {
        firstError ??= e;
      }
    }

    await Future.wait([
      safeCall(() async => express = await api.sessionNavbarExpress(biz)),
      safeCall(() async => lobby = await api.qbLobby(biz)),
      safeCall(() async {
        final res = await api.expList(
          businessType: biz,
          pageNum: 1,
          pageSize: 4,
        );
        expPosts = res.records;
      }),
      if (session.isAuthenticated) ...[
        safeCall(() async => stats = await api.pbStats(biz)),
        safeCall(() async {
          tasks = await api.studyTodayTasks(
            date: formatIsoDate(DateTime.now()),
          );
        }),
      ],
    ]);

    if (!mounted || !_requestGuard.isCurrent(token)) return;
    setState(() {
      _express = express;
      _pbStats = stats;
      _lobby = lobby;
      _todayTasks = tasks;
      _experiences = expPosts;
      _error = successCount == 0 ? firstError : null;
      _loading = false;
    });
  }

  void _handleContinuePractice() {
    final paperId = _lobby?.continuePaperId;
    if (paperId != null && paperId.isNotEmpty) {
      final title = _lobby?.continuePaperTitle ?? '继续刷题';
      final isSubj = title.contains('主观') || title.contains('案例');
      context.push(
        Uri(
          path: '/exercise/${Uri.encodeComponent(paperId)}',
          queryParameters: {
            'title': title,
            'subjective': '$isSubj',
          },
        ).toString(),
      );
    } else {
      context.go('/question-bank');
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AuthSessionInfo>(sessionProvider, (prev, next) {
      if (prev != null &&
          (prev.businessType != next.businessType ||
              prev.isAuthenticated != next.isAuthenticated)) {
        _loadAll();
      }
    });
    final session = ref.watch(sessionProvider);
    final biz = session.businessType;
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final isWide = QingMeiBreakpoints.supportsMasterDetail(width);
    final horizontalPadding = isPhone ? 14.0 : 24.0;

    return RefreshIndicator(
      onRefresh: _loadAll,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              isPhone ? 12 : 20,
              horizontalPadding,
              28,
            ),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _HeroWorkbenchBanner(
                  session: session,
                  businessType: biz,
                  express: _express,
                  continueTitle: _lobby?.continuePaperTitle,
                  onContinue: _handleContinuePractice,
                  onRefresh: _loadAll,
                  onLogin: () => context.go('/login'),
                ),
                const SizedBox(height: 18),
                if (_loading && _express == null && _pbStats == null)
                  const QingMeiLoadingView()
                else if (_error != null)
                  QingMeiErrorView(error: _error!, onRetry: _loadAll)
                else ...[
                  _MetricSummarySection(
                    session: session,
                    stats: _pbStats,
                    isPhone: isPhone,
                    onOpenPersonalBank: () => context.go('/personal-bank'),
                    onOpenLogin: () => context.go('/login'),
                  ),
                  const SizedBox(height: 20),
                  _QuickActionsSection(
                    isPhone: isPhone,
                    businessType: biz,
                  ),
                  const SizedBox(height: 20),
                  if (isWide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 5,
                          child: _TodayTasksPanel(
                            isAuthenticated: session.isAuthenticated,
                            tasks: _todayTasks,
                            onViewSchedule: () => context.go('/schedule'),
                            onLogin: () => context.go('/login'),
                          ),
                        ),
                        const SizedBox(width: 18),
                        Expanded(
                          flex: 6,
                          child: _ExperienceHighlightsPanel(
                            posts: _experiences,
                            onViewAll: () => context.go('/experience'),
                          ),
                        ),
                      ],
                    )
                  else ...[
                    _TodayTasksPanel(
                      isAuthenticated: session.isAuthenticated,
                      tasks: _todayTasks,
                      onViewSchedule: () => context.go('/schedule'),
                      onLogin: () => context.go('/login'),
                    ),
                    const SizedBox(height: 18),
                    _ExperienceHighlightsPanel(
                      posts: _experiences,
                      onViewAll: () => context.go('/experience'),
                    ),
                  ],
                  if (_express != null && _express!.shortcuts.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    QingMeiSectionCard(
                      color: ext.surfacePaper,
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.bolt_rounded, size: 18, color: cs.primary),
                              const SizedBox(width: 8),
                              Text(
                                '专题入口',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final item in _express!.shortcuts)
                                ActionChip(
                                  avatar: Icon(
                                    Icons.north_east_rounded,
                                    size: 16,
                                    color: cs.primary,
                                  ),
                                  label: Text(item.title),
                                  onPressed: () {
                                    if (item.linkUrl.contains('news')) {
                                      context.go('/news');
                                    } else if (item.linkUrl.contains('course')) {
                                      context.go('/courses');
                                    } else {
                                      context.go('/question-bank');
                                    }
                                  },
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroWorkbenchBanner extends StatelessWidget {
  const _HeroWorkbenchBanner({
    required this.session,
    required this.businessType,
    required this.express,
    required this.continueTitle,
    required this.onContinue,
    required this.onRefresh,
    required this.onLogin,
  });

  final AuthSessionInfo session;
  final BusinessType businessType;
  final NavbarExpressInfo? express;
  final String? continueTitle;
  final VoidCallback onContinue;
  final VoidCallback onRefresh;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);

    final motto = express?.motto?.trim();
    final countdownDays = express?.countdownDays;
    final examTitle = (express?.title.trim().isNotEmpty == true)
        ? express!.title.trim()
        : '${businessType.displayName}备考';

    return Container(
      padding: EdgeInsets.all(isPhone ? 18 : 24),
      decoration: BoxDecoration(
        color: ext.surfacePaper,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: ext.borderSubtle),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            ext.surfacePaper,
            cs.primaryContainer.withValues(alpha: 0.34),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.event_available_rounded,
                      size: 16,
                      color: cs.onPrimaryContainer,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        countdownDays != null
                            ? '距考试 $countdownDays 天'
                            : businessType.displayName,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (express?.examDate != null && express!.examDate!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        '考试日 ${express!.examDate}',
                        style: Theme.of(context)
                            .textTheme
                            .labelMedium
                            ?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                  IconButton.filledTonal(
                    tooltip: '刷新',
                    onPressed: onRefresh,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            examTitle,
            style: (isPhone
                    ? Theme.of(context).textTheme.titleLarge
                    : Theme.of(context).textTheme.headlineSmall)
                ?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
          ),
          if (motto != null && motto.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              motto,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                    height: 1.5,
                  ),
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: onContinue,
                icon: const Icon(Icons.play_arrow_rounded, size: 20),
                label: Text(
                  continueTitle != null && continueTitle!.isNotEmpty
                      ? '继续刷题 · $continueTitle'
                      : '继续刷题',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => context.go('/laws-recite'),
                icon: const Icon(Icons.menu_book_rounded, size: 18),
                label: const Text('法条与背诵'),
              ),
              if (!session.isAuthenticated)
                TextButton.icon(
                  onPressed: onLogin,
                  icon: const Icon(Icons.login_rounded, size: 18),
                  label: const Text('登录'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetricSummarySection extends StatelessWidget {
  const _MetricSummarySection({
    required this.session,
    required this.stats,
    required this.isPhone,
    required this.onOpenPersonalBank,
    required this.onOpenLogin,
  });

  final AuthSessionInfo session;
  final PersonalBankStats? stats;
  final bool isPhone;
  final VoidCallback onOpenPersonalBank;
  final VoidCallback onOpenLogin;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final guest = !session.isAuthenticated;

    final cards = [
      _MetricCardData(
        label: '错题本',
        value: guest ? '--' : '${stats?.wrongCount ?? 0}',
        icon: Icons.error_outline_rounded,
        tint: cs.error,
        bgTint: cs.errorContainer.withValues(alpha: 0.45),
      ),
      _MetricCardData(
        label: '收藏夹',
        value: guest ? '--' : '${stats?.favoriteCount ?? 0}',
        icon: Icons.bookmark_rounded,
        tint: ext.warning,
        bgTint: ext.warningContainer.withValues(alpha: 0.55),
      ),
      _MetricCardData(
        label: '题库笔记',
        value: guest ? '--' : '${stats?.noteCount ?? 0}',
        icon: Icons.edit_note_rounded,
        tint: cs.tertiary,
        bgTint: cs.tertiaryContainer.withValues(alpha: 0.55),
      ),
      _MetricCardData(
        label: guest
            ? '累计刷题'
            : '累计刷题 · 正确率 ${(stats?.accuracyRate ?? 0).toStringAsFixed(1)}%',
        value: guest ? '--' : '${stats?.totalDoneCount ?? 0} 题',
        icon: Icons.insights_rounded,
        tint: ext.success,
        bgTint: ext.successContainer.withValues(alpha: 0.55),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (guest)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: QingMeiSectionCard(
              color: cs.primaryContainer.withValues(alpha: 0.35),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              onTap: onOpenLogin,
              child: Row(
                children: [
                  Icon(Icons.cloud_sync_rounded, color: cs.primary, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '登录后可同步错题、收藏与学习记录',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: cs.onSurface,
                            fontWeight: FontWeight.w500,
                          ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.arrow_forward_ios_rounded, size: 14, color: cs.primary),
                ],
              ),
            ),
          ),
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth < 680 ? 2 : 4;
            const spacing = 12.0;
            final itemWidth =
                (constraints.maxWidth - spacing * (cols - 1)) / cols;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final item in cards)
                  SizedBox(
                    width: itemWidth,
                    child: QingMeiSectionCard(
                      color: ext.surfacePaper,
                      padding: EdgeInsets.all(isPhone ? 14 : 16),
                      onTap: guest ? onOpenLogin : onOpenPersonalBank,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: item.bgTint,
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: Icon(item.icon, size: 18, color: item.tint),
                              ),
                              const Spacer(),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                                color: cs.onSurfaceVariant,
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            item.value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.3,
                                ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            item.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: cs.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _MetricCardData {
  const _MetricCardData({
    required this.label,
    required this.value,
    required this.icon,
    required this.tint,
    required this.bgTint,
  });

  final String label;
  final String value;
  final IconData icon;
  final Color tint;
  final Color bgTint;
}

class _QuickActionsSection extends StatelessWidget {
  const _QuickActionsSection({
    required this.isPhone,
    required this.businessType,
  });

  final bool isPhone;
  final BusinessType businessType;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    final actions = [
      (
        icon: Icons.quiz_rounded,
        title: '题库',
        route: '/question-bank',
        color: cs.primary,
      ),
      (
        icon: Icons.ondemand_video_rounded,
        title: '我的课程',
        route: '/courses',
        color: cs.tertiary,
      ),
      (
        icon: Icons.gavel_rounded,
        title: '法条与背诵',
        route: '/laws-recite',
        color: ext.success,
      ),
      (
        icon: Icons.calendar_month_rounded,
        title: '课程表',
        route: '/schedule',
        color: ext.warning,
      ),
      (
        icon: Icons.manage_search_rounded,
        title: '搜题',
        route: '/search-question',
        color: cs.secondary,
      ),
      (
        icon: Icons.emoji_events_rounded,
        title: '效果测试',
        route: '/quizzes',
        color: cs.primary,
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Icon(Icons.grid_view_rounded, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Text(
                '快捷入口',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Text(
                businessType.displayName,
                style: Theme.of(context)
                    .textTheme
                    .labelMedium
                    ?.copyWith(color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth < 520
                ? 2
                : constraints.maxWidth < 960
                    ? 3
                    : 6;
            const spacing = 10.0;
            final width = (constraints.maxWidth - spacing * (cols - 1)) / cols;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final item in actions)
                  SizedBox(
                    width: width,
                    child: QingMeiSectionCard(
                      color: ext.surfacePaper,
                      padding: EdgeInsets.symmetric(
                        horizontal: isPhone ? 12 : 14,
                        vertical: 12,
                      ),
                      radius: 18,
                      onTap: () => context.go(item.route),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: item.color.withValues(alpha: 0.13),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Icon(item.icon, size: 18, color: item.color),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .labelLarge
                                  ?.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _TodayTasksPanel extends StatelessWidget {
  const _TodayTasksPanel({
    required this.isAuthenticated,
    required this.tasks,
    required this.onViewSchedule,
    required this.onLogin,
  });

  final bool isAuthenticated;
  final List<TodayTaskItem> tasks;
  final VoidCallback onViewSchedule;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return QingMeiSectionCard(
      color: ext.surfacePaper,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.task_alt_rounded, size: 20, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '今日任务',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              TextButton(
                onPressed: onViewSchedule,
                child: const Text('课表'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (!isAuthenticated)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Center(
                child: Column(
                  children: [
                    Icon(Icons.lock_clock_rounded, size: 32, color: cs.onSurfaceVariant),
                    const SizedBox(height: 8),
                    Text(
                      '登录后查看今日任务',
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.tonalIcon(
                      onPressed: onLogin,
                      icon: const Icon(Icons.login_rounded, size: 17),
                      label: const Text('登录'),
                    ),
                  ],
                ),
              ),
            )
          else if (tasks.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Column(
                  children: [
                    Icon(Icons.event_note_rounded, size: 30, color: cs.primary),
                    const SizedBox(height: 8),
                    Text(
                      '今日暂无任务',
                      textAlign: TextAlign.center,
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            )
          else
            Column(
              children: [
                for (int i = 0; i < tasks.length && i < 6; i++) ...[
                  if (i > 0) const Divider(height: 16),
                  _TaskRow(task: tasks[i]),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({required this.task});
  final TodayTaskItem task;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final learned = task.status == ScheduleStatus.learned;
    final chipBg = learned ? ext.successContainer : ext.surfaceContainer;
    final chipFg = learned ? ext.success : cs.onSurfaceVariant;

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        if (task.courseId != null && task.lessonId != null) {
          final params = <String, String>{
            'title': task.title,
            if (task.skuId != null && task.skuId!.isNotEmpty)
              'specId': task.skuId!,
            'courseId': task.courseId!,
          };
          context.push(
            '/course/${Uri.encodeComponent(task.courseId!)}/lesson/${Uri.encodeComponent(task.lessonId!)}?${Uri(queryParameters: params).query}',
          );
        } else if (task.paperId != null && task.paperId!.isNotEmpty) {
          final params = <String, String>{
            'title': task.title,
            if (task.practiceAnswerId != null &&
                task.practiceAnswerId!.isNotEmpty)
              'recordId': task.practiceAnswerId!,
          };
          context.push(
            '/exercise/${Uri.encodeComponent(task.paperId!)}?${Uri(queryParameters: params).query}',
          );
        } else {
          context.go('/schedule');
        }
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          children: [
            Icon(
              learned ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
              size: 20,
              color: learned ? ext.success : cs.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                  if (task.courseTitle != null || task.scheduledTime != null)
                    Text(
                      [
                        if (task.courseTitle != null && task.courseTitle!.isNotEmpty)
                          task.courseTitle!,
                        if (task.scheduledTime != null && task.scheduledTime!.isNotEmpty)
                          task.scheduledTime!,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: cs.onSurfaceVariant),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: chipBg,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                task.status.label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: chipFg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExperienceHighlightsPanel extends StatelessWidget {
  const _ExperienceHighlightsPanel({
    required this.posts,
    required this.onViewAll,
  });

  final List<ExperiencePostSummary> posts;
  final VoidCallback onViewAll;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return QingMeiSectionCard(
      color: ext.surfacePaper,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_stories_rounded, size: 20, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '经验分享',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              TextButton(
                onPressed: onViewAll,
                child: const Text('全部'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (posts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  '暂无内容',
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            )
          else
            Column(
              children: [
                for (int i = 0; i < posts.length; i++) ...[
                  if (i > 0) const Divider(height: 16),
                  _ExperienceItemTile(post: posts[i], onTap: onViewAll),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

class _ExperienceItemTile extends StatelessWidget {
  const _ExperienceItemTile({required this.post, required this.onTap});
  final ExperiencePostSummary post;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    final badge = post.scoreBadge?.trim().isNotEmpty == true
        ? post.scoreBadge!.trim()
        : (post.objectiveScore != null ? '客观 ${post.objectiveScore}' : null);

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    post.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          height: 1.35,
                        ),
                  ),
                ),
                if (badge != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      badge,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: cs.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (post.summary != null && post.summary!.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                stripHtmlTags(post.summary!),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: cs.onSurfaceVariant, height: 1.4),
              ),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.person_outline_rounded, size: 14, color: cs.onSurfaceVariant),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    post.authorName?.trim().isNotEmpty == true
                        ? post.authorName!.trim()
                        : '匿名用户',
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .labelSmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
                const SizedBox(width: 12),
                Icon(Icons.visibility_outlined, size: 14, color: cs.onSurfaceVariant),
                const SizedBox(width: 3),
                Text(
                  post.viewsDisplay ?? '${post.readCount}',
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
                const SizedBox(width: 10),
                Icon(Icons.thumb_up_outlined, size: 13, color: ext.success),
                const SizedBox(width: 3),
                Text(
                  post.likesDisplay ?? '${post.likeCount}',
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
