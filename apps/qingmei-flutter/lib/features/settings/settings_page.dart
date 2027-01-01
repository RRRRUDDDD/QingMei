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
      showQingMeiSnackBar(context, '同步失败：${summary.lastError}', isError: true);
    } else {
      showQingMeiSnackBar(context, '同步完成');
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
      title: '清理缓存',
      builder: (ctx) => Text(
        '将清理本地题目缓存和已下载讲义，不影响云端记录和未同步草稿，需要时会重新下载。',
        style: Theme.of(ctx).textTheme.bodyMedium,
      ),
      actionsBuilder: (ctx) => [
        OutlinedButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(ctx).pop(true),
          icon: const Icon(Icons.cleaning_services_rounded, size: 18),
          label: const Text('清理'),
        ),
      ],
    );

    if (confirmed != true || !mounted) return;
    setState(() => _clearingCache = true);
    try {
      final updated = await ref.read(qingMeiApiProvider).cacheClear();
      if (!mounted) return;
      setState(() {
        _cacheStats = updated;
        _clearingCache = false;
      });
      showQingMeiSnackBar(context, '缓存已清理');
    } catch (e) {
      if (!mounted) return;
      setState(() => _clearingCache = false);
      showQingMeiSnackBar(context, '清理失败：$e', isError: true);
    }
  }

  Future<void> _confirmLogout() async {
    final confirmed = await showAdaptiveDialogOrSheet<bool>(
      context: context,
      title: '退出登录',
      builder: (ctx) => Text(
        '确定退出当前账号？未同步的本地草稿会保留。',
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
    if (confirmed != true || !mounted) return;
    setState(() => _loggingOut = true);
    await ref.read(sessionProvider.notifier).logout();
    if (!mounted) return;
    setState(() => _loggingOut = false);
    showQingMeiSnackBar(context, '已退出登录');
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
                  const QingMeiPageHeader(
                    title: '设置',
                    icon: Icons.tune_rounded,
                  ),
                  const SizedBox(height: 20),

                  // 1. Account & Session
                  const _SectionLabel(
                    icon: Icons.account_circle_outlined,
                    title: '账号',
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
                                                : '已登录用户')
                                            : '未登录',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(fontWeight: FontWeight.w700),
                                      ),
                                      if (session.isAuthenticated)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: ext.successContainer,
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            '已登录',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: ext.success,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    session.maskedPhone?.isNotEmpty == true
                                        ? session.maskedPhone!
                                        : '登录后同步学习记录',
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
                                      '设备 ID：${session.deviceId?.isNotEmpty == true ? session.deviceId : '--'}',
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
                                        showQingMeiSnackBar(context, '已复制');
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
                                  label: const Text('登录'),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 22),

                  // 2. Appearance & Light/Dark mode
                  const _SectionLabel(
                    icon: Icons.palette_outlined,
                    title: '外观',
                  ),
                  const SizedBox(height: 10),
                  QingMeiSectionCard(
                    padding: EdgeInsets.all(isPhone ? 16 : 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '界面风格',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 10),
                        SegmentedButton<UiDesignStyle>(
                          selected: {prefs.uiDesignStyle},
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment<UiDesignStyle>(
                              value: UiDesignStyle.material,
                              icon: Icon(Icons.layers_outlined, size: 18),
                              label: Text('Material 3'),
                            ),
                            ButtonSegment<UiDesignStyle>(
                              value: UiDesignStyle.cupertino,
                              icon: Icon(Icons.phone_iphone_rounded, size: 18),
                              label: Text('Cupertino'),
                            ),
                          ],
                          onSelectionChanged: (set) {
                            ref
                                .read(preferencesProvider.notifier)
                                .setUiDesignStyle(set.first);
                          },
                        ),
                        const SizedBox(height: 16),
                        Divider(color: ext.borderSubtle),
                        const SizedBox(height: 14),
                        Text(
                          '主题模式',
                          style: Theme.of(context)
                              .textTheme
                              .titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 12),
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
                              label: Text('浅色'),
                            ),
                            ButtonSegment<UiThemeMode>(
                              value: UiThemeMode.dark,
                              icon: Icon(Icons.dark_mode_rounded, size: 18),
                              label: Text('深色'),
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
                          title: const Text('折叠侧边栏'),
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
                  const _SectionLabel(
                    icon: Icons.school_outlined,
                    title: '刷题与机考',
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
                            Text(
                              '考试类型',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            SegmentedButton<BusinessType>(
                              selected: {session.businessType},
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
                                '字体大小：${(prefs.fontScale * 100).round()}%',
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
                              child: const Text('重置'),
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
                            '甲将自有房屋出租给乙，租赁期内甲欲出售该房屋，乙在同等条件下享有优先购买权。',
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
                          title: const Text('自动同步答题记录'),
                          subtitle: const Text('联网后自动上传本地草稿'),
                          value: prefs.autoSyncEnabled,
                          onChanged: (v) => ref
                              .read(preferencesProvider.notifier)
                              .setAutoSyncEnabled(v),
                        ),
                        const SizedBox(height: 12),
                        Divider(color: ext.borderSubtle),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '机考主题',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            Text(
                              '独立于全局明暗模式',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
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
                  const _SectionLabel(
                    icon: Icons.sync_rounded,
                    title: '同步队列',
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
                                  label: Text(syncSummary.isSyncing ? '同步中...' : '立即同步'),
                                ),
                              ],
                            ),
                          ],
                        ),
                        if (syncSummary.lastError != null &&
                            syncSummary.lastError!.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            '同步失败：${syncSummary.lastError}',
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
                                    '暂无待同步记录',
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
                                            draft.isFinalSubmit ? '交卷' : '暂存',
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

                  // 5. Local Cache
                  const _SectionLabel(
                    icon: Icons.storage_rounded,
                    title: '本地缓存',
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
                                          label: '法条',
                                          value: '${stats.statuteArticleCount} 条',
                                          sub: stats.statuteVersion?.isNotEmpty == true
                                              ? 'v${stats.statuteVersion}'
                                              : '未同步',
                                        ),
                                      ),
                                      SizedBox(
                                        width: w,
                                        child: _CacheMetricTile(
                                          icon: Icons.quiz_outlined,
                                          label: '缓存题目',
                                          value: '${stats.cachedQuestionCount} 道',
                                        ),
                                      ),
                                      SizedBox(
                                        width: w,
                                        child: _CacheMetricTile(
                                          icon: Icons.picture_as_pdf_outlined,
                                          label: '讲义 PDF',
                                          value: '${stats.cachedWareCount} 份',
                                        ),
                                      ),
                                      SizedBox(
                                        width: w,
                                        child: _CacheMetricTile(
                                          icon: Icons.sd_storage_outlined,
                                          label: '占用空间',
                                          value: formatBytes(stats.dbSizeBytes),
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
                                    label: const Text('刷新'),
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
                                    label: Text(_clearingCache ? '清理中...' : '清理缓存'),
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
    this.sub,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? sub;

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
          if (sub != null && sub!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              sub!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}
