import 'package:material_ui/material_ui.dart';
import '../models/common_models.dart';

/// MD3 Window Size Class breakpoints for Phone / Pad / PC adaptive layout.
abstract final class QingMeiBreakpoints {
  static const double compactMax = 600;
  static const double dualPaneMin = 840;
  static const double expandedMin = 1200;

  static bool isPhone(double width) => width < compactMax;
  static bool isPad(double width) => width >= compactMax && width < expandedMin;
  static bool isDesktop(double width) => width >= expandedMin;
  static bool supportsMasterDetail(double width) => width >= dualPaneMin;
}

/// Custom NotebookLM × MD3 semantic surfaces and status colors.
@immutable
class QingMeiColors extends ThemeExtension<QingMeiColors> {
  const QingMeiColors({
    required this.canvas,
    required this.surfacePaper,
    required this.surfaceContainerLow,
    required this.surfaceContainer,
    required this.surfaceContainerHigh,
    required this.success,
    required this.successContainer,
    required this.warning,
    required this.warningContainer,
    required this.borderSubtle,
  });

  final Color canvas;
  final Color surfacePaper;
  final Color surfaceContainerLow;
  final Color surfaceContainer;
  final Color surfaceContainerHigh;
  final Color success;
  final Color successContainer;
  final Color warning;
  final Color warningContainer;
  final Color borderSubtle;

  static const light = QingMeiColors(
    canvas: Color(0xFFEFF4F3),
    surfacePaper: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFF6FAFA),
    surfaceContainer: Color(0xFFEBF1F0),
    surfaceContainerHigh: Color(0xFFE2EAE8),
    success: Color(0xFF146C2E),
    successContainer: Color(0xFFD5F5DD),
    warning: Color(0xFF9A5B00),
    warningContainer: Color(0xFFFFECCC),
    borderSubtle: Color(0xFFDCE5E3),
  );

  static const dark = QingMeiColors(
    canvas: Color(0xFF0E1413),
    surfacePaper: Color(0xFF161D1C),
    surfaceContainerLow: Color(0xFF1A2221),
    surfaceContainer: Color(0xFF202927),
    surfaceContainerHigh: Color(0xFF283230),
    success: Color(0xFF81D896),
    successContainer: Color(0xFF143C21),
    warning: Color(0xFFF5C16C),
    warningContainer: Color(0xFF42300E),
    borderSubtle: Color(0xFF283432),
  );

  @override
  QingMeiColors copyWith({
    Color? canvas,
    Color? surfacePaper,
    Color? surfaceContainerLow,
    Color? surfaceContainer,
    Color? surfaceContainerHigh,
    Color? success,
    Color? successContainer,
    Color? warning,
    Color? warningContainer,
    Color? borderSubtle,
  }) {
    return QingMeiColors(
      canvas: canvas ?? this.canvas,
      surfacePaper: surfacePaper ?? this.surfacePaper,
      surfaceContainerLow: surfaceContainerLow ?? this.surfaceContainerLow,
      surfaceContainer: surfaceContainer ?? this.surfaceContainer,
      surfaceContainerHigh: surfaceContainerHigh ?? this.surfaceContainerHigh,
      success: success ?? this.success,
      successContainer: successContainer ?? this.successContainer,
      warning: warning ?? this.warning,
      warningContainer: warningContainer ?? this.warningContainer,
      borderSubtle: borderSubtle ?? this.borderSubtle,
    );
  }

  @override
  QingMeiColors lerp(ThemeExtension<QingMeiColors>? other, double t) {
    if (other is! QingMeiColors) return this;
    return QingMeiColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surfacePaper: Color.lerp(surfacePaper, other.surfacePaper, t)!,
      surfaceContainerLow: Color.lerp(surfaceContainerLow, other.surfaceContainerLow, t)!,
      surfaceContainer: Color.lerp(surfaceContainer, other.surfaceContainer, t)!,
      surfaceContainerHigh: Color.lerp(surfaceContainerHigh, other.surfaceContainerHigh, t)!,
      success: Color.lerp(success, other.success, t)!,
      successContainer: Color.lerp(successContainer, other.successContainer, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningContainer: Color.lerp(warningContainer, other.warningContainer, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
    );
  }
}

extension QingMeiThemeContext on BuildContext {
  QingMeiColors get qmColors =>
      Theme.of(this).extension<QingMeiColors>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? QingMeiColors.dark
          : QingMeiColors.light);
}

