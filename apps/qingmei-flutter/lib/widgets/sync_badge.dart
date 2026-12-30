import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/state/app_providers.dart';
import '../core/theme/qingmei_theme.dart';

/// Compact live sync queue status badge (synced / pending / syncing / failed).
class SyncBadge extends ConsumerWidget {
  const SyncBadge({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(syncSummaryProvider);
    final ext = context.qmColors;
    final cs = Theme.of(context).colorScheme;

    late final IconData icon;
    late final Color fg;
    late final Color bg;
    late final String label;

    if (summary.isSyncing) {
      icon = Icons.sync_rounded;
      fg = cs.primary;
      bg = cs.primaryContainer;
      label = '同步中';
    } else if (summary.failedCount > 0) {
      icon = Icons.cloud_off_rounded;
      fg = cs.error;
      bg = cs.errorContainer;
      label = '${summary.failedCount} 项失败';
    } else if (summary.pendingCount > 0) {
      icon = Icons.cloud_upload_rounded;
      fg = ext.warning;
      bg = ext.warningContainer;
      label = '${summary.pendingCount} 待同步';
    } else {
      icon = Icons.cloud_done_rounded;
      fg = ext.success;
      bg = ext.successContainer;
      label = '已同步';
    }

    return Tooltip(
      message: summary.lastError ?? '离线答题草稿队列：$label（点击立即同步）',
      child: InkWell(
        onTap: () => ref.read(syncSummaryProvider.notifier).flushNow(),
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 10,
            vertical: 5,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: fg),
              if (!compact) ...[
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
