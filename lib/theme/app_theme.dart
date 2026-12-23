import 'package:material_ui/material_ui.dart';

/// Supported appearance modes. OLED uses near-black surfaces inside dark mode.
enum AppThemeMode {
  system('System'),
  light('Light'),
  dark('Dark'),
  oled('OLED');

  const AppThemeMode(this.label);

  final String label;

  static AppThemeMode fromKey(String? key) {
    for (final mode in values) {
      if (mode.name == key) {
        return mode;
      }
    }
    return AppThemeMode.system;
  }
}

/// Curated editorial signal accents.
enum AccentSeed {
  cobalt('Cobalt', Color(0xFF5EA0FF)),
  emerald('Emerald', Color(0xFF2EA078)),
  amber('Amber', Color(0xFFE08A2E)),
  rose('Rose', Color(0xFFDF5B74)),
  violet('Violet', Color(0xFF8B72FF));

  const AccentSeed(this.label, this.seedColor);

  final String label;
  final Color seedColor;

  static AccentSeed fromKey(String? key) {
    for (final seed in values) {
      if (seed.name == key) {
        return seed;
      }
    }
    return AccentSeed.cobalt;
  }
}

const String kAppFontFamily = 'GoogleSans';

const Color _lightScaffold = Color(0xFFFAFAF8);
const Color _lightSurface = Color(0xFFFFFFFF);
const Color _lightSurfaceHigh = Color(0xFFF3F3F0);
const Color _lightDivider = Color(0xFFE4E4E7);

const Color _darkScaffold = Color(0xFF121316);
const Color _darkSurface = Color(0xFF1A1C21);
const Color _darkSurfaceHigh = Color(0xFF22252C);
const Color _darkDivider = Color(0xFF282B33);

const Color _oledScaffold = Color(0xFF0A0A0B);
const Color _oledSurface = Color(0xFF121215);
const Color _oledSurfaceHigh = Color(0xFF19191E);
const Color _oledDivider = Color(0xFF1E1E24);

/// Builds the Editorial Material 3 theme for the requested surface polarity.
ThemeData buildAppTheme({
  required Brightness brightness,
  required bool oled,
  required AccentSeed accent,
  ColorScheme? dynamicScheme,
}) {
  final isDark = brightness == Brightness.dark;
  final useOled = isDark && oled;

  final scaffold = switch ((isDark, useOled)) {
    (false, _) => _lightScaffold,
    (true, false) => _darkScaffold,
    (true, true) => _oledScaffold,
  };
  final surface = switch ((isDark, useOled)) {
    (false, _) => _lightSurface,
    (true, false) => _darkSurface,
    (true, true) => _oledSurface,
  };
  final surfaceHigh = switch ((isDark, useOled)) {
    (false, _) => _lightSurfaceHigh,
    (true, false) => _darkSurfaceHigh,
    (true, true) => _oledSurfaceHigh,
  };
  final divider = switch ((isDark, useOled)) {
    (false, _) => _lightDivider,
    (true, false) => _darkDivider,
    (true, true) => _oledDivider,
  };

  final baseScheme =
      (dynamicScheme != null && dynamicScheme.brightness == brightness)
          ? dynamicScheme
          : ColorScheme.fromSeed(
              seedColor: accent.seedColor,
              brightness: brightness,
            );

  final scheme = baseScheme.copyWith(
    surface: surface,
    surfaceContainerLowest: scaffold,
    surfaceContainerLow: surface,
    surfaceContainer: surface,
    surfaceContainerHigh: surfaceHigh,
    surfaceContainerHighest: surfaceHigh,
    outlineVariant: divider,
  );

  final typography = isDark
      ? Typography.material2021().white
      : Typography.material2021().black;
  final textTheme = typography
      .apply(
        fontFamily: kAppFontFamily,
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
      )
      .copyWith(
        displayLarge: typography.displayLarge?.copyWith(
          fontFamily: kAppFontFamily,
          fontWeight: FontWeight.w600,
          letterSpacing: -1.0,
          color: scheme.onSurface,
        ),
        displayMedium: typography.displayMedium?.copyWith(
          fontFamily: kAppFontFamily,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.6,
          color: scheme.onSurface,
        ),
        headlineMedium: typography.headlineMedium?.copyWith(
          fontFamily: kAppFontFamily,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.4,
          color: scheme.onSurface,
        ),
        titleLarge: typography.titleLarge?.copyWith(
          fontFamily: kAppFontFamily,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          color: scheme.onSurface,
        ),
        titleMedium: typography.titleMedium?.copyWith(
          fontFamily: kAppFontFamily,
          fontWeight: FontWeight.w500,
          color: scheme.onSurface,
        ),
        labelLarge: typography.labelLarge?.copyWith(
          fontFamily: kAppFontFamily,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
      );

  final hairlineSide = BorderSide(color: divider, width: 1);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: kAppFontFamily,
    colorScheme: scheme,
    scaffoldBackgroundColor: scaffold,
    canvasColor: scaffold,
    textTheme: textTheme,
    primaryTextTheme: textTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: scaffold,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleTextStyle: textTheme.titleLarge,
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: hairlineSide,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: divider,
      thickness: 1,
      space: 1,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primary.withValues(alpha: isDark ? 0.2 : 0.14),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontFamily: kAppFontFamily,
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 22,
          color: selected ? scheme.primary : scheme.onSurfaceVariant,
        );
      }),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: surface,
      selectedColor: scheme.primary.withValues(alpha: isDark ? 0.22 : 0.14),
      side: hairlineSide,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
      ),
      labelStyle: textTheme.labelLarge?.copyWith(fontSize: 13),
      checkmarkColor: scheme.primary,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: textTheme.labelLarge?.copyWith(fontSize: 15),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        side: hairlineSide,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: textTheme.labelLarge?.copyWith(fontSize: 15),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: hairlineSide,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: hairlineSide,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
    ),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      iconColor: scheme.onSurfaceVariant,
      titleTextStyle: textTheme.titleMedium,
      subtitleTextStyle: textTheme.bodyMedium?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
    ),
  );
}
