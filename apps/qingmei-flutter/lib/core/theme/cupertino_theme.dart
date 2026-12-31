import 'package:cupertino_ui/cupertino_ui.dart';

import '../models/common_models.dart';

/// Shared Apple HIG layout constants for the QingMei Cupertino UI.
abstract final class QingMeiCupertinoMetrics {
  static const double cardRadius = 12.0;
  static const double controlRadius = 10.0;
  static const double pillRadius = 999.0;
  static const double sheetRadius = 16.0;
  static const double hairline = 0.5;
  static const double sidebarExpandedWidth = 252.0;
  static const double sidebarCollapsedWidth = 72.0;
  static const double desktopTitleBarHeight = 44.0;
}

/// Resolved Apple HIG semantic palette derived from `CupertinoColors`.
@immutable
class QingMeiCupertinoPalette {
  const QingMeiCupertinoPalette({
    required this.isDark,
    required this.accent,
    required this.groupedBg,
    required this.cardBg,
    required this.elevatedBg,
    required this.systemBg,
    required this.secondaryBg,
    required this.fill,
    required this.secondaryFill,
    required this.tertiaryFill,
    required this.quaternaryFill,
    required this.separator,
    required this.opaqueSeparator,
    required this.label,
    required this.secondaryLabel,
    required this.tertiaryLabel,
    required this.barBg,
    required this.sidebarBg,
    required this.success,
    required this.warning,
    required this.destructive,
    required this.indigo,
    required this.teal,
  });

  final bool isDark;
  final Color accent;
  final Color groupedBg;
  final Color cardBg;
  final Color elevatedBg;
  final Color systemBg;
  final Color secondaryBg;
  final Color fill;
  final Color secondaryFill;
  final Color tertiaryFill;
  final Color quaternaryFill;
  final Color separator;
  final Color opaqueSeparator;
  final Color label;
  final Color secondaryLabel;
  final Color tertiaryLabel;
  final Color barBg;
  final Color sidebarBg;
  final Color success;
  final Color warning;
  final Color destructive;
  final Color indigo;
  final Color teal;

  Color get accentTint => accent.withValues(alpha: isDark ? 0.22 : 0.12);
  Color get successTint => success.withValues(alpha: isDark ? 0.22 : 0.13);
  Color get warningTint => warning.withValues(alpha: isDark ? 0.22 : 0.14);
  Color get destructiveTint => destructive.withValues(alpha: isDark ? 0.22 : 0.12);
  Color get indigoTint => indigo.withValues(alpha: isDark ? 0.22 : 0.12);

  static QingMeiCupertinoPalette of(BuildContext context) {
    final brightness = CupertinoTheme.maybeBrightnessOf(context) ??
        MediaQuery.platformBrightnessOf(context);
    final isDark = brightness == Brightness.dark;
    Color r(Color c) => CupertinoDynamicColor.resolve(c, context);

    return QingMeiCupertinoPalette(
      isDark: isDark,
      accent: r(CupertinoColors.systemBlue),
      groupedBg: r(CupertinoColors.systemGroupedBackground),
      cardBg: r(CupertinoColors.secondarySystemGroupedBackground),
      elevatedBg: r(CupertinoColors.tertiarySystemGroupedBackground),
      systemBg: r(CupertinoColors.systemBackground),
      secondaryBg: r(CupertinoColors.secondarySystemBackground),
      fill: r(CupertinoColors.systemFill),
      secondaryFill: r(CupertinoColors.secondarySystemFill),
      tertiaryFill: r(CupertinoColors.tertiarySystemFill),
      quaternaryFill: r(CupertinoColors.quaternarySystemFill),
      separator: r(CupertinoColors.separator),
      opaqueSeparator: r(CupertinoColors.opaqueSeparator),
      label: r(CupertinoColors.label),
      secondaryLabel: r(CupertinoColors.secondaryLabel),
      tertiaryLabel: r(CupertinoColors.tertiaryLabel),
      barBg: isDark
          ? const Color(0xFF1C1C1E)
          : const Color(0xFFF7F7FA),
      sidebarBg: isDark
          ? const Color(0xFF161618)
          : const Color(0xFFF2F2F7),
      success: r(CupertinoColors.systemGreen),
      warning: r(CupertinoColors.systemOrange),
      destructive: r(CupertinoColors.systemRed),
      indigo: r(CupertinoColors.systemIndigo),
      teal: r(CupertinoColors.systemTeal),
    );
  }
}

extension QingMeiCupertinoContext on BuildContext {
  QingMeiCupertinoPalette get qmCupertino => QingMeiCupertinoPalette.of(this);
}

/// Pure Apple HIG `CupertinoThemeData` factory using `CupertinoColors.systemBlue`.
abstract final class QingMeiCupertinoTheme {
  static const CupertinoDynamicColor barBackgroundColor =
      CupertinoDynamicColor.withBrightness(
    color: Color(0xFFF7F7FA),
    darkColor: Color(0xFF1C1C1E),
  );

  static final CupertinoThemeData _systemTheme = _create(null);
  static final CupertinoThemeData _lightTheme = _create(Brightness.light);
  static final CupertinoThemeData _darkTheme = _create(Brightness.dark);

  static Brightness? toCupertinoBrightness(UiThemeMode mode) {
    switch (mode) {
      case UiThemeMode.system:
        return null;
      case UiThemeMode.light:
        return Brightness.light;
      case UiThemeMode.dark:
        return Brightness.dark;
    }
  }

  static CupertinoThemeData build(UiThemeMode mode) {
    switch (mode) {
      case UiThemeMode.system:
        return _systemTheme;
      case UiThemeMode.light:
        return _lightTheme;
      case UiThemeMode.dark:
        return _darkTheme;
    }
  }

  static CupertinoThemeData _create(Brightness? brightness) {
    return CupertinoThemeData(
      brightness: brightness,
      primaryColor: CupertinoColors.systemBlue,
      primaryContrastingColor: CupertinoColors.white,
      barBackgroundColor: barBackgroundColor,
      scaffoldBackgroundColor: CupertinoColors.systemGroupedBackground,
      applyThemeToAll: true,
      textTheme: const CupertinoTextThemeData(
        primaryColor: CupertinoColors.systemBlue,
        textStyle: TextStyle(
          fontSize: 15,
          height: 1.45,
          letterSpacing: -0.2,
          color: CupertinoColors.label,
        ),
        navTitleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
          color: CupertinoColors.label,
        ),
        navLargeTitleTextStyle: TextStyle(
          fontSize: 32,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.6,
          color: CupertinoColors.label,
        ),
        navActionTextStyle: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w400,
          color: CupertinoColors.systemBlue,
        ),
        tabLabelTextStyle: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w500,
          letterSpacing: -0.1,
        ),
      ),
    );
  }
}
