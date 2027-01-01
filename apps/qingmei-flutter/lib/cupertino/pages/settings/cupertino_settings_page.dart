import 'package:cached_network_image/cached_network_image.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/models/models.dart';
import '../../../core/state/app_providers.dart';
import '../../../core/theme/cupertino_theme.dart';
import '../../../core/theme/qingmei_theme.dart'
    show CbtThemePalette, QingMeiBreakpoints;
import '../../../core/utils/formatters.dart';
import '../../widgets/cupertino_modal.dart';
import '../../widgets/cupertino_state_views.dart';
import '../../widgets/cupertino_toast.dart';

/// Pure Apple HIG Settings page built with `cupertino_ui` (`CupertinoListSection.insetGrouped`).
class CupertinoSettingsPage extends ConsumerStatefulWidget {
  const CupertinoSettingsPage({super.key});

  @override
  ConsumerState<CupertinoSettingsPage> createState() =>
      _CupertinoSettingsPageState();
}

class _CupertinoSettingsPageState extends ConsumerState<CupertinoSettingsPage> {
  List<OfflineDraftItem> _pendingDrafts = const [];
  bool _loadingSync = false;

  CacheStats? _cacheStats;
  bool _loadingCache = true;
  bool _clearingCache = false;
  bool _loggingOut = false;

  @override
  void initState() {
    super.initState();
    _loadAuxData();
  }

  Future<void> _loadAuxData() async {
    await Future.wait([
      _loadPendingSync(),
      _loadCacheStats(),
    ]);
  }

