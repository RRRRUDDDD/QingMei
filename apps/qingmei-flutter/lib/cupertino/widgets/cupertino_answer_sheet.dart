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
  });

  final List<AnswerSheetItemState> items;
  final int currentIndex;
  final ValueChanged<int> onSelect;
  final Color? accentColor;
  final Color? textColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final p = context.qmCupertino;
    final accent = accentColor ?? p.accent;
    final fg = textColor ?? p.label;
    final border = borderColor ?? p.separator;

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
  final Color success;
  final Color warning;
  final Color destructive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Color bg = CupertinoColors.transparent;
    Color textClr = fg;
    Color ring = border;

    if (item.isCorrect == true) {
      bg = success.withValues(alpha: 0.16);
      textClr = success;
      ring = success;
    } else if (item.isCorrect == false) {
      bg = destructive.withValues(alpha: 0.16);
      textClr = destructive;
      ring = destructive;
    } else if (item.answered) {
      bg = accent.withValues(alpha: 0.16);
      textClr = accent;
      ring = accent;
    }

    if (selected) {
      bg = accent;
      textClr = CupertinoColors.white;
      ring = accent;
    }

    return GestureDetector(
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: ring, width: selected ? 1.6 : 0.8),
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
                  border: Border.all(color: CupertinoColors.white, width: 1.5),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