/// Official 5-theme CBT exam color palettes (completely independent of global light/dark mode).
@immutable
class CbtThemePalette {
  const CbtThemePalette({
    required this.theme,
    required this.label,
    required this.background,
    required this.paper,
    required this.headerBg,
    required this.text,
    required this.mutedText,
    required this.accent,
    required this.accentContainer,
    required this.border,
    required this.highlightYellow,
    required this.isDark,
  });

  final CbtTheme theme;
  final String label;
  final Color background;
  final Color paper;
  final Color headerBg;
  final Color text;
  final Color mutedText;
  final Color accent;
  final Color accentContainer;
  final Color border;
  final Color highlightYellow;
  final bool isDark;

  static CbtThemePalette of(CbtTheme theme) {
    switch (theme) {
      case CbtTheme.theme1:
        return const CbtThemePalette(
          theme: CbtTheme.theme1,
          label: '风格一（默认蓝）',
          background: Color(0xFFEEF3FA),
          paper: Color(0xFFFFFFFF),
          headerBg: Color(0xFF1A56A8),
          text: Color(0xFF192231),
          mutedText: Color(0xFF5A687C),
          accent: Color(0xFF1A56A8),
          accentContainer: Color(0xFFDCE9FC),
          border: Color(0xFFD3DFEE),
          highlightYellow: Color(0xFFFFEE93),
          isDark: false,
        );
      case CbtTheme.theme2:
        return const CbtThemePalette(
          theme: CbtTheme.theme2,
          label: '风格二（护眼绿）',
          background: Color(0xFFE5F1E7),
          paper: Color(0xFFF3FAF4),
          headerBg: Color(0xFF1B6B46),
          text: Color(0xFF182A1E),
          mutedText: Color(0xFF4F6B57),
          accent: Color(0xFF1B6B46),
          accentContainer: Color(0xFFCDEBD6),
          border: Color(0xFFC6DEC9),
          highlightYellow: Color(0xFFF9E57B),
          isDark: false,
        );
      case CbtTheme.theme3:
        return const CbtThemePalette(
          theme: CbtTheme.theme3,
          label: '风格三（暖纸黄）',
          background: Color(0xFFF6EFE0),
          paper: Color(0xFFFDF9F0),
          headerBg: Color(0xFF8C5A1E),
          text: Color(0xFF2B2114),
          mutedText: Color(0xFF705E47),
          accent: Color(0xFF8C5A1E),
          accentContainer: Color(0xFFF2E2C4),
          border: Color(0xFFE5D7BC),
          highlightYellow: Color(0xFFFFDC73),
          isDark: false,
        );
      case CbtTheme.theme4:
        return const CbtThemePalette(
          theme: CbtTheme.theme4,
          label: '风格四（经典灰）',
          background: Color(0xFFEAECEF),
          paper: Color(0xFFF8F9FA),
          headerBg: Color(0xFF3E4752),
          text: Color(0xFF1D2228),
          mutedText: Color(0xFF5D6671),
          accent: Color(0xFF3E4752),
          accentContainer: Color(0xFFDCE1E7),
          border: Color(0xFFD0D5DC),
          highlightYellow: Color(0xFFFFEA85),
          isDark: false,
        );
      case CbtTheme.theme5:
        return const CbtThemePalette(
          theme: CbtTheme.theme5,
          label: '风格五（深色夜览）',
          background: Color(0xFF101518),
          paper: Color(0xFF182024),
          headerBg: Color(0xFF121A1F),
          text: Color(0xFFE5ECF0),
          mutedText: Color(0xFF96A6B0),
          accent: Color(0xFF7FD5C7),
          accentContainer: Color(0xFF1E3C37),
          border: Color(0xFF29363D),
          highlightYellow: Color(0xFF6B5915),
          isDark: true,
        );
    }
  }
}

/// QingMei Jade Teal (`#006A60`) Material Design 3 × NotebookLM theme factory.
abstract final class QingMeiTheme {
  static const Color seedColor = Color(0xFF006A60);

  static ThemeMode toFlutterThemeMode(UiThemeMode mode) {
    switch (mode) {
      case UiThemeMode.system:
        return ThemeMode.system;
      case UiThemeMode.light:
        return ThemeMode.light;
      case UiThemeMode.dark:
        return ThemeMode.dark;
    }
  }

