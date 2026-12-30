import 'package:material_ui/material_ui.dart';

import '../core/theme/qingmei_theme.dart';

/// Displays the QingMei (青梅) brand emblem asset with a graceful fallback.
class QingMeiBrandIcon extends StatelessWidget {
  const QingMeiBrandIcon({
    super.key,
    this.size = 28,
    this.framed = true,
    this.borderRadius,
  });

  final double size;

  /// When true, renders the crisp white-tile app icon with a subtle border.
  /// When false, renders the transparent mark tinted to the active primary color.
  final bool framed;

  final double? borderRadius;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ext = context.qmColors;

    if (!framed) {
      return Image.asset(
        'assets/icons/qingmei_mark.png',
        width: size,
        height: size,
        color: cs.primary,
        colorBlendMode: BlendMode.srcIn,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => Icon(
          Icons.eco_rounded,
          size: size,
          color: cs.primary,
        ),
      );
    }

    final radius = borderRadius ?? (size * 0.28);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: ext.borderSubtle, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        'assets/icons/qingmei_icon.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => ColoredBox(
          color: cs.primary,
          child: Icon(
            Icons.eco_rounded,
            size: size * 0.58,
            color: cs.onPrimary,
          ),
        ),
      ),
    );
  }
}
