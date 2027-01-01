import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/controllers/controllers.dart';
import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../widgets/cupertino_state_views.dart';

/// Pure Apple HIG Workbench Home page built with `cupertino_ui`.
class CupertinoHomePage extends ConsumerStatefulWidget {
  const CupertinoHomePage({super.key});

  @override
  ConsumerState<CupertinoHomePage> createState() => _CupertinoHomePageState();
}

class _CupertinoHomePageState extends ConsumerState<CupertinoHomePage> {
  final RequestGenerationGuard _loadGuard = RequestGenerationGuard();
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

  @override
  void dispose() {
    _loadGuard.invalidate();
    super.dispose();
  }

  Future<void> _loadAll() async {
    final token = _loadGuard.next();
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
    Object? firstError;
    ApiErrorDto? sessionExpiredError;
    int successCount = 0;

    Future<void> safeCall(Future<void> Function() task) async {
      try {
        await task();
        successCount += 1;
      } catch (e) {
        if (e is ApiErrorDto && e.code == 'SESSION_EXPIRED') {
          sessionExpiredError ??= e;
        }
        firstError ??= e;
      }
    }

    await Future.wait([
      safeCall(() async => express = await api.sessionNavbarExpress(biz)),
      safeCall(() async => lobby = await api.qbLobby(biz)),
      safeCall(() async {
        final res = await api.expList(pageNum: 1, pageSize: 4);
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

    if (!mounted || !_loadGuard.isCurrent(token)) return;
    final Object? fatalError = sessionExpiredError ??
        (successCount == 0 && firstError != null ? firstError : null);
    setState(() {
      _express = express;
      _pbStats = stats;
      _lobby = lobby;
      _todayTasks = tasks;
      _experiences = expPosts;
      _error = fatalError;
      _loading = false;
    });
  }

  void _handleContinuePractice() {
    final paperId = _lobby?.continuePaperId;
    if (paperId != null && paperId.isNotEmpty) {
      final title = _lobby?.continuePaperTitle ?? '继续刷题';
      context.push(
        '/exercise/${Uri.encodeComponent(paperId)}?title=${Uri.encodeComponent(title)}&subjective=false',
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
    final p = context.qmCupertino;

    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final isWide = QingMeiBreakpoints.supportsMasterDetail(width);
    final padH = isPhone ? 16.0 : 28.0;

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        CupertinoSliverRefreshControl(onRefresh: _loadAll),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 32),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              _buildHeroCard(session, biz, p, isPhone),
              const SizedBox(height: 20),
              if (_loading && _express == null && _pbStats == null)
                const CupertinoLoadingView()
              else if (_error != null)
                CupertinoErrorView(error: _error!, onRetry: _loadAll)
              else ...[
                _buildMetricsSection(session, p, isPhone),
                const SizedBox(height: 20),
                _buildQuickActions(biz, p, isPhone),
                const SizedBox(height: 22),
                if (isWide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 5,
                        child: _buildTodayTasksSection(session, p),
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        flex: 5,
                        child: _buildExperienceSection(p),
                      ),
                    ],
                  )
                else ...[
                  _buildTodayTasksSection(session, p),
                  const SizedBox(height: 20),
                  _buildExperienceSection(p),
                ],
              ],
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildHeroCard(
    AuthSessionInfo session,
    BusinessType biz,
    QingMeiCupertinoPalette p,
    bool isPhone,
  ) {
    final countdown = _express?.countdownDays;
    final title = _express?.title.isNotEmpty == true
        ? _express!.title
        : (biz == BusinessType.fakao ? '国家统一法律职业资格考试' : '法律硕士全国联考');
    final motto = _express?.motto?.isNotEmpty == true
        ? _express!.motto!
        : '每日精进，法考必过';

    return Container(
      padding: EdgeInsets.all(isPhone ? 18 : 22),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: p.isDark
              ? const [Color(0xFF0A4B8F), Color(0xFF142D57)]
              : const [Color(0xFF007AFF), Color(0xFF285CEB)],
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: CupertinoColors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${biz.displayName}备考工作台',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: CupertinoColors.white,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
              const Spacer(),
              CupertinoButton(
                padding: const EdgeInsets.all(4),
                minimumSize: const Size(28, 28),
                onPressed: _loadAll,
                child: const Icon(
                  CupertinoIcons.refresh,
                  size: 16,
                  color: CupertinoColors.white,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: isPhone ? 18 : 22,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                        color: CupertinoColors.white,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      motto,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: CupertinoColors.white.withValues(alpha: 0.86),
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ],
                ),
              ),
              if (countdown != null) ...[
                const SizedBox(width: 14),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: CupertinoColors.white.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      Text(
                        '$countdown',
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          height: 1.0,
                          color: CupertinoColors.white,
                          fontFeatures: [FontFeature.tabularFigures()],
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '距考试天数',
                        style: TextStyle(
                          fontSize: 11,
                          color: CupertinoColors.white.withValues(alpha: 0.88),
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              CupertinoButton(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                minimumSize: Size.zero,
                color: CupertinoColors.white,
                borderRadius: BorderRadius.circular(10),
                onPressed: _handleContinuePractice,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      CupertinoIcons.play_fill,
                      size: 14,
                      color: p.accent,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _lobby?.continuePaperTitle?.isNotEmpty == true
                          ? '继续：${_lobby!.continuePaperTitle}'
                          : '开始今日刷题',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: p.accent,
                      ),
                    ),
                  ],
                ),
              ),
              if (!session.isAuthenticated)
                CupertinoButton(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  minimumSize: Size.zero,
                  color: CupertinoColors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(10),
                  onPressed: () => context.go('/login'),
                  child: const Text(
                    '登录同步数据',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: CupertinoColors.white,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMetricsSection(
    AuthSessionInfo session,
    QingMeiCupertinoPalette p,
    bool isPhone,
  ) {
    final stats = _pbStats;
    final items = [
      (
        icon: CupertinoIcons.checkmark_seal_fill,
        color: p.accent,
        label: '累计刷题',
        value: session.isAuthenticated ? '${stats?.totalDoneCount ?? 0}' : '--',
      ),
      (
        icon: CupertinoIcons.chart_bar_fill,
        color: p.success,
        label: '综合正确率',
        value: session.isAuthenticated
            ? '${(stats?.accuracyRate ?? 0).toStringAsFixed(1)}%'
            : '--',
      ),
      (
        icon: CupertinoIcons.exclamationmark_circle_fill,
        color: p.destructive,
        label: '待攻克错题',
        value: session.isAuthenticated ? '${stats?.wrongCount ?? 0}' : '--',
      ),
      (
        icon: CupertinoIcons.bookmark_fill,
        color: p.warning,
        label: '收藏 / 笔记',
        value: session.isAuthenticated
            ? '${stats?.favoriteCount ?? 0} / ${stats?.noteCount ?? 0}'
            : '--',
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoSectionHeader(
          title: '学习概览',
          trailing: CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: Size.zero,
            onPressed: () =>
                context.go(session.isAuthenticated ? '/personal-bank' : '/login'),
            child: Text(
              session.isAuthenticated ? '查看题库资产' : '登录查看',
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth >= 680 ? 4 : 2;
            const gap = 10.0;
            final w = (constraints.maxWidth - gap * (cols - 1)) / cols;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final item in items)
                  SizedBox(
                    width: w,
                    child: CupertinoGroupedCard(
                      padding: const EdgeInsets.all(14),
                      onTap: () => context.go(
                        session.isAuthenticated ? '/personal-bank' : '/login',
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(item.icon, size: 17, color: item.color),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  item.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: p.secondaryLabel,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            item.value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              color: p.label,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              decoration: TextDecoration.none,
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

  Widget _buildQuickActions(
    BusinessType biz,
    QingMeiCupertinoPalette p,
    bool isPhone,
  ) {
    final actions = [
      (CupertinoIcons.doc_text_fill, p.accent, '考点刷题', '/question-bank'),
      (CupertinoIcons.play_circle_fill, p.indigo, '我的课程', '/courses'),
      (CupertinoIcons.book_fill, p.teal, '离线法条', '/laws-recite'),
      (CupertinoIcons.search, p.warning, '精准搜题', '/search-question'),
      if (biz == BusinessType.fakao)
        (CupertinoIcons.briefcase_fill, p.destructive, '精选案例', '/selected-case'),
      (CupertinoIcons.calendar, p.success, '学习课表', '/schedule'),
      (CupertinoIcons.compass_fill, p.accent, '学习计划', '/study-plan'),
      (CupertinoIcons.checkmark_shield_fill, p.indigo, '效果测试', '/quizzes'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const CupertinoSectionHeader(title: '快捷入口'),
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth >= 760
                ? 4
                : (constraints.maxWidth >= 420 ? 4 : 2);
            const gap = 10.0;
            final w = (constraints.maxWidth - gap * (cols - 1)) / cols;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final a in actions)
                  SizedBox(
                    width: w,
                    child: CupertinoGroupedCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      onTap: () => context.go(a.$4),
                      child: Row(
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: a.$2.withValues(alpha: p.isDark ? 0.24 : 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(a.$1, size: 17, color: a.$2),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              a.$3,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: p.label,
                                decoration: TextDecoration.none,
                              ),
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

  Widget _buildTodayTasksSection(
    AuthSessionInfo session,
    QingMeiCupertinoPalette p,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoSectionHeader(
          title: '今日任务',
          trailing: CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: Size.zero,
            onPressed: () => context.go('/schedule'),
            child: const Text('全部课表', style: TextStyle(fontSize: 13)),
          ),
        ),
        CupertinoListSection.insetGrouped(
          margin: EdgeInsets.zero,
          backgroundColor: CupertinoColors.transparent,
          children: [
            if (!session.isAuthenticated)
              CupertinoListTile.notched(
                leading: Icon(CupertinoIcons.lock, size: 18, color: p.accent),
                title: const Text('登录后同步今日学习任务'),
                trailing: const CupertinoListTileChevron(),
                onTap: () => context.go('/login'),
              )
            else if (_todayTasks.isEmpty)
              CupertinoListTile.notched(
                leading: Icon(
                  CupertinoIcons.checkmark_circle_fill,
                  size: 18,
                  color: p.success,
                ),
                title: const Text('今日暂无待办课程任务'),
                subtitle: const Text('可前往题库自由刷题或查看学习计划'),
              )
            else
              for (final task in _todayTasks.take(6))
                CupertinoListTile.notched(
                  leading: Icon(
                    task.status == ScheduleStatus.learned
                        ? CupertinoIcons.checkmark_circle_fill
                        : CupertinoIcons.circle,
                    size: 19,
                    color: task.status == ScheduleStatus.learned
                        ? p.success
                        : p.accent,
                  ),
                  title: Text(
                    task.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14.5),
                  ),
                  subtitle: task.courseTitle != null
                      ? Text(
                          task.courseTitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        )
                      : null,
                  trailing: CupertinoPillBadge(
                    label: task.status.label,
                    color: task.status == ScheduleStatus.learned
                        ? p.success
                        : p.accent,
                  ),
                  onTap: () {
                    if (task.courseId != null && task.lessonId != null) {
                      context.push(
                        '/course/${Uri.encodeComponent(task.courseId!)}/lesson/${Uri.encodeComponent(task.lessonId!)}?title=${Uri.encodeComponent(task.title)}',
                      );
                    } else {
                      context.go('/schedule');
                    }
                  },
                ),
          ],
        ),
      ],
    );
  }

  Widget _buildExperienceSection(QingMeiCupertinoPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoSectionHeader(
          title: '高分经验贴',
          trailing: CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: Size.zero,
            onPressed: () => context.go('/experience'),
            child: const Text('更多经验', style: TextStyle(fontSize: 13)),
          ),
        ),
        CupertinoListSection.insetGrouped(
          margin: EdgeInsets.zero,
          backgroundColor: CupertinoColors.transparent,
          children: [
            if (_experiences.isEmpty)
              const CupertinoListTile.notched(
                title: Text('暂无经验分享'),
              )
            else
              for (final post in _experiences)
                CupertinoListTile.notched(
                  title: Text(
                    post.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  subtitle: Text(
                    [
                      if (post.authorName?.isNotEmpty == true) post.authorName!,
                      if (post.scoreBadge?.isNotEmpty == true) post.scoreBadge!,
                      '${post.readCount} 阅读',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const CupertinoListTileChevron(),
                  onTap: () => context.go('/experience'),
                ),
          ],
        ),
      ],
    );
  }
}
