import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/models/common_models.dart';
import '../core/state/app_providers.dart';
import '../core/theme/qingmei_theme.dart';
import 'exam_switcher.dart';
import 'qingmei_brand_icon.dart';
import 'sync_badge.dart';
import 'window_titlebar.dart';

class NavDestinationItem {
  const NavDestinationItem({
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

/// Complete 17-item navigation hierarchy matching the NotebookLM × MD3 specification.
const List<NavDestinationItem> kAllNavDestinations = [
  // 核心学习 (5)
  NavDestinationItem(
    route: '/',
    label: '工作台',
    shortLabel: '工作台',
    icon: Icons.home_outlined,
    selectedIcon: Icons.home_rounded,
    group: '核心学习',
    keywords: ['首页', '工作台', 'home', 'dashboard'],
  ),
  NavDestinationItem(
    route: '/question-bank',
    label: '题库',
    shortLabel: '题库',
    icon: Icons.quiz_outlined,
    selectedIcon: Icons.quiz_rounded,
    group: '核心学习',
    keywords: ['刷题', '真题', '组卷', 'question', 'bank'],
  ),
  NavDestinationItem(
    route: '/personal-bank',
    label: '我的题库',
    shortLabel: '错题本',
    icon: Icons.bookmark_border_rounded,
    selectedIcon: Icons.bookmarks_rounded,
    group: '核心学习',
    keywords: ['错题', '收藏', '题库笔记', '历史'],
  ),
  NavDestinationItem(
    route: '/laws-recite',
    label: '法条与背诵',
    shortLabel: '法条',
    icon: Icons.gavel_outlined,
    selectedIcon: Icons.gavel_rounded,
    group: '核心学习',
    keywords: ['电子法条', '985', '背诵', '卡片'],
  ),
  NavDestinationItem(
    route: '/courses',
    label: '我的课程',
    shortLabel: '课程',
    icon: Icons.play_circle_outline_rounded,
    selectedIcon: Icons.play_circle_rounded,
    group: '核心学习',
    keywords: ['网课', '公开课', '视频', 'course'],
  ),

  // 学习中心 (6)
  NavDestinationItem(
    route: '/schedule',
    label: '课程表',
    shortLabel: '课表',
    icon: Icons.calendar_month_outlined,
    selectedIcon: Icons.calendar_month_rounded,
    group: '学习中心',
    keywords: ['日历', '周视图', '月视图', 'schedule'],
  ),
  NavDestinationItem(
    route: '/study-plan',
    label: '学习计划',
    shortLabel: '计划',
    icon: Icons.route_outlined,
    selectedIcon: Icons.route_rounded,
    group: '学习中心',
    keywords: ['诊断', '每日计划', 'plan'],
  ),
  NavDestinationItem(
    route: '/course-notes',
    label: '课程笔记',
    shortLabel: '课记',
    icon: Icons.edit_note_outlined,
    selectedIcon: Icons.edit_note_rounded,
    group: '学习中心',
    keywords: ['随堂笔记', 'notes'],
  ),
  NavDestinationItem(
    route: '/watch-history',
    label: '观看历史',
    shortLabel: '足迹',
    icon: Icons.history_rounded,
    selectedIcon: Icons.history_rounded,
    group: '学习中心',
    keywords: ['断点续播', 'history'],
  ),
  NavDestinationItem(
    route: '/qa',
    label: '答疑',
    shortLabel: '答疑',
    icon: Icons.forum_outlined,
    selectedIcon: Icons.forum_rounded,
    group: '学习中心',
    keywords: ['提问', '老师回复', 'qa'],
  ),
  NavDestinationItem(
    route: '/notices',
    label: '通知',
    shortLabel: '通知',
    icon: Icons.notifications_none_rounded,
    selectedIcon: Icons.notifications_rounded,
    group: '学习中心',
    keywords: ['消息', '公告', 'notice'],
  ),

  // 拓展与工具 (6)
  NavDestinationItem(
    route: '/search-question',
    label: '搜题',
    shortLabel: '搜题',
    icon: Icons.manage_search_rounded,
    selectedIcon: Icons.manage_search_rounded,
    group: '拓展与工具',
    keywords: ['搜索题目', '题号', 'search'],
  ),
  NavDestinationItem(
    route: '/selected-case',
    label: '精选案例',
    shortLabel: '案例',
    icon: Icons.balance_outlined,
    selectedIcon: Icons.balance_rounded,
    group: '拓展与工具',
    keywords: ['主观题', '案例', '法考'],
  ),
  NavDestinationItem(
    route: '/quizzes',
    label: '效果测试',
    shortLabel: '测试',
    icon: Icons.fact_check_outlined,
    selectedIcon: Icons.fact_check_rounded,
    group: '拓展与工具',
    keywords: ['模考', '随堂测试', '每日打卡', 'quiz'],
  ),
  NavDestinationItem(
    route: '/experience',
    label: '经验贴',
    shortLabel: '经验',
    icon: Icons.auto_stories_outlined,
    selectedIcon: Icons.auto_stories_rounded,
    group: '拓展与工具',
    keywords: ['经验分享', '高分', '过关'],
  ),
  NavDestinationItem(
    route: '/news',
    label: '资讯',
    shortLabel: '资讯',
    icon: Icons.newspaper_outlined,
    selectedIcon: Icons.newspaper_rounded,
    group: '拓展与工具',
    keywords: ['大纲', '公告', '政策', 'news'],
  ),
  NavDestinationItem(
    route: '/settings',
    label: '设置',
    shortLabel: '设置',
    icon: Icons.tune_rounded,
    selectedIcon: Icons.tune_rounded,
    group: '拓展与工具',
    keywords: ['主题', '明暗', '缓存', '同步', 'settings'],
  ),
];

/// Primary 5 destinations shown in Phone NavigationBar and Pad NavigationRail.
const List<String> kPrimaryRoutes = [
  '/',
  '/question-bank',
  '/courses',
  '/personal-bank',
  '/laws-recite',
];

List<NavDestinationItem> get kPrimaryNavDestinations => kPrimaryRoutes
    .map((r) => kAllNavDestinations.firstWhere((d) => d.route == r))
    .toList();

class _OpenCommandPaletteIntent extends Intent {
  const _OpenCommandPaletteIntent();
}

/// Three-device adaptive MD3 × NotebookLM shell:
/// - PC (`>= 1200dp`): Custom Windows frameless titlebar + collapsible sidebar (264dp ↔ 80dp) + 24dp paper workspace cabin + `Ctrl+K` palette
/// - Pad (`600-1199dp`): Left 80dp native `NavigationRail` + full `NavigationDrawer` + 24dp paper cabin
/// - Phone (`< 600dp`): Edge-to-Edge AppBar + bottom 5-Tab `NavigationBar` + edge-swipe `NavigationDrawer`
class QingMeiAppShell extends ConsumerStatefulWidget {
  const QingMeiAppShell({
    super.key,
    required this.currentPath,
    required this.child,
    this.forceShowWindowsTitleBarForTest = false,
  });

  final String currentPath;
  final Widget child;
  final bool forceShowWindowsTitleBarForTest;

  @override
  ConsumerState<QingMeiAppShell> createState() => _QingMeiAppShellState();
}

class _QingMeiAppShellState extends ConsumerState<QingMeiAppShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final GlobalKey _shellChildKey = GlobalKey();

  int _primaryIndexFor(String path) {
    final idx = kPrimaryRoutes.indexWhere((r) {
      if (r == '/') return path == '/';
      return path.startsWith(r);
    });
    return idx >= 0 ? idx : 0;
  }

  NavDestinationItem _currentDestination(String path) {
    for (final item in kAllNavDestinations) {
      if (item.route == '/' && path == '/') return item;
      if (item.route != '/' && path.startsWith(item.route)) return item;
    }
    if (path.startsWith('/course/')) {
      return kAllNavDestinations.firstWhere((e) => e.route == '/courses');
    }
    return kAllNavDestinations.first;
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
        UiThemeMode.system => Icons.brightness_auto_rounded,
        UiThemeMode.light => Icons.light_mode_rounded,
        UiThemeMode.dark => Icons.dark_mode_rounded,
      };

  Future<void> _openCommandPalette() async {
    final biz = ref.read(activeBusinessTypeProvider);
    await showDialog<void>(
      context: context,
      builder: (ctx) => _CommandPaletteDialog(
        businessType: biz,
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
                cur == BusinessType.fakao ? BusinessType.fashuo : BusinessType.fakao,
              );
        },
        onFlushSync: () {
          Navigator.of(ctx).pop();
          ref.read(syncSummaryProvider.notifier).flushNow();
        },
      ),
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
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final currentDest = _currentDestination(widget.currentPath);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final preservedChild = KeyedSubtree(
      key: _shellChildKey,
      child: widget.child,
    );

    if (isPlayerFullscreen) {
      return Scaffold(
        backgroundColor: const Color(0xFF0B1110),
        body: preservedChild,
      );
    }

    // Keep Android Edge-to-Edge status bar / gesture bar icons crisp in light & dark mode.
    final overlay = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlay,
      child: Shortcuts(
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.keyK, control: true):
              _OpenCommandPaletteIntent(),
          SingleActivator(LogicalKeyboardKey.keyK, meta: true):
              _OpenCommandPaletteIntent(),
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            _OpenCommandPaletteIntent: CallbackAction<_OpenCommandPaletteIntent>(
              onInvoke: (_) {
                _openCommandPalette();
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
                    cs,
                    ext,
                    preservedChild,
                  );
                }
                if (QingMeiBreakpoints.isPad(width)) {
                  return _buildPadLayout(
                    context,
                    currentDest,
                    uiThemeMode,
                    session,
                    cs,
                    ext,
                    preservedChild,
                  );
                }
                return _buildDesktopLayout(
                  context,
                  currentDest,
                  uiThemeMode,
                  sidebarCollapsed,
                  session,
                  cs,
                  ext,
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
    NavDestinationItem currentDest,
    UiThemeMode uiThemeMode,
    bool collapsed,
    AuthSessionInfo session,
    ColorScheme cs,
    QingMeiColors ext,
    Widget preservedChild,
  ) {
    final sidebarWidth = collapsed ? 80.0 : 264.0;
    return Scaffold(
      backgroundColor: ext.canvas,
      body: Column(
        children: [
          WindowsTitleBar(
            forceShowForTest: widget.forceShowWindowsTitleBarForTest,
            leading: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: collapsed ? '展开侧栏' : '折叠侧栏',
                  visualDensity: VisualDensity.compact,
                  onPressed: () =>
                      ref.read(preferencesProvider.notifier).toggleSidebarCollapsed(),
                  icon: Icon(
                    collapsed ? Icons.menu_open_rounded : Icons.menu_rounded,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 4),
                _BrandMark(compact: false),
              ],
            ),
            center: InkWell(
              onTap: _openCommandPalette,
              borderRadius: BorderRadius.circular(18),
              child: Container(
                width: 320,
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: ext.surfaceContainer,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: ext.borderSubtle),
                ),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 16, color: cs.onSurfaceVariant),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '搜索页面或命令...',
                        style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: ext.surfacePaper,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: ext.borderSubtle),
                      ),
                      child: Text(
                        'Ctrl+K',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            trailing: [
              const ExamSwitcher(compact: true),
              const SizedBox(width: 8),
              const SyncBadge(),
              const SizedBox(width: 4),
              IconButton(
                tooltip: '主题：${uiThemeMode.label}',
                visualDensity: VisualDensity.compact,
                onPressed: _cycleThemeMode,
                icon: Icon(_themeIcon(uiThemeMode), size: 19),
              ),
              _UserChip(session: session, onTap: () => context.go(session.isAuthenticated ? '/settings' : '/login')),
            ],
          ),
          Expanded(
            child: Row(
              children: [
                RepaintBoundary(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    curve: Curves.easeOutCubic,
                    width: sidebarWidth,
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: sidebarWidth,
                        maxWidth: sidebarWidth,
                        child: collapsed
                            ? _buildCollapsedRail(context, currentDest, cs)
                            : _buildExpandedSidebar(context, currentDest, cs, ext),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, 4, 14, 14),
                    child: _NotebookPaperCabin(child: preservedChild),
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
    NavDestinationItem currentDest,
    UiThemeMode uiThemeMode,
    AuthSessionInfo session,
    ColorScheme cs,
    QingMeiColors ext,
    Widget preservedChild,
  ) {
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: ext.canvas,
      drawer: _buildFullDrawer(context, currentDest),
      body: SafeArea(
        child: Column(
          children: [
            WindowsTitleBar(forceShowForTest: widget.forceShowWindowsTitleBarForTest),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 14, 8),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '菜单',
                    onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                    icon: const Icon(Icons.menu_rounded),
                  ),
                  const SizedBox(width: 6),
                  _BrandMark(compact: true),
                  const SizedBox(width: 12),
                  Text(
                    currentDest.label,
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  const ExamSwitcher(compact: true),
                  const SizedBox(width: 8),
                  const SyncBadge(compact: true),
                  IconButton(
                    tooltip: '主题：${uiThemeMode.label}',
                    onPressed: _cycleThemeMode,
                    icon: Icon(_themeIcon(uiThemeMode), size: 20),
                  ),
                  _UserChip(
                    session: session,
                    compact: true,
                    onTap: () => context.go(session.isAuthenticated ? '/settings' : '/login'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Row(
                children: [
                  RepaintBoundary(
                    child: SizedBox(
                      width: 80,
                      child: _buildCollapsedRail(context, currentDest, cs),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(0, 0, 12, 12),
                      child: _NotebookPaperCabin(child: preservedChild),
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
    NavDestinationItem currentDest,
    UiThemeMode uiThemeMode,
    AuthSessionInfo session,
    ColorScheme cs,
    QingMeiColors ext,
    Widget preservedChild,
  ) {
    final selectedIdx = _primaryIndexFor(widget.currentPath);
    final primaries = kPrimaryNavDestinations;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: ext.surfacePaper,
      drawer: _buildFullDrawer(context, currentDest),
      appBar: AppBar(
        backgroundColor: ext.surfacePaper,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          tooltip: '菜单',
          onPressed: () => _scaffoldKey.currentState?.openDrawer(),
          icon: const Icon(Icons.menu_rounded),
        ),
        titleSpacing: 0,
        title: Text(
          currentDest.label,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          const ExamSwitcher(compact: true),
          const SizedBox(width: 4),
          const SyncBadge(compact: true),
          IconButton(
            tooltip: '主题：${uiThemeMode.label}',
            visualDensity: VisualDensity.compact,
            onPressed: _cycleThemeMode,
            icon: Icon(_themeIcon(uiThemeMode), size: 20),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: RepaintBoundary(child: preservedChild),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: selectedIdx,
        onDestinationSelected: (idx) {
          HapticFeedback.selectionClick();
          context.go(primaries[idx].route);
        },
        destinations: [
          for (final item in primaries)
            NavigationDestination(
              icon: Icon(item.icon),
              selectedIcon: Icon(item.selectedIcon),
              label: item.shortLabel,
            ),
        ],
      ),
    );
  }

  Widget _buildCollapsedRail(
    BuildContext context,
    NavDestinationItem currentDest,
    ColorScheme cs,
  ) {
    final primaries = kPrimaryNavDestinations;
    final primaryIdx = kPrimaryRoutes.indexOf(currentDest.route);

    return NavigationRail(
      selectedIndex: primaryIdx >= 0 ? primaryIdx : null,
      labelType: NavigationRailLabelType.all,
      onDestinationSelected: (idx) {
        HapticFeedback.selectionClick();
        context.go(primaries[idx].route);
      },
      trailing: Expanded(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '搜索 (Ctrl+K)',
                  onPressed: _openCommandPalette,
                  icon: Icon(Icons.search_rounded, color: cs.onSurfaceVariant),
                ),
                IconButton(
                  tooltip: '设置',
                  onPressed: () => context.go('/settings'),
                  icon: Icon(
                    Icons.tune_rounded,
                    color: currentDest.route == '/settings'
                        ? cs.primary
                        : cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      destinations: [
        for (final item in primaries)
          NavigationRailDestination(
            icon: Icon(item.icon),
            selectedIcon: Icon(item.selectedIcon),
            label: Text(item.shortLabel),
          ),
      ],
    );
  }

  Widget _buildExpandedSidebar(
    BuildContext context,
    NavDestinationItem currentDest,
    ColorScheme cs,
    QingMeiColors ext,
  ) {
    final biz = ref.watch(activeBusinessTypeProvider);
    final destinations = kAllNavDestinations
        .where((d) => biz == BusinessType.fakao || d.route != '/selected-case')
        .toList();
    final groups = ['核心学习', '学习中心', '拓展与工具'];
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
      children: [
        for (final group in groups) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
            child: Text(
              group,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: cs.onSurfaceVariant,
                letterSpacing: 0.4,
              ),
            ),
          ),
          for (final item in destinations.where((d) => d.group == group))
            _SidebarTile(
              item: item,
              selected: currentDest.route == item.route,
              onTap: () => context.go(item.route),
            ),
        ],
      ],
    );
  }

  Widget _buildFullDrawer(BuildContext context, NavDestinationItem currentDest) {
    final cs = Theme.of(context).colorScheme;
    final session = ref.watch(sessionProvider);
    final destinations = kAllNavDestinations
        .where(
          (d) =>
              session.businessType == BusinessType.fakao ||
              d.route != '/selected-case',
        )
        .toList();
    final groups = ['核心学习', '学习中心', '拓展与工具'];

    return NavigationDrawer(
      selectedIndex: destinations
          .indexWhere((d) => d.route == currentDest.route)
          .clamp(0, destinations.length - 1),
      onDestinationSelected: (idx) {
        Navigator.of(context).pop();
        context.go(destinations[idx].route);
      },
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 16, 12),
          child: Row(
            children: [
              const _BrandMark(compact: false),
              const Spacer(),
              TextButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  context.go(session.isAuthenticated ? '/settings' : '/login');
                },
                icon: Icon(
                  session.isAuthenticated
                      ? Icons.account_circle_rounded
                      : Icons.login_rounded,
                  size: 18,
                ),
                label: Text(
                  session.isAuthenticated ? (session.nickname ?? '已登录') : '登录',
                ),
              ),
            ],
          ),
        ),
        for (final group in groups) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 10, 20, 6),
            child: Text(
              group,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
          for (final item in destinations.where((d) => d.group == group))
            NavigationDrawerDestination(
              icon: Icon(item.icon),
              selectedIcon: Icon(item.selectedIcon),
              label: Text(item.label),
            ),
        ],
        const SizedBox(height: 20),
      ],
    );
  }
}

class _NotebookPaperCabin extends StatelessWidget {
  const _NotebookPaperCabin({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ext = context.qmColors;
    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          color: ext.surfacePaper,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: ext.borderSubtle, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

class _SidebarTile extends StatelessWidget {
  const _SidebarTile({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final NavDestinationItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? cs.secondaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(
                  selected ? item.selectedIcon : item.icon,
                  size: 20,
                  color: selected ? cs.primary : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    item.label,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? cs.onSecondaryContainer : cs.onSurface,
                    ),
                    overflow: TextOverflow.ellipsis,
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

class _BrandMark extends StatelessWidget {
  const _BrandMark({required this.compact});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const QingMeiBrandIcon(size: 28, borderRadius: 9),
        if (!compact) ...[
          const SizedBox(width: 8),
          Text(
            '青梅',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: cs.onSurface,
              letterSpacing: -0.3,
            ),
          ),
        ],
      ],
    );
  }
}

class _UserChip extends StatelessWidget {
  const _UserChip({
    required this.session,
    required this.onTap,
    this.compact = false,
  });

  final AuthSessionInfo session;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 13,
              backgroundColor: cs.primaryContainer,
              child: Icon(
                session.isAuthenticated
                    ? Icons.person_rounded
                    : Icons.login_rounded,
                size: 16,
                color: cs.onPrimaryContainer,
              ),
            ),
            if (!compact) ...[
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 96),
                child: Text(
                  session.isAuthenticated ? (session.nickname ?? '已登录') : '登录',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CommandPaletteDialog extends StatefulWidget {
  const _CommandPaletteDialog({
    required this.businessType,
    required this.onNavigate,
    required this.onCycleTheme,
    required this.onToggleExam,
    required this.onFlushSync,
  });

  final BusinessType businessType;
  final ValueChanged<String> onNavigate;
  final VoidCallback onCycleTheme;
  final VoidCallback onToggleExam;
  final VoidCallback onFlushSync;

  @override
  State<_CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends State<_CommandPaletteDialog> {
  final _ctrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final matches = kAllNavDestinations.where((item) {
      if (widget.businessType == BusinessType.fashuo &&
          item.route == '/selected-case') {
        return false;
      }
      if (q.isEmpty) return true;
      return item.label.toLowerCase().contains(q) ||
          item.group.toLowerCase().contains(q) ||
          item.route.toLowerCase().contains(q) ||
          item.keywords.any((k) => k.toLowerCase().contains(q));
    }).toList();

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540, maxHeight: 520),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _ctrl,
                autofocus: true,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded),
                  hintText: '搜索页面或命令...',
                ),
                onChanged: (v) => setState(() => _query = v),
                onSubmitted: (_) {
                  if (matches.isNotEmpty) widget.onNavigate(matches.first.route);
                },
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.brightness_6_rounded, size: 16),
                    label: const Text('切换浅色/深色/系统'),
                    onPressed: widget.onCycleTheme,
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.swap_horiz_rounded, size: 16),
                    label: const Text('切换法考 / 法硕'),
                    onPressed: widget.onToggleExam,
                  ),
                  ActionChip(
                    avatar: const Icon(Icons.sync_rounded, size: 16),
                    label: const Text('立即同步'),
                    onPressed: widget.onFlushSync,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView.builder(
                  itemCount: matches.length,
                  itemBuilder: (_, idx) {
                    final item = matches[idx];
                    return ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      leading: Icon(item.selectedIcon),
                      title: Text(item.label),
                      subtitle: Text(item.group),
                      trailing: const Icon(Icons.arrow_forward_rounded, size: 16),
                      onTap: () => widget.onNavigate(item.route),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
