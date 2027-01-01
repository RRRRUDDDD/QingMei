import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/common_models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/cupertino_theme.dart';
import '../../core/theme/qingmei_theme.dart' show QingMeiBreakpoints;
import 'cupertino_exam_switcher.dart';
import 'cupertino_modal.dart';
import 'cupertino_state_views.dart';
import 'cupertino_sync_badge.dart';
import 'cupertino_window_titlebar.dart';

class CupertinoNavItem {
  const CupertinoNavItem({
    required this.route,
    required this.label,
    required this.shortLabel,
    required this.icon,
    required this.selectedIcon,
    required this.group,
    this.keywords = const [],
  });

  final String route;
  final String label;
  final String shortLabel;
  final IconData icon;
  final IconData selectedIcon;
  final String group;
  final List<String> keywords;
}

/// Complete 17-item Apple HIG navigation hierarchy with `CupertinoIcons`.
const List<CupertinoNavItem> kCupertinoNavDestinations = [
  // 核心学习 (5)
  CupertinoNavItem(
    route: '/',
    label: '工作台',
    shortLabel: '工作台',
    icon: CupertinoIcons.house,
    selectedIcon: CupertinoIcons.house_fill,
    group: '核心学习',
    keywords: ['首页', '工作台', 'home', 'dashboard'],
  ),
  CupertinoNavItem(
    route: '/question-bank',
    label: '题库',
    shortLabel: '题库',
    icon: CupertinoIcons.doc_text,
    selectedIcon: CupertinoIcons.doc_text_fill,
    group: '核心学习',
    keywords: ['刷题', '真题', '组卷', 'question', 'bank'],
  ),
  CupertinoNavItem(
    route: '/personal-bank',
    label: '我的题库',
    shortLabel: '错题本',
    icon: CupertinoIcons.bookmark,
    selectedIcon: CupertinoIcons.bookmark_fill,
    group: '核心学习',
    keywords: ['错题', '收藏', '题库笔记', '历史'],
  ),
  CupertinoNavItem(
    route: '/laws-recite',
    label: '法条与背诵',
    shortLabel: '法条',
    icon: CupertinoIcons.book,
    selectedIcon: CupertinoIcons.book_fill,
    group: '核心学习',
    keywords: ['电子法条', '985', '背诵', '卡片'],
  ),
  CupertinoNavItem(
    route: '/courses',
    label: '我的课程',
    shortLabel: '课程',
    icon: CupertinoIcons.play_circle,
    selectedIcon: CupertinoIcons.play_circle_fill,
    group: '核心学习',
    keywords: ['网课', '公开课', '视频', 'course'],
  ),

  // 学习中心 (6)
  CupertinoNavItem(
    route: '/schedule',
    label: '课程表',
    shortLabel: '课表',
    icon: CupertinoIcons.calendar,
    selectedIcon: CupertinoIcons.calendar_today,
    group: '学习中心',
    keywords: ['日历', '周视图', '月视图', 'schedule'],
  ),
  CupertinoNavItem(
    route: '/study-plan',
    label: '学习计划',
    shortLabel: '计划',
    icon: CupertinoIcons.compass,
    selectedIcon: CupertinoIcons.compass_fill,
    group: '学习中心',
    keywords: ['诊断', '每日计划', 'plan'],
  ),
  CupertinoNavItem(
    route: '/course-notes',
    label: '课程笔记',
    shortLabel: '课记',
    icon: CupertinoIcons.square_pencil,
    selectedIcon: CupertinoIcons.square_pencil_fill,
    group: '学习中心',
    keywords: ['随堂笔记', 'notes'],
  ),
  CupertinoNavItem(
    route: '/watch-history',
    label: '观看历史',
    shortLabel: '足迹',
    icon: CupertinoIcons.clock,
    selectedIcon: CupertinoIcons.clock_fill,
    group: '学习中心',
    keywords: ['断点续播', 'history'],
  ),
  CupertinoNavItem(
    route: '/qa',
    label: '答疑',
    shortLabel: '答疑',
    icon: CupertinoIcons.chat_bubble_2,
    selectedIcon: CupertinoIcons.chat_bubble_2_fill,
    group: '学习中心',
    keywords: ['提问', '老师回复', 'qa'],
  ),
  CupertinoNavItem(
    route: '/notices',
    label: '通知',
    shortLabel: '通知',
    icon: CupertinoIcons.bell,
    selectedIcon: CupertinoIcons.bell_fill,
    group: '学习中心',
    keywords: ['消息', '公告', 'notice'],
  ),

  // 拓展与工具 (6)
  CupertinoNavItem(
    route: '/search-question',
    label: '搜题',
    shortLabel: '搜题',
    icon: CupertinoIcons.search,
    selectedIcon: CupertinoIcons.search_circle_fill,
    group: '拓展与工具',
    keywords: ['搜索题目', '题号', 'search'],
  ),
  CupertinoNavItem(
    route: '/selected-case',
    label: '精选案例',
    shortLabel: '案例',
    icon: CupertinoIcons.briefcase,
    selectedIcon: CupertinoIcons.briefcase_fill,
    group: '拓展与工具',
    keywords: ['主观题', '案例', '法考'],
  ),
  CupertinoNavItem(
    route: '/quizzes',
    label: '效果测试',
    shortLabel: '测试',
    icon: CupertinoIcons.checkmark_shield,
    selectedIcon: CupertinoIcons.checkmark_shield_fill,
    group: '拓展与工具',
    keywords: ['模考', '随堂测试', '每日打卡', 'quiz'],
  ),
  CupertinoNavItem(
    route: '/experience',
    label: '经验贴',
    shortLabel: '经验',
    icon: CupertinoIcons.sparkles,
    selectedIcon: CupertinoIcons.star_fill,
    group: '拓展与工具',
    keywords: ['经验分享', '高分', '过关'],
  ),
  CupertinoNavItem(
    route: '/news',
    label: '资讯',
    shortLabel: '资讯',
    icon: CupertinoIcons.news,
    selectedIcon: CupertinoIcons.news_solid,
    group: '拓展与工具',
    keywords: ['大纲', '公告', '政策', 'news'],
  ),
  CupertinoNavItem(
    route: '/settings',
    label: '设置',
    shortLabel: '设置',
    icon: CupertinoIcons.slider_horizontal_3,
    selectedIcon: CupertinoIcons.gear_alt_fill,
    group: '拓展与工具',
    keywords: ['主题', '明暗', '缓存', '同步', 'settings'],
  ),
];

