import 'package:material_ui/material_ui.dart';

/// Supported appearance modes. OLED uses true black canvas inside dark mode.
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

/// Curated warm-friendly signal accents.
enum AccentSeed {
  cobalt('Cobalt', Color(0xFF4B8AF0)),
  emerald('Emerald', Color(0xFF28966E)),
  amber('Amber', Color(0xFFD9822B)),
  rose('Rose', Color(0xFFD6546E)),
  violet('Violet', Color(0xFF7D66F0));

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

/// Semantic colors that stay consistent across accents and dynamic wallpaper themes.
@immutable
class AppSemanticColors extends ThemeExtension<AppSemanticColors> {
  const AppSemanticColors({
    required this.positive,
    required this.warning,
    required this.neutralBadge,
  });

  static const AppSemanticColors light = AppSemanticColors(
    positive: Color(0xFF1E7E58),
    warning: Color(0xFFC86D14),
    neutralBadge: Color(0xFF526071),
  );

  static const AppSemanticColors dark = AppSemanticColors(
    positive: Color(0xFF5CD6A3),
    warning: Color(0xFFF4AE5B),
    neutralBadge: Color(0xFF9AA7B8),
  );

  final Color positive;
  final Color warning;
  final Color neutralBadge;

  static AppSemanticColors of(BuildContext context) {
    final ext = Theme.of(context).extension<AppSemanticColors>();
    if (ext != null) return ext;
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }

  @override
  AppSemanticColors copyWith({
    Color? positive,
    Color? warning,
    Color? neutralBadge,
  }) {
    return AppSemanticColors(
      positive: positive ?? this.positive,
      warning: warning ?? this.warning,
      neutralBadge: neutralBadge ?? this.neutralBadge,
    );
  }

  @override
  AppSemanticColors lerp(covariant AppSemanticColors? other, double t) {
    if (other == null) return this;
    return AppSemanticColors(
      positive: Color.lerp(positive, other.positive, t) ?? positive,
      warning: Color.lerp(warning, other.warning, t) ?? warning,
      neutralBadge:
          Color.lerp(neutralBadge, other.neutralBadge, t) ?? neutralBadge,
    );
  }
}

const String kAppFontFamily = 'GoogleSans';

// Warm alabaster Light surfaces
const Color _lightScaffold = Color(0xFFF7F5F0);
const Color _lightSurface = Color(0xFFFFFFFF);
const Color _lightSurfaceHigh = Color(0xFFEFECE5);
const Color _lightDivider = Color(0xFFE6E0D6);
const Color _lightOnSurface = Color(0xFF1A1816);
const Color _lightOnSurfaceVariant = Color(0xFF5C564E);

// Warm charcoal Dark surfaces
const Color _darkScaffold = Color(0xFF141311);
const Color _darkSurface = Color(0xFF1E1C19);
const Color _darkSurfaceHigh = Color(0xFF292622);
const Color _darkDivider = Color(0xFF332F2A);
const Color _darkOnSurface = Color(0xFFF5F2EC);
const Color _darkOnSurfaceVariant = Color(0xFFB8B1A6);

// True-black OLED surfaces with warm lifted cards
const Color _oledScaffold = Color(0xFF000000);
const Color _oledSurface = Color(0xFF11100E);
const Color _oledSurfaceHigh = Color(0xFF1C1A17);
const Color _oledDivider = Color(0xFF26231F);
const Color _oledOnSurface = Color(0xFFF7F5F0);
const Color _oledOnSurfaceVariant = Color(0xFFB8B1A6);

const BorderRadius kAppMenuRadius = BorderRadius.all(Radius.circular(18));

/// Cohesive popup surface color for `DropdownButtonFormField` menus.
Color appDropdownColor(BuildContext context) {
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  return theme.brightness == Brightness.dark
      ? scheme.surfaceContainerHigh
      : scheme.surface;
}

/// Crisp rounded chevron used on all dropdown selectors.
Widget appDropdownIcon(BuildContext context) {
  return Icon(
    Icons.keyboard_arrow_down_rounded,
    size: 22,
    color: Theme.of(context).colorScheme.onSurfaceVariant,
  );
}

/// Builds the warm, high-contrast Material 3 theme for Light, Dark, and OLED modes.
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
  final onSurface = switch ((isDark, useOled)) {
    (false, _) => _lightOnSurface,
    (true, false) => _darkOnSurface,
    (true, true) => _oledOnSurface,
  };
  final onSurfaceVariant = switch ((isDark, useOled)) {
    (false, _) => _lightOnSurfaceVariant,
    (true, false) => _darkOnSurfaceVariant,
    (true, true) => _oledOnSurfaceVariant,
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
    onSurface: onSurface,
    onSurfaceVariant: onSurfaceVariant,
    surfaceContainerLowest: scaffold,
    surfaceContainerLow: surface,
    surfaceContainer: surface,
    surfaceContainerHigh: surfaceHigh,
    surfaceContainerHighest: surfaceHigh,
    outlineVariant: divider,
  );