  static final ThemeData _lightTheme = _createLight();
  static final ThemeData _darkTheme = _createDark();

  static ThemeData light() => _lightTheme;

  static ThemeData dark() => _darkTheme;

  static ThemeData _createLight() {
    final base = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: Brightness.light,
    );
    final scheme = base.copyWith(
      primary: const Color(0xFF006A60),
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFFC7F2E9),
      onPrimaryContainer: const Color(0xFF00201C),
      secondaryContainer: const Color(0xFFD3EAE5),
      onSecondaryContainer: const Color(0xFF0A2420),
      tertiary: const Color(0xFF3F5F7B),
      onTertiary: Colors.white,
      tertiaryContainer: const Color(0xFFD4E6F9),
      onTertiaryContainer: const Color(0xFF0D253A),
      error: const Color(0xFFBA1A1A),
      surface: const Color(0xFFFFFFFF),
      surfaceContainerLowest: const Color(0xFFFFFFFF),
      surfaceContainerLow: const Color(0xFFF6FAFA),
      surfaceContainer: const Color(0xFFEBF1F0),
      surfaceContainerHigh: const Color(0xFFE2EAE8),
      surfaceContainerHighest: const Color(0xFFD9E3E1),
      outlineVariant: const Color(0xFFDCE5E3),
    );
    return _buildTheme(scheme, QingMeiColors.light);
  }

  static ThemeData _createDark() {
    final base = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: Brightness.dark,
    );
    final scheme = base.copyWith(
      primary: const Color(0xFF7FD5C7),
      onPrimary: const Color(0xFF003731),
      primaryContainer: const Color(0xFF005048),
      onPrimaryContainer: const Color(0xFFC7F2E9),
      secondaryContainer: const Color(0xFF2B4642),
      onSecondaryContainer: const Color(0xFFD3EAE5),
      tertiary: const Color(0xFFA7CBE8),
      onTertiary: const Color(0xFF10334C),
      tertiaryContainer: const Color(0xFF274761),
      onTertiaryContainer: const Color(0xFFD4E6F9),
      error: const Color(0xFFFFB4AB),
      surface: const Color(0xFF161D1C),
      surfaceContainerLowest: const Color(0xFF0E1413),
      surfaceContainerLow: const Color(0xFF1A2221),
      surfaceContainer: const Color(0xFF202927),
      surfaceContainerHigh: const Color(0xFF283230),
      surfaceContainerHighest: const Color(0xFF303B39),
      outlineVariant: const Color(0xFF283432),
    );
    return _buildTheme(scheme, QingMeiColors.dark);
  }

  static ThemeData _buildTheme(ColorScheme scheme, QingMeiColors ext) {
    final isDark = scheme.brightness == Brightness.dark;
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: ext.canvas,
      extensions: [ext],
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(
        backgroundColor: ext.canvas,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
          letterSpacing: -0.2,
        ),
      ),
      cardTheme: CardThemeData(
        color: ext.surfacePaper,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: ext.borderSubtle, width: 1),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: ext.surfacePaper,
        indicatorColor: scheme.secondaryContainer,
        elevation: 0,
        height: 68,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
            size: 22,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? scheme.primary : scheme.onSurfaceVariant,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: ext.canvas,
        indicatorColor: scheme.secondaryContainer,
        indicatorShape: const StadiumBorder(),
        selectedIconTheme: IconThemeData(color: scheme.primary, size: 22),
        unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant, size: 22),
        selectedLabelTextStyle: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: scheme.primary,
        ),
        unselectedLabelTextStyle: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          color: scheme.onSurfaceVariant,
        ),
      ),
      navigationDrawerTheme: NavigationDrawerThemeData(
        backgroundColor: ext.canvas,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.secondaryContainer,
        indicatorShape: const StadiumBorder(),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: ext.surfacePaper,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: ext.surfacePaper,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: ext.surfaceContainer,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: ext.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: ext.surfaceContainer,
        selectedColor: scheme.primaryContainer,
        side: BorderSide(color: ext.borderSubtle),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        labelStyle: TextStyle(fontSize: 13, color: scheme.onSurface),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          side: BorderSide(color: ext.borderSubtle),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: ext.borderSubtle,
        thickness: 1,
        space: 1,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? const Color(0xFF283230) : const Color(0xFF1D2625),
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
}