const List<String> kCupertinoPrimaryRoutes = [
  '/',
  '/question-bank',
  '/courses',
  '/personal-bank',
  '/laws-recite',
];

List<CupertinoNavItem> get kCupertinoPrimaryDestinations =>
    kCupertinoPrimaryRoutes
        .map((r) => kCupertinoNavDestinations.firstWhere((d) => d.route == r))
        .toList();

class _OpenSpotlightIntent extends Intent {
  const _OpenSpotlightIntent();
}

/// Three-device Apple HIG adaptive shell built exclusively on `cupertino_ui`:
/// - Desktop (`>= 1200dp`): Translucent `CupertinoWindowTitleBar` + collapsible macOS sidebar (252 ↔ 72dp) + `Ctrl+K` Spotlight modal
/// - Pad (`600-1199dp`): 72dp translucent sidebar rail + Apple grouped full-directory modal sheet
/// - Phone (`< 600dp`): Translucent `CupertinoNavigationBar` + bottom 5-tab `CupertinoTabBar` + 「全部」Apple grouped sheet
class CupertinoAppShell extends ConsumerStatefulWidget {
  const CupertinoAppShell({
    super.key,
    required this.currentPath,
    required this.child,
    this.forceShowWindowsTitleBarForTest = false,
  });

  final String currentPath;
  final Widget child;
  final bool forceShowWindowsTitleBarForTest;