  final semantic = isDark ? AppSemanticColors.dark : AppSemanticColors.light;

  final typography = isDark
      ? Typography.material2021().white
      : Typography.material2021().black;
  final textTheme = typography
      .apply(
        fontFamily: kAppFontFamily,
        bodyColor: onSurface,
        displayColor: onSurface,
      )
      .copyWith(
        displayLarge: typography.displayLarge?.copyWith(
          fontFamily: kAppFontFamily,
          fontSize: 38,
          fontWeight: FontWeight.w700,
          letterSpacing: -1.0,
          height: 1.15,
          color: onSurface,
        ),
        displayMedium: typography.displayMedium?.copyWith(
          fontFamily: kAppFontFamily,
          fontSize: 32,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.8,
          height: 1.15,
          color: onSurface,
        ),
        headlineMedium: typography.headlineMedium?.copyWith(
          fontFamily: kAppFontFamily,
          fontSize: 24,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
          height: 1.2,
          color: onSurface,
        ),
        titleLarge: typography.titleLarge?.copyWith(
          fontFamily: kAppFontFamily,
          fontSize: 21,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          color: onSurface,
        ),
        titleMedium: typography.titleMedium?.copyWith(
          fontFamily: kAppFontFamily,
          fontSize: 16,
          fontWeight: FontWeight.w600,
          height: 1.3,
          color: onSurface,
        ),
        titleSmall: typography.titleSmall?.copyWith(
          fontFamily: kAppFontFamily,
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          color: onSurface,
        ),
        bodyLarge: typography.bodyLarge?.copyWith(
          fontFamily: kAppFontFamily,
          fontSize: 15.5,
          fontWeight: FontWeight.w400,
          height: 1.45,
          color: onSurface,
        ),
        bodyMedium: typography.bodyMedium?.copyWith(
          fontFamily: kAppFontFamily,
          fontSize: 14.5,
          fontWeight: FontWeight.w400,
          height: 1.4,
          color: onSurface,
        ),
        bodySmall: typography.bodySmall?.copyWith(
          fontFamily: kAppFontFamily,
          fontSize: 13,
          fontWeight: FontWeight.w500,
          height: 1.35,
          color: onSurfaceVariant,
        ),
        labelLarge: typography.labelLarge?.copyWith(
          fontFamily: kAppFontFamily,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: onSurface,
        ),
        labelMedium: typography.labelMedium?.copyWith(
          fontFamily: kAppFontFamily,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: onSurface,
        ),
        labelSmall: typography.labelSmall?.copyWith(
          fontFamily: kAppFontFamily,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
          color: onSurfaceVariant,
        ),
      );

