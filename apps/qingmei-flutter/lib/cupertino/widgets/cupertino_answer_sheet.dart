import 'package:cupertino_ui/cupertino_ui.dart';

import '../../core/theme/cupertino_theme.dart';
import '../../widgets/answer_sheet.dart';

/// Pure Apple HIG answer sheet grid for CBT exercises.
class CupertinoAnswerSheetGrid extends StatelessWidget {
  const CupertinoAnswerSheetGrid({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onSelect,
    this.accentColor,
    this.textColor,
    this.borderColor,
    this.surfaceColor,
  });

  final List<AnswerSheetItemState> items;
  final int currentIndex;
  final ValueChanged<int> onSelect;
  final Color? accentColor;
  final Color? textColor;
  final Color? borderColor;
  final Color? surfaceColor;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final accent = accentColor ?? p.accent;
    final fg = textColor ?? p.label;
    final border = borderColor ?? p.separator;
    final surface = surfaceColor ?? p.cardBg;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final item in items)
          _CupertinoSheetCell(
            item: item,
            selected: item.index == currentIndex,
            accent: accent,
            fg: fg,
            border: border,
            surface: surface,
            isDark: p.isDark,
            success: p.success,
            warning: p.warning,
            destructive: p.destructive,
            onTap: () => onSelect(item.index),
          ),
      ],
    );
  }
}

class _CupertinoSheetCell extends StatelessWidget {
  const _CupertinoSheetCell({
    required this.item,
    required this.selected,
    required this.accent,
    required this.fg,
    required this.border,
    required this.surface,
    required this.isDark,
    required this.success,
    required this.warning,
    required this.destructive,
    required this.onTap,
  });

  final AnswerSheetItemState item;
  final bool selected;
  final Color accent;
  final Color fg;
  final Color border;
  final Color surface;
  final bool isDark;
  final Color success;
  final Color warning;
  final Color destructive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tintAlpha = isDark ? 0.24 : 0.14;
    Color bg = surface;
    Color textClr = fg;
    Color ring = border;

    if (item.isCorrect == true) {
      bg = success.withValues(alpha: tintAlpha);
      textClr = success;
      ring = success.withValues(alpha: 0.7);
    } else if (item.isCorrect == false) {
      bg = destructive.withValues(alpha: tintAlpha);
      textClr = destructive;
      ring = destructive.withValues(alpha: 0.7);
    } else if (item.answered) {
      bg = accent.withValues(alpha: tintAlpha);
      textClr = accent;
      ring = accent.withValues(alpha: 0.65);
    }

    if (selected) {
      bg = accent;
      textClr = accent.computeLuminance() > 0.55
          ? const Color(0xFF0E1A18)
          : CupertinoColors.white;
      ring = accent;
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 130),
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(
                QingMeiCupertinoMetrics.controlRadius,
              ),
              border: Border.all(
                color: ring,
                width: selected ? 1.5 : QingMeiCupertinoMetrics.hairline,
              ),
            ),
            child: Text(
              '${item.index + 1}',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: textClr,
                fontFeatures: const [FontFeature.tabularFigures()],
                decoration: TextDecoration.none,
              ),
            ),
          ),
          if (item.marked)
            Positioned(
              top: -3,
              right: -3,
              child: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: warning,
                  shape: BoxShape.circle,
                  border: Border.all(color: surface, width: 1.5),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