  @override
  ConsumerState<CupertinoAppShell> createState() => _CupertinoAppShellState();
}

class _CupertinoAppShellState extends ConsumerState<CupertinoAppShell> {
  final GlobalKey _shellChildKey = GlobalKey();

  int _primaryIndexFor(String path) {
    final idx = kCupertinoPrimaryRoutes.indexWhere((r) {
      if (r == '/') return path == '/';
      if (r == '/courses' && path.startsWith('/course/')) return true;
      return path.startsWith(r);
    });
    return idx >= 0 ? idx : 0;
  }

  CupertinoNavItem _currentDestination(String path) {
    for (final item in kCupertinoNavDestinations) {
      if (item.route == '/' && path == '/') return item;
      if (item.route != '/' && path.startsWith(item.route)) return item;
    }
    if (path.startsWith('/course/')) {
      return kCupertinoNavDestinations.firstWhere((e) => e.route == '/courses');
    }
    return kCupertinoNavDestinations.first;
  }

  void _cycleThemeMode() {
    final current = ref.read(preferencesProvider).uiThemeMode;
    final next = switch (current) {
      UiThemeMode.system => UiThemeMode.light,
      UiThemeMode.light => UiThemeMode.dark,
      UiThemeMode.dark => UiThemeMode.system,
    };
    HapticFeedback.selectionClick();
    ref.read(preferencesProvider.notifier).setUiThemeMode(next);
  }

  IconData _themeIcon(UiThemeMode mode) => switch (mode) {
        UiThemeMode.system => CupertinoIcons.circle_lefthalf_fill,
        UiThemeMode.light => CupertinoIcons.sun_max_fill,
        UiThemeMode.dark => CupertinoIcons.moon_fill,
      };