  final menuSurface = isDark ? surfaceHigh : surface;
  final menuBorder = isDark
      ? BorderSide(color: divider, width: 0.75)
      : BorderSide.none;
  final cardBorder = useOled
      ? BorderSide(color: divider.withValues(alpha: 0.75), width: 0.75)
      : BorderSide.none;
  final switchOffTrack = isDark
      ? const Color(0xFF3A352F)
      : const Color(0xFFDDD6CA);
  final switchOffThumb = isDark ? const Color(0xFFB8B1A6) : Colors.white;

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: kAppFontFamily,
    colorScheme: scheme,
    extensions: <ThemeExtension<dynamic>>[semantic],
    scaffoldBackgroundColor: scaffold,
    canvasColor: menuSurface,
    dividerColor: divider,
    textTheme: textTheme,
    primaryTextTheme: textTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: scaffold,
      foregroundColor: onSurface,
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
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: cardBorder,
      ),
    ),
    dividerTheme: DividerThemeData(color: divider, thickness: 1, space: 1),
    navigationBarTheme: NavigationBarThemeData(
      height: 74,
      backgroundColor: surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primary.withValues(alpha: isDark ? 0.24 : 0.15),
      indicatorShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontFamily: kAppFontFamily,
          fontSize: 13,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: selected ? onSurface : onSurfaceVariant,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 24,
          color: selected ? scheme.primary : onSurfaceVariant,
        );
      }),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: menuSurface,
      surfaceTintColor: Colors.transparent,
      elevation: isDark ? 4 : 10,
      shadowColor: Colors.black.withValues(alpha: isDark ? 0.5 : 0.16),
      menuPadding: const EdgeInsets.symmetric(vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: kAppMenuRadius,
        side: menuBorder,
      ),
      textStyle: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
      labelTextStyle: WidgetStatePropertyAll(
        textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(menuSurface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: WidgetStatePropertyAll(isDark ? 0 : 8),
        shadowColor: WidgetStatePropertyAll(
          Colors.black.withValues(alpha: 0.14),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 6),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: kAppMenuRadius,
            side: menuBorder,
          ),
        ),
      ),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      textStyle: textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500),
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(menuSurface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: WidgetStatePropertyAll(isDark ? 0 : 8),
        shadowColor: WidgetStatePropertyAll(
          Colors.black.withValues(alpha: 0.14),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 6),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: kAppMenuRadius,
            side: menuBorder,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceHigh,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: surfaceHigh,
      selectedColor: scheme.primary.withValues(alpha: isDark ? 0.24 : 0.14),
      side: BorderSide.none,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      labelStyle: textTheme.labelMedium?.copyWith(fontSize: 13.5),
      checkmarkColor: scheme.primary,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return onSurfaceVariant.withValues(alpha: 0.45);
        }
        return states.contains(WidgetState.selected)
            ? scheme.onPrimary
            : switchOffThumb;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return switchOffTrack.withValues(alpha: 0.45);
        }
        return states.contains(WidgetState.selected)
            ? scheme.primary
            : switchOffTrack;
      }),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      trackOutlineWidth: const WidgetStatePropertyAll(0),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      borderRadius: BorderRadius.circular(999),
      linearTrackColor: surfaceHigh,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        elevation: 0,
        minimumSize: const Size(0, 50),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: textTheme.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        elevation: 0,
        minimumSize: const Size(0, 50),
        backgroundColor: surfaceHigh,
        foregroundColor: onSurface,
        side: BorderSide.none,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: textTheme.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 44),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: textTheme.labelLarge?.copyWith(fontSize: 14.5),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(0, 48)),
        elevation: const WidgetStatePropertyAll(0),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        side: const WidgetStatePropertyAll(BorderSide.none),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return scheme.primary.withValues(alpha: isDark ? 0.24 : 0.14);
          }
          return surfaceHigh;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return scheme.primary;
          }
          return onSurfaceVariant;
        }),
        textStyle: WidgetStatePropertyAll(
          textTheme.labelLarge?.copyWith(fontSize: 14),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surfaceHigh,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      labelStyle: textTheme.bodyMedium?.copyWith(color: onSurfaceVariant),
      hintStyle: textTheme.bodyMedium?.copyWith(color: onSurfaceVariant),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.primary, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.error, width: 1.2),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.error, width: 1.6),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      dragHandleColor: onSurfaceVariant.withValues(alpha: 0.35),
      dragHandleSize: const Size(38, 4),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: useOled
            ? BorderSide(color: divider, width: 0.75)
            : BorderSide.none,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      backgroundColor: isDark ? surfaceHigh : _lightOnSurface,
      contentTextStyle: textTheme.bodyMedium?.copyWith(
        color: isDark ? _darkOnSurface : Colors.white,
        fontWeight: FontWeight.w500,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    listTileTheme: ListTileThemeData(
      minVerticalPadding: 10,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      iconColor: onSurfaceVariant,
      titleTextStyle: textTheme.titleMedium,
      subtitleTextStyle: textTheme.bodySmall,
    ),
  );
}
