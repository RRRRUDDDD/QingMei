import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/models/models.dart';
import '../../core/state/app_providers.dart';
import '../../core/theme/qingmei_theme.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/state_views.dart';

/// NotebookLM-style client settings page covering account, theme mode, CBT palettes,
/// offline sync queue, and local SQLite & ware PDF cache management.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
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
      showQingMeiSnackBar(context, '同步遇到异常：${summary.lastError}', isError: true);
    } else {
      showQingMeiSnackBar(context, '离线草稿同步队列已刷新');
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
    final confirmed = await showAdaptiveDialogOrSheet<bool>(
      context: context,
      title: '确认清理本地缓存',
      builder: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '此操作将清理本地缓存的题目快照与已下载讲义 PDF 临时文件，不会影响云端学习记录或未提交的离线答题草稿。',
            style: Theme.of(ctx).textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ctx.qmColors.warningContainer.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline_rounded, size: 18, color: ctx.qmColors.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '清理后再次离线查法条或打开讲义时会自动重新同步下载。',
                    style: TextStyle(fontSize: 12.5, color: ctx.qmColors.warning),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actionsBuilder: (ctx) => [
        OutlinedButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(ctx).pop(true),
          icon: const Icon(Icons.cleaning_services_rounded, size: 18),
          label: const Text('确认清理'),
        ),
      ],
    );

    if (confirmed != true) return;
    setState(() => _clearingCache = true);
    try {
      final updated = await ref.read(qingMeiApiProvider).cacheClear();
      if (!mounted) return;
      setState(() {
        _cacheStats = updated;
        _clearingCache = false;
      });
      showQingMeiSnackBar(context, '本地缓存已安全清理');
    } catch (e) {
      if (!mounted) return;
      setState(() => _clearingCache = false);
      showQingMeiSnackBar(context, '清理缓存失败：$e', isError: true);
    }
  }

  Future<void> _confirmLogout() async {
    final confirmed = await showAdaptiveDialogOrSheet<bool>(
      context: context,
      title: '退出当前账号',
      builder: (ctx) => Text(
        '退出后将清除本机登录令牌，未同步的离线草稿会保留在本地待重新登录后继续同步。确定要退出吗？',
        style: Theme.of(ctx).textTheme.bodyMedium,
      ),
      actionsBuilder: (ctx) => [
        OutlinedButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
            foregroundColor: Theme.of(ctx).colorScheme.onError,
          ),
          child: const Text('退出登录'),
        ),
      ],
    );
    if (confirmed != true) return;
    setState(() => _loggingOut = true);
    await ref.read(sessionProvider.notifier).logout();
    if (!mounted) return;
    setState(() => _loggingOut = false);
    showQingMeiSnackBar(context, '已退出当前账号');
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final prefs = ref.watch(preferencesProvider);
    final syncSummary = ref.watch(syncSummaryProvider);
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final width = MediaQuery.sizeOf(context).width;
    final isPhone = QingMeiBreakpoints.isPhone(width);
    final padH = isPhone ? 14.0 : 24.0;

    return RefreshIndicator(
      onRefresh: () async {
        await ref.read(sessionProvider.notifier).refresh();
        await _loadAuxData();
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(padH, 20, padH, 32),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  QingMeiPageHeader(
                    title: '客户端设置',
                    subtitle: '管理账号会话、明暗外观、5 套独立机考主题与本地离线缓存',
                    icon: Icons.tune_rounded,
                  ),
                  const SizedBox(height: 20),

                  // 1. Account & Session
                  _SectionLabel(
                    icon: Icons.account_circle_outlined,
                    title: '账号与会话',
                  ),
                  const SizedBox(height: 10),
                  QingMeiSectionCard(
                    padding: EdgeInsets.all(isPhone ? 16 : 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            _buildAvatar(session, cs),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        session.isAuthenticated
                                            ? (session.nickname?.isNotEmpty == true
                                                ? session.nickname!
                                                : '青梅学员')
                                            : '未登录状态',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(fontWeight: FontWeight.w700),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: session.isAuthenticated
                                              ? ext.successContainer
                                              : ext.surfaceContainerHigh,
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          session.isAuthenticated ? '会话有效' : '游客模式',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: session.isAuthenticated
                                                ? ext.success
                                                : cs.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    session.maskedPhone?.isNotEmpty == true
                                        ? '绑定手机：${session.maskedPhone}'
                                        : '登录后可同步课程、题库记录与离线草稿',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: cs.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: ext.surfacePaper,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: ext.borderSubtle),
                          ),
                          child: Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.devices_rounded,
                                    size: 16,
                                    color: cs.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 8),
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: isPhone ? 200 : 380,
                                    ),
                                    child: Text(
                                      '设备标识：${session.deviceId?.isNotEmpty == true ? session.deviceId : '本机自动生成'}',
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(color: cs.onSurfaceVariant),
                                    ),
                                  ),
                                  if (session.deviceId?.isNotEmpty == true)
                                    IconButton(
                                      tooltip: '复制设备 ID',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () {
                                        Clipboard.setData(
                                          ClipboardData(text: session.deviceId!),
                                        );
                                        showQingMeiSnackBar(context, '已复制设备标识');
                                      },
                                      icon: const Icon(Icons.copy_rounded, size: 15),
                                    ),
                                ],
                              ),
                              if (session.isAuthenticated)
                                OutlinedButton.icon(
                                  onPressed: _loggingOut ? null : _confirmLogout,
                                  icon: _loggingOut
                                      ? const SizedBox(
                                          width: 15,
                                          height: 15,
                                          child: CircularProgressIndicator(strokeWidth: 2),
                                        )
                                      : Icon(Icons.logout_rounded, size: 17, color: cs.error),
                                  label: Text(
                                    '退出登录',
                                    style: TextStyle(color: cs.error),
                                  ),
                                )
                              else
                                FilledButton.icon(
                                  onPressed: () => context.go('/login'),
                                  icon: const Icon(Icons.login_rounded, size: 18),
                                  label: const Text('立即登录'),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 22),

                  // 2. Appearance & Light/Dark mode
                  _SectionLabel(
                    icon: Icons.palette_outlined,
                    title: '外观与明暗模式',
                  ),
                  const SizedBox(height: 10),
                  QingMeiSectionCard(
                    padding: EdgeInsets.all(isPhone ? 16 : 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '全局明暗主题',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '适配 NotebookLM 纸质明暗观感，并自动同步 Android 与桌面端系统栏图标对比度',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: 14),
                        SegmentedButton<UiThemeMode>(
                          selected: {prefs.uiThemeMode},
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment<UiThemeMode>(
                              value: UiThemeMode.system,
                              icon: Icon(Icons.brightness_auto_rounded, size: 18),
                              label: Text('跟随系统'),
                            ),
                            ButtonSegment<UiThemeMode>(
                              value: UiThemeMode.light,
                              icon: Icon(Icons.light_mode_rounded, size: 18),
                              label: Text('浅色模式'),
                            ),
                            ButtonSegment<UiThemeMode>(
                              value: UiThemeMode.dark,
                              icon: Icon(Icons.dark_mode_rounded, size: 18),
                              label: Text('深色模式'),
                            ),
                          ],
                          onSelectionChanged: (set) {
                            ref
                                .read(preferencesProvider.notifier)
                                .setUiThemeMode(set.first);
                          },
                        ),
                        const SizedBox(height: 14),
                        Divider(color: ext.borderSubtle),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          secondary: const Icon(Icons.view_sidebar_outlined),
                          title: const Text('桌面端默认折叠左侧导航栏'),
                          subtitle: const Text('折叠后保留紧凑图标轨道，释放更多阅读与刷题宽度'),
                          value: prefs.sidebarCollapsed,
                          onChanged: (_) => ref
                              .read(preferencesProvider.notifier)
                              .toggleSidebarCollapsed(),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 22),

                  // 3. Practice & CBT Preferences
                  _SectionLabel(
                    icon: Icons.school_outlined,
                    title: '刷题与机考偏好',
                  ),
                  const SizedBox(height: 10),
                  QingMeiSectionCard(
                    padding: EdgeInsets.all(isPhone ? 16 : 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '默认考试方向',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                Text(
                                  '切换后立即同步题库、课程与资讯视图',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(color: cs.onSurfaceVariant),
                                ),
                              ],
                            ),
                            SegmentedButton<BusinessType>(
                              selected: {prefs.defaultBusinessType},
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(
                                  value: BusinessType.fakao,
                                  label: Text('法考'),
                                ),
                                ButtonSegment(
                                  value: BusinessType.fashuo,
                                  label: Text('法硕'),
                                ),
                              ],
                              onSelectionChanged: (set) {
                                ref
                                    .read(sessionProvider.notifier)
                                    .switchBusinessType(set.first);
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Divider(color: ext.borderSubtle),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '题目与法条正文缩放：${(prefs.fontScale * 100).round()}%',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                            TextButton(
                              onPressed: (prefs.fontScale - 1.0).abs() < 0.01
                                  ? null
                                  : () => ref
                                      .read(preferencesProvider.notifier)
                                      .setFontScale(1.0),
                              child: const Text('恢复 100%'),
                            ),
                          ],
                        ),
                        Slider(
                          value: prefs.fontScale.clamp(0.85, 1.45),
                          min: 0.85,
                          max: 1.45,
                          divisions: 12,
                          label: '${(prefs.fontScale * 100).round()}%',
                          onChanged: (v) => ref
                              .read(preferencesProvider.notifier)
                              .setFontScale(double.parse(v.toStringAsFixed(2))),
                        ),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: ext.surfacePaper,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: ext.borderSubtle),
                          ),
                          child: Text(
                            '预览示例：甲将自有房屋出租给乙，租赁期内甲欲出售该房屋，乙在同等条件下享有优先购买权。',
                            style: TextStyle(
                              fontSize: 14 * prefs.fontScale,
                              height: 1.6,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          secondary: const Icon(Icons.cloud_sync_outlined),
                          title: const Text('作答自动离线同步'),
                          subtitle: const Text('做题时自动写入本地 SQLite 并在网络恢复后后台同步'),
                          value: prefs.autoSyncEnabled,
                          onChanged: (v) => ref
                              .read(preferencesProvider.notifier)
                              .setAutoSyncEnabled(v),
                        ),
                        const SizedBox(height: 12),
                        Divider(color: ext.borderSubtle),
                        const SizedBox(height: 14),
                        Text(
                          '官方 5 套机考配色主题',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer.withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                size: 18,
                                color: cs.onPrimaryContainer,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '机考配色完全独立于上方全局明暗模式：即使全局处于深色或浅色模式，进入机考答题页仍会精准呈现您所选的考场配色方案。',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: cs.onPrimaryContainer,
                                    height: 1.45,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final cols = constraints.maxWidth >= 700
                                ? 5
                                : (constraints.maxWidth >= 460 ? 3 : 2);
                            const spacing = 10.0;
                            final tileWidth =
                                (constraints.maxWidth - spacing * (cols - 1)) / cols;
                            return Wrap(
                              spacing: spacing,
                              runSpacing: spacing,
                              children: [
                                for (final theme in CbtTheme.values)
                                  SizedBox(
                                    width: tileWidth,
                                    child: _CbtThemePreviewTile(
                                      palette: CbtThemePalette.of(theme),
                                      selected: prefs.cbtTheme == theme,
                                      onTap: () => ref
                                          .read(preferencesProvider.notifier)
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

                  const SizedBox(height: 22),

                  // 4. Offline Sync Queue
                  _SectionLabel(
                    icon: Icons.sync_rounded,
                    title: '离线同步队列',
                  ),
                  const SizedBox(height: 10),
                  QingMeiSectionCard(
                    padding: EdgeInsets.all(isPhone ? 16 : 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _StatPill(
                                  icon: Icons.hourglass_bottom_rounded,
                                  label: '待同步 ${syncSummary.pendingCount}',
                                  color: syncSummary.pendingCount > 0
                                      ? ext.warning
                                      : ext.success,
                                  bg: syncSummary.pendingCount > 0
                                      ? ext.warningContainer
                                      : ext.successContainer,
                                ),
                                _StatPill(
                                  icon: Icons.error_outline_rounded,
                                  label: '失败 ${syncSummary.failedCount}',
                                  color: syncSummary.failedCount > 0
                                      ? cs.error
                                      : cs.onSurfaceVariant,
                                  bg: syncSummary.failedCount > 0
                                      ? cs.errorContainer
                                      : ext.surfaceContainer,
                                ),
                                if (syncSummary.lastSyncedAt != null)
                                  _StatPill(
                                    icon: Icons.schedule_rounded,
                                    label:
                                        '上次同步 ${formatTimestamp(syncSummary.lastSyncedAt.toString())}',
                                    color: cs.onSurfaceVariant,
                                    bg: ext.surfaceContainer,
                                  ),
                              ],
                            ),
                            Wrap(
                              spacing: 8,
                              children: [
                                IconButton.outlined(
                                  tooltip: '刷新队列',
                                  onPressed: _loadingSync ? null : _loadPendingSync,
                                  icon: const Icon(Icons.refresh_rounded, size: 18),
                                ),
                                FilledButton.icon(
                                  onPressed: syncSummary.isSyncing ? null : _flushSyncNow,
                                  icon: syncSummary.isSyncing
                                      ? const SizedBox(
                                          width: 15,
                                          height: 15,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : const Icon(Icons.cloud_upload_outlined, size: 18),
                                  label: Text(syncSummary.isSyncing ? '正在同步...' : '立即同步'),
                                ),
                              ],
                            ),
                          ],
                        ),
                        if (syncSummary.lastError != null &&
                            syncSummary.lastError!.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            '最近同步异常：${syncSummary.lastError}',
                            style: TextStyle(fontSize: 12.5, color: cs.error),
                          ),
                        ],
                        const SizedBox(height: 14),
                        if (_loadingSync)
                          const LinearProgressIndicator(minHeight: 3)
                        else if (_pendingDrafts.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: ext.surfacePaper,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: ext.borderSubtle),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.check_circle_outline_rounded,
                                  size: 18,
                                  color: ext.success,
                                ),
                                const SizedBox(width: 10),
                                const Expanded(
                                  child: Text(
                                    '所有答题记录与离线草稿均已与云端保持一致',
                                    style: TextStyle(fontSize: 13),
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          Column(
                            children: [
                              for (final draft in _pendingDrafts)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: ext.surfacePaper,
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: ext.borderSubtle),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          draft.syncState == SyncState.failed
                                              ? Icons.sync_problem_rounded
                                              : Icons.pending_actions_rounded,
                                          size: 18,
                                          color: draft.syncState == SyncState.failed
                                              ? cs.error
                                              : ext.warning,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                '试卷 ${draft.paperId} · 题目 ${draft.questionId}',
                                                style: const TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                '重试 ${draft.retryCount} 次 · 更新于 ${formatTimestamp(draft.updatedAt.toString())}'
                                                '${draft.lastError != null ? ' · ${draft.lastError}' : ''}',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: cs.onSurfaceVariant,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Chip(
                                          label: Text(
                                            draft.isFinalSubmit ? '整卷交卷' : '单题暂存',
                                            style: const TextStyle(fontSize: 11),
                                          ),
                                          visualDensity: VisualDensity.compact,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 22),

                  // 5. Local SQLite & Ware Cache
                  _SectionLabel(
                    icon: Icons.storage_rounded,
                    title: '本地 SQLite 与讲义缓存',
                  ),
                  const SizedBox(height: 10),
                  QingMeiSectionCard(
                    padding: EdgeInsets.all(isPhone ? 16 : 20),
                    child: _loadingCache
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 16),
                            child: Center(
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              LayoutBuilder(
                                builder: (context, constraints) {
                                  final cols = constraints.maxWidth >= 640 ? 4 : 2;
                                  const spacing = 10.0;
                                  final w =
                                      (constraints.maxWidth - spacing * (cols - 1)) / cols;
                                  final stats = _cacheStats ?? const CacheStats();
                                  return Wrap(
                                    spacing: spacing,
                                    runSpacing: spacing,
                                    children: [
                                      SizedBox(
                                        width: w,
                                        child: _CacheMetricTile(
                                          icon: Icons.gavel_rounded,
                                          label: '电子法条库',
                                          value: '${stats.statuteArticleCount} 条',
                                          sub: stats.statuteVersion?.isNotEmpty == true
                                              ? '版本 ${stats.statuteVersion}'
                                              : '尚未同步',
                                        ),
                                      ),
                                      SizedBox(
                                        width: w,
                                        child: _CacheMetricTile(
                                          icon: Icons.quiz_outlined,
                                          label: '缓存题目',
                                          value: '${stats.cachedQuestionCount} 道',
                                          sub: '离线快速回看',
                                        ),
                                      ),
                                      SizedBox(
                                        width: w,
                                        child: _CacheMetricTile(
                                          icon: Icons.picture_as_pdf_outlined,
                                          label: '讲义 PDF',
                                          value: '${stats.cachedWareCount} 份',
                                          sub: '已缓存到本地',
                                        ),
                                      ),
                                      SizedBox(
                                        width: w,
                                        child: _CacheMetricTile(
                                          icon: Icons.sd_storage_outlined,
                                          label: '占用空间',
                                          value: formatBytes(stats.dbSizeBytes),
                                          sub: 'SQLite 与文件',
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                              const SizedBox(height: 16),
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                alignment: WrapAlignment.end,
                                children: [
                                  OutlinedButton.icon(
                                    onPressed: _loadCacheStats,
                                    icon: const Icon(Icons.refresh_rounded, size: 18),
                                    label: const Text('刷新统计'),
                                  ),
                                  FilledButton.tonalIcon(
                                    onPressed: _clearingCache ? null : _confirmAndClearCache,
                                    icon: _clearingCache
                                        ? const SizedBox(
                                            width: 15,
                                            height: 15,
                                            child: CircularProgressIndicator(strokeWidth: 2),
                                          )
                                        : const Icon(Icons.cleaning_services_rounded, size: 18),
                                    label: Text(_clearingCache ? '正在清理...' : '清理缓存'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAvatar(AuthSessionInfo session, ColorScheme cs) {
    if (session.avatarUrl != null && session.avatarUrl!.isNotEmpty) {
      return ClipOval(
        child: CachedNetworkImage(
          imageUrl: session.avatarUrl!,
          width: 52,
          height: 52,
          fit: BoxFit.cover,
          errorWidget: (_, _, _) => CircleAvatar(
            radius: 26,
            backgroundColor: cs.primaryContainer,
            child: Icon(Icons.person_rounded, color: cs.onPrimaryContainer),
          ),
        ),
      );
    }
    return CircleAvatar(
      radius: 26,
      backgroundColor: cs.primaryContainer,
      child: Icon(Icons.person_rounded, size: 28, color: cs.onPrimaryContainer),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.icon, required this.title});
  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 18, color: cs.primary),
        const SizedBox(width: 8),
        Text(
          title,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
      ],
    );
  }
}

class _CbtThemePreviewTile extends StatelessWidget {
  const _CbtThemePreviewTile({
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final CbtThemePalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: palette.background,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? cs.primary : palette.border,
              width: selected ? 2.2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Mini CBT top bar mockup
              Container(
                height: 18,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: palette.headerBg,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 24,
                      height: 5,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const Spacer(),
                    if (selected)
                      const Icon(Icons.check_circle_rounded, size: 12, color: Colors.white),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              // Mini paper preview
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: palette.paper,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: palette.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      height: 5,
                      width: 68,
                      decoration: BoxDecoration(
                        color: palette.text.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Container(
                          height: 6,
                          width: 34,
                          decoration: BoxDecoration(
                            color: palette.highlightYellow,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Container(
                          height: 6,
                          width: 22,
                          decoration: BoxDecoration(
                            color: palette.accentContainer,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                palette.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: palette.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatPill extends StatelessWidget {
  const _StatPill({
    required this.icon,
    required this.label,
    required this.color,
    required this.bg,
  });

  final IconData icon;
  final String label;
  final Color color;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _CacheMetricTile extends StatelessWidget {
  const _CacheMetricTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.sub,
  });

  final IconData icon;
  final String label;
  final String value;
  final String sub;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ext.surfacePaper,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ext.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: cs.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