  Future<void> _openSpotlight() async {
    final isFashuo = ref.read(activeBusinessTypeProvider) == BusinessType.fashuo;
    await showCupertinoDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => _SpotlightPaletteModal(
        isFashuo: isFashuo,
        onNavigate: (route) {
          Navigator.of(ctx).pop();
          context.go(route);
        },
        onCycleTheme: () {
          Navigator.of(ctx).pop();
          _cycleThemeMode();
        },
        onToggleExam: () {
          Navigator.of(ctx).pop();
          final cur = ref.read(activeBusinessTypeProvider);
          ref.read(sessionProvider.notifier).switchBusinessType(
                cur == BusinessType.fakao
                    ? BusinessType.fashuo
                    : BusinessType.fakao,
              );
        },
        onFlushSync: () {
          Navigator.of(ctx).pop();
          ref.read(syncSummaryProvider.notifier).flushNow();
        },
      ),
    );
  }

  Future<void> _openDirectorySheet(CupertinoNavItem currentDest) async {
    final session = ref.read(sessionProvider);
    await showCupertinoAdaptiveModal<void>(
      context: context,
      title: '全部功能',
      maxDialogWidth: 460,
      builder: (ctx) {
        final p = ctx.qmCupertino;
        const groups = ['核心学习', '学习中心', '拓展与工具'];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CupertinoGroupedCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              onTap: () {
                Navigator.of(ctx).pop();
                context.go(session.isAuthenticated ? '/settings' : '/login');
              },
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: p.accentTint,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      session.isAuthenticated
                          ? CupertinoIcons.person_fill
                          : CupertinoIcons.person_badge_plus_fill,
                      size: 18,
                      color: p.accent,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          session.isAuthenticated
                              ? (session.nickname?.isNotEmpty == true
                                  ? session.nickname!
                                  : '已登录')
                              : '点击登录账号',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: p.label,
                            decoration: TextDecoration.none,
                          ),
                        ),
                        Text(
                          session.isAuthenticated
                              ? '管理账号、外观与同步'
                              : '扫码或短信验证码登录',
                          style: TextStyle(
                            fontSize: 12,
                            color: p.secondaryLabel,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const CupertinoListTileChevron(),
                ],
              ),
            ),
            const SizedBox(height: 14),
            for (final group in groups) ...[
              CupertinoSectionHeader(title: group),
              CupertinoListSection.insetGrouped(
                margin: const EdgeInsets.only(bottom: 14),
                backgroundColor: CupertinoColors.transparent,
                children: [
                  for (final item in kCupertinoNavDestinations
                      .where((d) => d.group == group))
                    CupertinoListTile.notched(
                      backgroundColor: currentDest.route == item.route
                          ? p.accentTint
                          : p.cardBg,
                      leading: Icon(
                        currentDest.route == item.route
                            ? item.selectedIcon
                            : item.icon,
                        size: 20,
                        color: currentDest.route == item.route
                            ? p.accent
                            : p.secondaryLabel,
                      ),
                      title: Text(
                        item.label,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: currentDest.route == item.route
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: currentDest.route == item.route
                              ? p.accent
                              : p.label,
                        ),
                      ),
                      trailing: currentDest.route == item.route
                          ? Icon(
                              CupertinoIcons.checkmark_alt,
                              size: 16,
                              color: p.accent,
                            )
                          : const CupertinoListTileChevron(),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        context.go(item.route);
                      },
                    ),
                ],
              ),
            ],
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final uiThemeMode = ref.watch(
      preferencesProvider.select((p) => p.uiThemeMode),
    );
    final sidebarCollapsed = ref.watch(
      preferencesProvider.select((p) => p.sidebarCollapsed),
    );
    final session = ref.watch(sessionProvider);
    final isPlayerFullscreen = ref.watch(playerFullscreenProvider);
    final p = context.qmCupertino;
    final currentDest = _currentDestination(widget.currentPath);
    final preservedChild = KeyedSubtree(
      key: _shellChildKey,
      child: widget.child,
    );

    if (isPlayerFullscreen) {
      return CupertinoPageScaffold(
        backgroundColor: const Color(0xFF0B1110),
        child: preservedChild,
      );
    }

    final overlay = SystemUiOverlayStyle(
      statusBarColor: CupertinoColors.transparent,
      systemNavigationBarColor: CupertinoColors.transparent,
      statusBarIconBrightness: p.isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarIconBrightness:
          p.isDark ? Brightness.light : Brightness.dark,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlay,
      child: Shortcuts(
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.keyK, control: true):
              _OpenSpotlightIntent(),
          SingleActivator(LogicalKeyboardKey.keyK, meta: true):
              _OpenSpotlightIntent(),
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            _OpenSpotlightIntent: CallbackAction<_OpenSpotlightIntent>(
              onInvoke: (_) {
                _openSpotlight();
                return null;
              },
            ),
          },
          child: Focus(
            autofocus: true,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                if (QingMeiBreakpoints.isPhone(width)) {
                  return _buildPhoneLayout(
                    context,
                    currentDest,
                    uiThemeMode,
                    session,
                    p,
                    preservedChild,
                  );
                }
                if (QingMeiBreakpoints.isPad(width)) {
                  return _buildPadLayout(
                    context,
                    currentDest,
                    uiThemeMode,
                    session,
                    p,
                    preservedChild,
                  );
                }
                return _buildDesktopLayout(
                  context,
                  currentDest,
                  uiThemeMode,
                  sidebarCollapsed,
                  session,
                  p,
                  preservedChild,
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopLayout(
    BuildContext context,
    CupertinoNavItem currentDest,
    UiThemeMode uiThemeMode,
    bool collapsed,
    AuthSessionInfo session,
    QingMeiCupertinoPalette p,
    Widget preservedChild,
  ) {
    final sidebarWidth = collapsed
        ? QingMeiCupertinoMetrics.sidebarCollapsedWidth
        : QingMeiCupertinoMetrics.sidebarExpandedWidth;
    return CupertinoPageScaffold(
      backgroundColor: p.groupedBg,
      child: Column(
        children: [
          CupertinoWindowTitleBar(
            forceShowForTest: widget.forceShowWindowsTitleBarForTest,
            leading: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  button: true,
                  label: collapsed ? '展开侧栏' : '折叠侧栏',
                  child: CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: const Size(32, 32),
                    onPressed: () => ref
                        .read(preferencesProvider.notifier)
                        .toggleSidebarCollapsed(),
                    child: Icon(
                      CupertinoIcons.sidebar_left,
                      size: 19,
                      color: collapsed ? p.secondaryLabel : p.accent,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                const CupertinoBrandMark(size: 24, showLabel: true),
              ],
            ),
            center: GestureDetector(
              onTap: _openSpotlight,
              child: Container(
                width: 300,
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: p.tertiaryFill,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: p.separator.withValues(alpha: 0.6),
                    width: QingMeiCupertinoMetrics.hairline,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.search,
                      size: 14,
                      color: p.secondaryLabel,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '搜索页面或命令...',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: p.secondaryLabel,
                          decoration: TextDecoration.none,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: p.cardBg,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(
                          color: p.separator,
                          width: QingMeiCupertinoMetrics.hairline,
                        ),
                      ),
                      child: Text(
                        'Ctrl+K',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: p.secondaryLabel,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            trailing: [
              const CupertinoExamSwitcher(compact: true),
              const SizedBox(width: 8),
              const CupertinoSyncBadge(),
              const SizedBox(width: 4),
              CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(30, 30),
                onPressed: _cycleThemeMode,
                child: Icon(
                  _themeIcon(uiThemeMode),
                  size: 17,
                  color: p.secondaryLabel,
                ),
              ),
              _CupertinoUserChip(
                session: session,
                onTap: () => context
                    .go(session.isAuthenticated ? '/settings' : '/login'),
              ),
            ],
          ),
          Expanded(
            child: Row(
              children: [
                RepaintBoundary(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    curve: Curves.easeOutCubic,
                    width: sidebarWidth,
                    decoration: BoxDecoration(
                      color: p.sidebarBg,
                      border: Border(
                        right: BorderSide(
                          color: p.separator,
                          width: QingMeiCupertinoMetrics.hairline,
                        ),
                      ),
                    ),
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: sidebarWidth,
                        maxWidth: sidebarWidth,
                        child: collapsed
                            ? _buildCollapsedRail(context, currentDest, p)
                            : _buildExpandedSidebar(context, currentDest, p),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: RepaintBoundary(
                    child: ColoredBox(
                      color: p.groupedBg,
                      child: preservedChild,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPadLayout(
    BuildContext context,
    CupertinoNavItem currentDest,
    UiThemeMode uiThemeMode,
    AuthSessionInfo session,
    QingMeiCupertinoPalette p,
    Widget preservedChild,
  ) {
    return CupertinoPageScaffold(
      backgroundColor: p.groupedBg,
      child: SafeArea(
        child: Column(
          children: [
            CupertinoWindowTitleBar(
              forceShowForTest: widget.forceShowWindowsTitleBarForTest,
            ),
            Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: p.barBg,
                border: Border(
                  bottom: BorderSide(
                    color: p.separator,
                    width: QingMeiCupertinoMetrics.hairline,
                  ),
                ),
              ),
              child: Row(
                children: [
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: const Size(34, 34),
                    onPressed: () => _openDirectorySheet(currentDest),
                    child: Icon(
                      CupertinoIcons.sidebar_left,
                      size: 20,
                      color: p.accent,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const CupertinoBrandMark(size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      currentDest.label,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: p.label,
                        decoration: TextDecoration.none,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const CupertinoExamSwitcher(compact: true),
                  const SizedBox(width: 8),
                  const CupertinoSyncBadge(compact: true),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: const Size(32, 32),
                    onPressed: _cycleThemeMode,
                    child: Icon(
                      _themeIcon(uiThemeMode),
                      size: 18,
                      color: p.secondaryLabel,
                    ),
                  ),
                  _CupertinoUserChip(
                    session: session,
                    compact: true,
                    onTap: () => context
                        .go(session.isAuthenticated ? '/settings' : '/login'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Row(
                children: [
                  RepaintBoundary(
                    child: Container(
                      width: QingMeiCupertinoMetrics.sidebarCollapsedWidth,
                      decoration: BoxDecoration(
                        color: p.sidebarBg,
                        border: Border(
                          right: BorderSide(
                            color: p.separator,
                            width: QingMeiCupertinoMetrics.hairline,
                          ),
                        ),
                      ),
                      child: _buildCollapsedRail(context, currentDest, p),
                    ),
                  ),
                  Expanded(
                    child: RepaintBoundary(
                      child: ColoredBox(
                        color: p.groupedBg,
                        child: preservedChild,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPhoneLayout(
    BuildContext context,
    CupertinoNavItem currentDest,
    UiThemeMode uiThemeMode,
    AuthSessionInfo session,
    QingMeiCupertinoPalette p,
    Widget preservedChild,
  ) {
    final primaries = kCupertinoPrimaryDestinations;
    final selectedIdx = _primaryIndexFor(widget.currentPath);
    final isSubCourseRoute = widget.currentPath.startsWith('/course/');

    return CupertinoPageScaffold(
      backgroundColor: p.groupedBg,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: p.barBg,
        border: Border(
          bottom: BorderSide(
            color: p.separator,
            width: QingMeiCupertinoMetrics.hairline,
          ),
        ),
        leading: isSubCourseRoute
            ? CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(32, 32),
                onPressed: () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/courses');
                  }
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(CupertinoIcons.back, size: 22, color: p.accent),
                    Text('返回', style: TextStyle(fontSize: 15, color: p.accent)),
                  ],
                ),
              )
            : CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(32, 32),
                onPressed: () => _openDirectorySheet(currentDest),
                child: Icon(
                  CupertinoIcons.square_grid_2x2,
                  size: 20,
                  color: p.accent,
                ),
              ),
        middle: Text(
          currentDest.label,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CupertinoExamSwitcher(compact: true),
            const SizedBox(width: 4),
            CupertinoButton(
              padding: const EdgeInsets.only(left: 4),
              minimumSize: const Size(28, 28),
              onPressed: _cycleThemeMode,
              child: Icon(
                _themeIcon(uiThemeMode),
                size: 18,
                color: p.accent,
              ),
            ),
          ],
        ),
      ),
      child: Column(
        children: [
          Expanded(
            child: SafeArea(
              bottom: false,
              child: RepaintBoundary(child: preservedChild),
            ),
          ),
          CupertinoTabBar(
            currentIndex: selectedIdx,
            backgroundColor: p.barBg,
            activeColor: p.accent,
            inactiveColor: p.secondaryLabel,
            border: Border(
              top: BorderSide(
                color: p.separator,
                width: QingMeiCupertinoMetrics.hairline,
              ),
            ),
            onTap: (idx) {
              HapticFeedback.selectionClick();
              context.go(primaries[idx].route);
            },
            items: [
              for (final item in primaries)
                BottomNavigationBarItem(
                  icon: Icon(item.icon, size: 22),
                  activeIcon: Icon(item.selectedIcon, size: 22),
                  label: item.shortLabel,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCollapsedRail(
    BuildContext context,
    CupertinoNavItem currentDest,
    QingMeiCupertinoPalette p,
  ) {
    final primaries = kCupertinoPrimaryDestinations;
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: IntrinsicHeight(
            child: Column(
              children: [
                const SizedBox(height: 10),
                for (final item in primaries) ...[
                  _CupertinoRailItem(
                    item: item,
                    selected: currentDest.route == item.route,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      context.go(item.route);
                    },
                  ),
                  const SizedBox(height: 4),
                ],
                const Spacer(),
                _CupertinoRailIconAction(
                  icon: CupertinoIcons.search,
                  label: '搜索',
                  selected: false,
                  onTap: _openSpotlight,
                ),
                const SizedBox(height: 4),
                _CupertinoRailIconAction(
                  icon: CupertinoIcons.square_grid_2x2,
                  label: '全部',
                  selected:
                      !kCupertinoPrimaryRoutes.contains(currentDest.route) &&
                          currentDest.route != '/settings',
                  onTap: () => _openDirectorySheet(currentDest),
                ),
                const SizedBox(height: 4),
                _CupertinoRailIconAction(
                  icon: CupertinoIcons.gear_alt_fill,
                  label: '设置',
                  selected: currentDest.route == '/settings',
                  onTap: () => context.go('/settings'),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedSidebar(
    BuildContext context,
    CupertinoNavItem currentDest,
    QingMeiCupertinoPalette p,
  ) {
    const groups = ['核心学习', '学习中心', '拓展与工具'];
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 16),
      children: [
        for (final group in groups) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 12, 10, 5),
            child: Text(
              group,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: p.secondaryLabel,
                letterSpacing: 0.1,
                decoration: TextDecoration.none,
              ),
            ),
          ),
          for (final item
              in kCupertinoNavDestinations.where((d) => d.group == group))
            _CupertinoSidebarRow(
              item: item,
              selected: currentDest.route == item.route,
              onTap: () {
                HapticFeedback.selectionClick();
                context.go(item.route);
              },
            ),
        ],
      ],
    );
  }
}

class _CupertinoRailItem extends StatelessWidget {
  const _CupertinoRailItem({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final CupertinoNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        width: 58,
        padding: const EdgeInsets.symmetric(vertical: 7),
        decoration: BoxDecoration(
          color: selected ? p.accentTint : CupertinoColors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? item.selectedIcon : item.icon,
              size: 20,
              color: selected ? p.accent : p.secondaryLabel,
            ),
            const SizedBox(height: 3),
            Text(
              item.shortLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? p.accent : p.secondaryLabel,
                decoration: TextDecoration.none,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CupertinoRailIconAction extends StatelessWidget {
  const _CupertinoRailIconAction({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 56,
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          color: selected ? p.accentTint : CupertinoColors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 18,
              color: selected ? p.accent : p.secondaryLabel,
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                color: selected ? p.accent : p.secondaryLabel,
                decoration: TextDecoration.none,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CupertinoSidebarRow extends StatefulWidget {
  const _CupertinoSidebarRow({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final CupertinoNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_CupertinoSidebarRow> createState() => _CupertinoSidebarRowState();
}

class _CupertinoSidebarRowState extends State<_CupertinoSidebarRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final bg = widget.selected
        ? p.accent
        : (_hovered ? p.tertiaryFill : CupertinoColors.transparent);
    final fg = widget.selected ? CupertinoColors.white : p.label;
    final iconColor = widget.selected ? CupertinoColors.white : p.accent;

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7.5),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(
                  widget.selected ? widget.item.selectedIcon : widget.item.icon,
                  size: 17,
                  color: iconColor,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    widget.item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight:
                          widget.selected ? FontWeight.w600 : FontWeight.w400,
                      color: fg,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CupertinoUserChip extends StatelessWidget {
  const _CupertinoUserChip({
    required this.session,
    required this.onTap,
    this.compact = false,
  });

  final AuthSessionInfo session;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final label = session.isAuthenticated
        ? (session.nickname?.isNotEmpty == true ? session.nickname! : '已登录')
        : '登录';

    return CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      minimumSize: Size.zero,
      onPressed: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 7 : 9,
          vertical: 4,
        ),
        decoration: BoxDecoration(
          color: session.isAuthenticated ? p.tertiaryFill : p.accentTint,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              session.isAuthenticated
                  ? CupertinoIcons.person_crop_circle_fill
                  : CupertinoIcons.person_crop_circle,
              size: 16,
              color: session.isAuthenticated ? p.secondaryLabel : p.accent,
            ),
            if (!compact) ...[
              const SizedBox(width: 5),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 88),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: session.isAuthenticated ? p.label : p.accent,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SpotlightPaletteModal extends StatefulWidget {
  const _SpotlightPaletteModal({
    required this.isFashuo,
    required this.onNavigate,
    required this.onCycleTheme,
    required this.onToggleExam,
    required this.onFlushSync,
  });

  final bool isFashuo;
  final ValueChanged<String> onNavigate;
  final VoidCallback onCycleTheme;
  final VoidCallback onToggleExam;
  final VoidCallback onFlushSync;

  @override
  State<_SpotlightPaletteModal> createState() => _SpotlightPaletteModalState();
}

class _SpotlightPaletteModalState extends State<_SpotlightPaletteModal> {
  final _ctrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final q = _query.trim().toLowerCase();
    final matched = kCupertinoNavDestinations.where((item) {
      if (widget.isFashuo && item.route == '/selected-case') return false;
      if (q.isEmpty) return true;
      return item.label.toLowerCase().contains(q) ||
          item.group.toLowerCase().contains(q) ||
          item.keywords.any((k) => k.toLowerCase().contains(q));
    }).toList();

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540, maxHeight: 500),
          child: Container(
            decoration: BoxDecoration(
              color: p.cardBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: p.separator,
                width: QingMeiCupertinoMetrics.hairline,
              ),
              boxShadow: [
                BoxShadow(
                  color: CupertinoColors.black
                      .withValues(alpha: p.isDark ? 0.45 : 0.16),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
                        child: CupertinoSearchTextField(
                          controller: _ctrl,
                          autofocus: true,
                          placeholder: '快速跳转页面或执行命令...',
                          onChanged: (v) => setState(() => _query = v),
                          onSubmitted: (_) {
                            if (matched.isNotEmpty) {
                              widget.onNavigate(matched.first.route);
                            }
                          },
                        ),
                      ),
                      Container(
                        height: QingMeiCupertinoMetrics.hairline,
                        color: p.separator,
                      ),
                      Flexible(
                        child: ListView(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          shrinkWrap: true,
                          children: [
                            if (q.isEmpty) ...[
                              _SpotlightRow(
                                icon: CupertinoIcons.circle_lefthalf_fill,
                                title: '切换浅色/深色/系统',
                                subtitle: '外观命令',
                                onTap: widget.onCycleTheme,
                              ),
                              _SpotlightRow(
                                icon: CupertinoIcons.arrow_2_squarepath,
                                title: '切换法考 / 法硕',
                                subtitle: '考试类型',
                                onTap: widget.onToggleExam,
                              ),
                              _SpotlightRow(
                                icon: CupertinoIcons.cloud_upload,
                                title: '立即同步离线草稿',
                                subtitle: '同步命令',
                                onTap: widget.onFlushSync,
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 6,
                                ),
                                child: Container(
                                  height: QingMeiCupertinoMetrics.hairline,
                                  color: p.separator,
                                ),
                              ),
                            ],
                            for (final item in matched)
                              _SpotlightRow(
                                icon: item.icon,
                                title: item.label,
                                subtitle: item.group,
                                onTap: () => widget.onNavigate(item.route),
                              ),
                            if (matched.isEmpty)
                              Padding(
                                padding: const EdgeInsets.all(24),
                                child: Center(
                                  child: Text(
                                    '未找到匹配页面',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: p.secondaryLabel,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _SpotlightRow extends StatefulWidget {
  const _SpotlightRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  State<_SpotlightRow> createState() => _SpotlightRowState();
}

class _SpotlightRowState extends State<_SpotlightRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1.5),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: _hovered ? p.accentTint : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(widget.icon, size: 18, color: p.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: p.label,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
              Text(
                widget.subtitle,
                style: TextStyle(
                  fontSize: 12,
                  color: p.secondaryLabel,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