  Future<void> _loadPendingSync() async {
    setState(() => _loadingSync = true);
    try {
      await ref.read(syncSummaryProvider.notifier).refresh();
      final items = await ref.read(qingMeiApiProvider).syncListPending();
      if (!mounted) return;
      setState(() {
        _pendingDrafts = items;
        _loadingSync = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingSync = false);
    }
  }

  Future<void> _flushSyncNow() async {
    await ref.read(syncSummaryProvider.notifier).flushNow();
    await _loadPendingSync();
    if (!mounted) return;
    final summary = ref.read(syncSummaryProvider);
    if (summary.lastError != null && summary.lastError!.isNotEmpty) {
      showCupertinoToast(context, '同步失败：${summary.lastError}', isError: true);
    } else {
      showCupertinoToast(context, '同步完成');
    }
  }

  Future<void> _loadCacheStats() async {
    setState(() => _loadingCache = true);
    try {
      final stats = await ref.read(qingMeiApiProvider).cacheGetStats();
      if (!mounted) return;
      setState(() {
        _cacheStats = stats;
        _loadingCache = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingCache = false);
    }
  }

  Future<void> _confirmAndClearCache() async {
    final confirmed = await showCupertinoConfirmDialog(
      context: context,
      title: '清理缓存',
      content: '将清理本地题目缓存和已下载讲义，不影响云端记录和未同步草稿，需要时会重新下载。',
      confirmText: '清理缓存',
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() => _clearingCache = true);
    try {
      final updated = await ref.read(qingMeiApiProvider).cacheClear();
      if (!mounted) return;
      setState(() {
        _cacheStats = updated;
        _clearingCache = false;
      });
      showCupertinoToast(context, '缓存已清理');
    } catch (e) {
      if (!mounted) return;
      setState(() => _clearingCache = false);
      showCupertinoToast(context, '清理失败：$e', isError: true);
    }
  }

  Future<void> _confirmLogout() async {
    final confirmed = await showCupertinoConfirmDialog(
      context: context,
      title: '退出登录',
      content: '确定退出当前账号？未同步的本地草稿会保留。',
      confirmText: '退出登录',
      isDestructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() => _loggingOut = true);
    await ref.read(sessionProvider.notifier).logout();
    if (!mounted) return;
    setState(() => _loggingOut = false);
    showCupertinoToast(context, '已退出登录');
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final prefs = ref.watch(preferencesProvider);
    final syncSummary = ref.watch(syncSummaryProvider);
    final p = context.qmCupertino;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 16.0 : 28.0;

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        CupertinoSliverRefreshControl(
          onRefresh: () async {
            await ref.read(sessionProvider.notifier).refresh();
            await _loadAuxData();
          },
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(padH, isPhone ? 12 : 22, padH, 36),
          sliver: SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!isPhone) ...[
                      const CupertinoPageHeader(
                        title: '设置',
                        leadingIcon: CupertinoIcons.gear_alt_fill,
                      ),
                      const SizedBox(height: 18),
                    ],

                    // 1. Account (Apple ID style card)
                    const CupertinoSectionHeader(title: '账号'),
                    CupertinoListSection.insetGrouped(
                      margin: EdgeInsets.zero,
                      backgroundColor: CupertinoColors.transparent,
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              _buildAvatar(session, p),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          session.isAuthenticated
                                              ? (session.nickname?.isNotEmpty ==
                                                      true
                                                  ? session.nickname!
                                                  : '已登录用户')
                                              : '未登录',
                                          style: TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.w600,
                                            color: p.label,
                                            decoration: TextDecoration.none,
                                          ),
                                        ),
                                        if (session.isAuthenticated)
                                          CupertinoPillBadge(
                                            label: '已登录',
                                            color: p.success,
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      session.maskedPhone?.isNotEmpty == true
                                          ? session.maskedPhone!
                                          : '登录后同步学习记录与云端数据',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: p.secondaryLabel,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        CupertinoListTile.notched(
                          leading: _LeadingBadge(
                            icon: CupertinoIcons.device_laptop,
                            color: p.secondaryLabel,
                          ),
                          title: const Text('设备 ID'),
                          additionalInfo: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: isPhone ? 130 : 280,
                            ),
                            child: Text(
                              session.deviceId?.isNotEmpty == true
                                  ? session.deviceId!
                                  : '--',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          trailing: session.deviceId?.isNotEmpty == true
                              ? CupertinoButton(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(28, 28),
                                  onPressed: () {
                                    Clipboard.setData(
                                      ClipboardData(text: session.deviceId!),
                                    );
                                    showCupertinoToast(context, '已复制设备 ID');
                                  },
                                  child: Icon(
                                    CupertinoIcons.doc_on_doc,
                                    size: 16,
                                    color: p.accent,
                                  ),
                                )
                              : null,
                        ),
                        CupertinoListTile.notched(
                          leading: _LeadingBadge(
                            icon: session.isAuthenticated
                                ? CupertinoIcons.square_arrow_right
                                : CupertinoIcons.person_badge_plus_fill,
                            color: session.isAuthenticated
                                ? p.destructive
                                : p.accent,
                          ),
                          title: Text(
                            session.isAuthenticated ? '退出登录' : '登录账号',
                            style: TextStyle(
                              color: session.isAuthenticated
                                  ? p.destructive
                                  : p.accent,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          trailing: _loggingOut
                              ? const CupertinoActivityIndicator()
                              : const CupertinoListTileChevron(),
                          onTap: _loggingOut
                              ? null
                              : () {
                                  if (session.isAuthenticated) {
                                    _confirmLogout();
                                  } else {
                                    context.go('/login');
                                  }
                                },
                        ),
                      ],
                    ),

                    const SizedBox(height: 22),

                    // 2. Appearance (Design Language + Brightness + Sidebar)
                    const CupertinoSectionHeader(title: '外观'),
                    CupertinoListSection.insetGrouped(
                      margin: EdgeInsets.zero,
                      backgroundColor: CupertinoColors.transparent,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  _LeadingBadge(
                                    icon: CupertinoIcons.layers_alt_fill,
                                    color: p.accent,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      '界面风格',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                        color: p.label,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              CupertinoSlidingSegmentedControl<UiDesignStyle>(
                                groupValue: prefs.uiDesignStyle,
                                children: const {
                                  UiDesignStyle.material: Padding(
                                    padding: EdgeInsets.symmetric(vertical: 6),
                                    child: Text(
                                      'Material 3',
                                      style: TextStyle(fontSize: 13.5),
                                    ),
                                  ),
                                  UiDesignStyle.cupertino: Padding(
                                    padding: EdgeInsets.symmetric(vertical: 6),
                                    child: Text(
                                      'Cupertino',
                                      style: TextStyle(fontSize: 13.5),
                                    ),
                                  ),
                                },
                                onValueChanged: (style) {
                                  if (style == null ||
                                      style == prefs.uiDesignStyle) {
                                    return;
                                  }
                                  HapticFeedback.selectionClick();
                                  ref
                                      .read(preferencesProvider.notifier)
                                      .setUiDesignStyle(style);
                                },
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  _LeadingBadge(
                                    icon: CupertinoIcons.circle_lefthalf_fill,
                                    color: p.indigo,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      '主题模式',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                        color: p.label,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              CupertinoSlidingSegmentedControl<UiThemeMode>(
                                groupValue: prefs.uiThemeMode,
                                children: const {
                                  UiThemeMode.system: Padding(
                                    padding: EdgeInsets.symmetric(vertical: 6),
                                    child: Text(
                                      '跟随系统',
                                      style: TextStyle(fontSize: 13),
                                    ),
                                  ),
                                  UiThemeMode.light: Padding(
                                    padding: EdgeInsets.symmetric(vertical: 6),
                                    child: Text(
                                      '浅色',
                                      style: TextStyle(fontSize: 13),
                                    ),
                                  ),
                                  UiThemeMode.dark: Padding(
                                    padding: EdgeInsets.symmetric(vertical: 6),
                                    child: Text(
                                      '深色',
                                      style: TextStyle(fontSize: 13),
                                    ),
                                  ),
                                },
                                onValueChanged: (mode) {
                                  if (mode == null) return;
                                  HapticFeedback.selectionClick();
                                  ref
                                      .read(preferencesProvider.notifier)
                                      .setUiThemeMode(mode);
                                },
                              ),
                            ],
                          ),
                        ),
                        CupertinoListTile.notched(
                          leading: _LeadingBadge(
                            icon: CupertinoIcons.sidebar_left,
                            color: p.teal,
                          ),
                          title: const Text('折叠侧边栏'),
                          trailing: CupertinoSwitch(
                            value: prefs.sidebarCollapsed,
                            onChanged: (_) => ref
                                .read(preferencesProvider.notifier)
                                .toggleSidebarCollapsed(),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 22),

                    // 3. Practice & CBT Preferences
                    const CupertinoSectionHeader(title: '刷题与机考'),
                    CupertinoListSection.insetGrouped(
                      margin: EdgeInsets.zero,
                      backgroundColor: CupertinoColors.transparent,
                      children: [
                        CupertinoListTile.notched(
                          leading: _LeadingBadge(
                            icon: CupertinoIcons.book_fill,
                            color: p.accent,
                          ),
                          title: const Text('考试类型'),
                          trailing: CupertinoSlidingSegmentedControl<BusinessType>(
                            groupValue: prefs.defaultBusinessType,
                            children: const {
                              BusinessType.fakao: Padding(
                                padding: EdgeInsets.symmetric(horizontal: 10),
                                child: Text('法考', style: TextStyle(fontSize: 13)),
                              ),
                              BusinessType.fashuo: Padding(
                                padding: EdgeInsets.symmetric(horizontal: 10),
                                child: Text('法硕', style: TextStyle(fontSize: 13)),
                              ),
                            },
                            onValueChanged: (biz) {
                              if (biz == null) return;
                              ref
                                  .read(sessionProvider.notifier)
                                  .switchBusinessType(biz);
                            },
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '字体大小：${(prefs.fontScale * 100).round()}%',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                        color: p.label,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                  ),
                                  CupertinoButton(
                                    padding: EdgeInsets.zero,
                                    minimumSize: Size.zero,
                                    onPressed:
                                        (prefs.fontScale - 1.0).abs() < 0.01
                                            ? null
                                            : () => ref
                                                .read(
                                                  preferencesProvider.notifier,
                                                )
                                                .setFontScale(1.0),
                                    child: const Text(
                                      '重置',
                                      style: TextStyle(fontSize: 14),
                                    ),
                                  ),
                                ],
                              ),
                              CupertinoSlider(
                                value: prefs.fontScale.clamp(0.85, 1.45),
                                min: 0.85,
                                max: 1.45,
                                divisions: 12,
                                onChanged: (v) => ref
                                    .read(preferencesProvider.notifier)
                                    .setFontScale(
                                      double.parse(v.toStringAsFixed(2)),
                                    ),
                              ),
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: p.groupedBg,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '甲将自有房屋出租给乙，租赁期内甲欲出售该房屋，乙在同等条件下享有优先购买权。',
                                  style: TextStyle(
                                    fontSize: 14 * prefs.fontScale,
                                    height: 1.6,
                                    color: p.label,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        CupertinoListTile.notched(
                          leading: _LeadingBadge(
                            icon: CupertinoIcons.cloud_upload_fill,
                            color: p.success,
                          ),
                          title: const Text('自动同步答题记录'),
                          subtitle: const Text('联网后自动上传本地草稿'),
                          trailing: CupertinoSwitch(
                            value: prefs.autoSyncEnabled,
                            onChanged: (v) => ref
                                .read(preferencesProvider.notifier)
                                .setAutoSyncEnabled(v),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    '机考主题',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                      color: p.label,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '独立于全局明暗模式',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: p.secondaryLabel,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              LayoutBuilder(
                                builder: (context, constraints) {
                                  final cols = constraints.maxWidth >= 640
                                      ? 5
                                      : (constraints.maxWidth >= 420 ? 3 : 2);
                                  const spacing = 10.0;
                                  final tileWidth = (constraints.maxWidth -
                                          spacing * (cols - 1)) /
                                      cols;
                                  return Wrap(
                                    spacing: spacing,
                                    runSpacing: spacing,
                                    children: [
                                      for (final theme in CbtTheme.values)
                                        SizedBox(
                                          width: tileWidth,
                                          child: _CupertinoCbtThemeCard(
                                            palette: CbtThemePalette.of(theme),
                                            selected: prefs.cbtTheme == theme,
                                            onTap: () => ref
                                                .read(
                                                  preferencesProvider.notifier,
                                                )
                                                .setCbtTheme(theme),
                                          ),
                                        ),
                                    ],
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 22),

                    // 4. Sync Queue
                    const CupertinoSectionHeader(title: '同步队列'),
                    CupertinoListSection.insetGrouped(
                      margin: EdgeInsets.zero,
                      backgroundColor: CupertinoColors.transparent,
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      CupertinoPillBadge(
                                        icon: CupertinoIcons.hourglass,
                                        label: '待同步 ${syncSummary.pendingCount}',
                                        color: syncSummary.pendingCount > 0
                                            ? p.warning
                                            : p.success,
                                      ),
                                      CupertinoPillBadge(
                                        icon: CupertinoIcons
                                            .exclamationmark_circle,
                                        label: '失败 ${syncSummary.failedCount}',
                                        color: syncSummary.failedCount > 0
                                            ? p.destructive
                                            : p.secondaryLabel,
                                      ),
                                      if (syncSummary.lastSyncedAt != null)
                                        CupertinoPillBadge(
                                          icon: CupertinoIcons.clock,
                                          label:
                                              '上次同步 ${formatTimestamp(syncSummary.lastSyncedAt.toString())}',
                                          color: p.secondaryLabel,
                                        ),
                                    ],
                                  ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      CupertinoButton.tinted(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 6,
                                        ),
                                        minimumSize: Size.zero,
                                        onPressed: _loadingSync
                                            ? null
                                            : _loadPendingSync,
                                        child: const Icon(
                                          CupertinoIcons.refresh,
                                          size: 16,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      CupertinoButton.filled(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 7,
                                        ),
                                        minimumSize: Size.zero,
                                        onPressed: syncSummary.isSyncing
                                            ? null
                                            : _flushSyncNow,
                                        child: Text(
                                          syncSummary.isSyncing
                                              ? '同步中...'
                                              : '立即同步',
                                          style: const TextStyle(fontSize: 13.5),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              if (syncSummary.lastError != null &&
                                  syncSummary.lastError!.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Text(
                                  '同步失败：${syncSummary.lastError}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: p.destructive,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (_loadingSync)
                          const Padding(
                            padding: EdgeInsets.all(16),
                            child: Center(child: CupertinoActivityIndicator()),
                          )
                        else if (_pendingDrafts.isEmpty)
                          CupertinoListTile.notched(
                            leading: Icon(
                              CupertinoIcons.checkmark_circle_fill,
                              size: 18,
                              color: p.success,
                            ),
                            title: const Text(
                              '暂无待同步记录',
                              style: TextStyle(fontSize: 14),
                            ),
                          )
                        else
                          for (final draft in _pendingDrafts)
                            CupertinoListTile.notched(
                              leading: Icon(
                                draft.syncState == SyncState.failed
                                    ? CupertinoIcons.exclamationmark_triangle_fill
                                    : CupertinoIcons.doc_text_fill,
                                size: 18,
                                color: draft.syncState == SyncState.failed
                                    ? p.destructive
                                    : p.warning,
                              ),
                              title: Text(
                                '试卷 ${draft.paperId} · 题目 ${draft.questionId}',
                                style: const TextStyle(fontSize: 14),
                              ),
                              subtitle: Text(
                                '重试 ${draft.retryCount} 次 · ${formatTimestamp(draft.updatedAt.toString())}',
                              ),
                              trailing: CupertinoPillBadge(
                                label: draft.isFinalSubmit ? '交卷' : '暂存',
                                color: p.accent,
                              ),
                            ),
                      ],
                    ),

                    const SizedBox(height: 22),

                    // 5. Local Cache
                    const CupertinoSectionHeader(title: '本地缓存'),
                    CupertinoListSection.insetGrouped(
                      margin: EdgeInsets.zero,
                      backgroundColor: CupertinoColors.transparent,
                      children: [
                        if (_loadingCache)
                          const Padding(
                            padding: EdgeInsets.all(20),
                            child: Center(child: CupertinoActivityIndicator()),
                          )
                        else ...[
                          CupertinoListTile.notched(
                            leading: _LeadingBadge(
                              icon: CupertinoIcons.book_fill,
                              color: p.accent,
                            ),
                            title: const Text('离线法条'),
                            subtitle: Text(
                              (_cacheStats?.statuteVersion?.isNotEmpty == true)
                                  ? 'v${_cacheStats!.statuteVersion}'
                                  : '未同步',
                            ),
                            additionalInfo: Text(
                              '${_cacheStats?.statuteArticleCount ?? 0} 条',
                            ),
                          ),
                          CupertinoListTile.notched(
                            leading: _LeadingBadge(
                              icon: CupertinoIcons.doc_text_fill,
                              color: p.indigo,
                            ),
                            title: const Text('缓存题目'),
                            additionalInfo: Text(
                              '${_cacheStats?.cachedQuestionCount ?? 0} 道',
                            ),
                          ),
                          CupertinoListTile.notched(
                            leading: _LeadingBadge(
                              icon: CupertinoIcons.doc_richtext,
                              color: p.warning,
                            ),
                            title: const Text('讲义 PDF'),
                            additionalInfo: Text(
                              '${_cacheStats?.cachedWareCount ?? 0} 份',
                            ),
                          ),
                          CupertinoListTile.notched(
                            leading: _LeadingBadge(
                              icon: CupertinoIcons.tray_full_fill,
                              color: p.secondaryLabel,
                            ),
                            title: const Text('占用空间'),
                            additionalInfo: Text(
                              formatBytes(_cacheStats?.dbSizeBytes ?? 0),
                            ),
                          ),
                          CupertinoListTile.notched(
                            leading: _LeadingBadge(
                              icon: CupertinoIcons.trash_fill,
                              color: p.destructive,
                            ),
                            title: Text(
                              _clearingCache ? '清理中...' : '清理本地缓存',
                              style: TextStyle(
                                color: p.destructive,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            trailing: _clearingCache
                                ? const CupertinoActivityIndicator()
                                : const CupertinoListTileChevron(),
                            onTap:
                                _clearingCache ? null : _confirmAndClearCache,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAvatar(AuthSessionInfo session, QingMeiCupertinoPalette p) {
    if (session.avatarUrl != null && session.avatarUrl!.isNotEmpty) {
      return ClipOval(
        child: CachedNetworkImage(
          imageUrl: session.avatarUrl!,
          width: 52,
          height: 52,
          fit: BoxFit.cover,
          errorWidget: (_, _, _) => _defaultAvatar(p),
        ),
      );
    }
    return _defaultAvatar(p);
  }

  Widget _defaultAvatar(QingMeiCupertinoPalette p) {
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        color: p.accentTint,
        shape: BoxShape.circle,
      ),
      child: Icon(
        CupertinoIcons.person_fill,
        size: 26,
        color: p.accent,
      ),
    );
  }
}

class _LeadingBadge extends StatelessWidget {
  const _LeadingBadge({required this.icon, required this.color});
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Icon(icon, size: 16, color: CupertinoColors.white),
    );
  }
}

class _CupertinoCbtThemeCard extends StatelessWidget {
  const _CupertinoCbtThemeCard({
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final CbtThemePalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: palette.background,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected ? p.accent : palette.border,
            width: selected ? 2.0 : 0.8,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              height: 16,
              padding: const EdgeInsets.symmetric(horizontal: 5),
              decoration: BoxDecoration(
                color: palette.headerBg,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Row(
                children: [
                  Container(
                    width: 20,
                    height: 4,
                    decoration: BoxDecoration(
                      color: CupertinoColors.white.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const Spacer(),
                  if (selected)
                    const Icon(
                      CupertinoIcons.checkmark_circle_fill,
                      size: 11,
                      color: CupertinoColors.white,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 5),
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: palette.paper,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: palette.border, width: 0.5),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 4,
                    width: 56,
                    decoration: BoxDecoration(
                      color: palette.text.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Container(
                        height: 5,
                        width: 28,
                        decoration: BoxDecoration(
                          color: palette.highlightYellow,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Container(
                        height: 5,
                        width: 18,
                        decoration: BoxDecoration(
                          color: palette.accentContainer,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              palette.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: palette.text,
                decoration: TextDecoration.none,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
