import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/common_models.dart';
import '../core/state/app_providers.dart';
import '../core/theme/qingmei_theme.dart';

/// Compact pill switcher between Fakao (104) and Fashuo (90).
class ExamSwitcher extends ConsumerWidget {
  const ExamSwitcher({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(activeBusinessTypeProvider);
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: ext.surfaceContainer,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ext.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _BizPill(
            label: '法考',
            selected: active == BusinessType.fakao,
            activeBg: cs.primaryContainer,
            activeFg: cs.onPrimaryContainer,
            compact: compact,
            onTap: () {
              if (active != BusinessType.fakao) {
                HapticFeedback.selectionClick();
                ref.read(sessionProvider.notifier).switchBusinessType(BusinessType.fakao);
              }
            },
          ),
          _BizPill(
            label: '法硕',
            selected: active == BusinessType.fashuo,
            activeBg: cs.tertiaryContainer,
            activeFg: cs.onTertiaryContainer,
            compact: compact,
            onTap: () {
              if (active != BusinessType.fashuo) {
                HapticFeedback.selectionClick();
                ref.read(sessionProvider.notifier).switchBusinessType(BusinessType.fashuo);
              }
            },
          ),
        ],
      ),
    );
  }
}

class _BizPill extends StatelessWidget {
  const _BizPill({
    required this.label,
    required this.selected,
    required this.activeBg,
    required this.activeFg,
    required this.compact,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color activeBg;
  final Color activeFg;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 10 : 12,
          vertical: compact ? 4 : 5,
        ),
        decoration: BoxDecoration(
          color: selected ? activeBg : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: compact ? 12 : 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected
                ? activeFg
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
