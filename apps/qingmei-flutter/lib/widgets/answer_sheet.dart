import 'package:material_ui/material_ui.dart';
import '../core/theme/qingmei_theme.dart';

class AnswerSheetItemState {
  const AnswerSheetItemState({
    required this.index,
    required this.answered,
    this.marked = false,
    this.isCorrect,
  });

  final int index;
  final bool answered;
  final bool marked;
  final bool? isCorrect;
}

/// Native MD3 answer sheet grid for jumping between questions in CBT exercises.
class AnswerSheetGrid extends StatelessWidget {
  const AnswerSheetGrid({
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
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;
    final accent = accentColor ?? cs.primary;
    final fg = textColor ?? cs.onSurface;
    final border = borderColor ?? ext.borderSubtle;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final item in items)
          _SheetCell(
            item: item,
            selected: item.index == currentIndex,
            accent: accent,
            fg: fg,
            border: border,
            success: ext.success,
            warning: ext.warning,
            error: cs.error,
            onTap: () => onSelect(item.index),
          ),
      ],
    );
  }
}

class _SheetCell extends StatelessWidget {
  const _SheetCell({
    required this.item,
    required this.selected,
    required this.accent,
    required this.fg,
    required this.border,
    required this.success,
    required this.warning,
    required this.error,
    required this.onTap,
  });

  final AnswerSheetItemState item;
  final bool selected;
  final Color accent;
  final Color fg;
  final Color border;
  final Color success;
  final Color warning;
  final Color error;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Color bg = Colors.transparent;
    Color textClr = fg;
    Color ring = border;

    if (item.isCorrect == true) {
      bg = success.withValues(alpha: 0.16);
      textClr = success;
      ring = success;
    } else if (item.isCorrect == false) {
      bg = error.withValues(alpha: 0.16);
      textClr = error;
      ring = error;
    } else if (item.answered) {
      bg = accent.withValues(alpha: 0.18);
      textClr = accent;
      ring = accent;
    }

    if (selected) {
      bg = accent;
      textClr = Colors.white;
      ring = accent;
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: ring, width: selected ? 1.8 : 1),
            ),
            child: Text(
              '${item.index + 1}',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: textClr,
              ),
            ),
          ),
          if (item.marked)
            Positioned(
              top: -3,
              right: -3,
              child: Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: warning,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 1.5),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
