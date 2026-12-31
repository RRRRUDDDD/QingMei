import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/state/app_providers.dart';
import '../../core/theme/cupertino_theme.dart';

/// Compact Apple-style iCloud sync status capsule.
class CupertinoSyncBadge extends ConsumerWidget {
  const CupertinoSyncBadge({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(syncSummaryProvider);
    final p = context.qmCupertino;

    late final IconData icon;
    late final Color fg;
    late final Color bg;
    late final String label;

    if (summary.isSyncing) {
      icon = CupertinoIcons.arrow_2_circlepath;
      fg = p.accent;
      bg = p.accentTint;
      label = '同步中';
    } else if (summary.failedCount > 0) {
      icon = CupertinoIcons.exclamationmark_triangle_fill;
      fg = p.destructive;
      bg = p.destructiveTint;
      label = '${summary.failedCount} 失败';
    } else if (summary.pendingCount > 0) {
      icon = CupertinoIcons.cloud_upload_fill;
      fg = p.warning;
      bg = p.warningTint;
      label = '${summary.pendingCount} 待同步';
    } else {
      icon = CupertinoIcons.checkmark_alt_circle_fill;
      fg = p.success;
      bg = p.successTint;
      label = '已同步';
    }

    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: Size.zero,
      onPressed: () => ref.read(syncSummaryProvider.notifier).flushNow(),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : 10,
          vertical: 5,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (summary.isSyncing)
              const CupertinoActivityIndicator(radius: 6.5)
            else
              Icon(icon, size: 14, color: fg),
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
    );
  }
}
