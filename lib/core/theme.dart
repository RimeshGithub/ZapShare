import 'package:flutter/material.dart';

/// Max content width shared by the Home, History, Received and Settings tabs.
const double kContentMaxWidth = 800;

/// ZapShare design tokens: black / white neutrals with a single electric-blue accent.
class Brand {
  Brand._();

  static const blue = Color(0xFF2563EB); // primary action colour
  static const blueBright = Color(0xFF3B82F6);
  static const blueDeep = Color(0xFF1D4ED8);
  static const navy = Color(0xFF1E3A8A);
  static const ink = Color(0xFF0A0A0B); // near-black
  static const success = Color(0xFF16A34A);

  static const gradient = LinearGradient(
    colors: [Color(0xFF3B82F6), Color(0xFF1D4ED8)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Deep blue-black used for hero / brand panels.
  static const darkGradient = LinearGradient(
    colors: [Color(0xFF0B1226), Color(0xFF0A0A0B)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// App-wide background (painted once behind every screen in main.dart).
  static LinearGradient background(Brightness b) => b == Brightness.dark
      ? const LinearGradient(
          colors: [Color(0xFF0E2047), Color(0xFF060A16), Color(0xFF050506)],
          stops: [0, 0.5, 1],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        )
      : const LinearGradient(
          colors: [Color(0xFFDCE9FF), Color(0xFFF4F8FF), Colors.white],
          stops: [0, 0.5, 1],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        );

  static const radius = 20.0; // cards
  static const radiusSm = 14.0; // buttons, fields
  static const radiusLg = 28.0; // hero surfaces
}

/// No animation when pushing/popping pages: the new screen appears instantly on every platform.
class SmoothPageTransitions extends PageTransitionsBuilder {
  const SmoothPageTransitions();
  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) => child;
}

ColorScheme _scheme(Brightness b) {
  final base = ColorScheme.fromSeed(seedColor: Brand.blue, brightness: b);
  if (b == Brightness.light) {
    return base.copyWith(
      primary: Brand.blue,
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFFE6EEFF),
      onPrimaryContainer: const Color(0xFF1E3A8A),
      secondary: const Color(0xFF111827),
      onSecondary: Colors.white,
      secondaryContainer: const Color(0xFFEEF3FF),
      onSecondaryContainer: const Color(0xFF1E3A8A),
      tertiary: Brand.blueBright,
      onTertiary: Colors.white,
      tertiaryContainer: const Color(0xFFDCEBFF),
      onTertiaryContainer: const Color(0xFF1E3A8A),
      error: const Color(0xFFDC2626),
      onError: Colors.white,
      errorContainer: const Color(0xFFFEE2E2),
      onErrorContainer: const Color(0xFF7F1D1D),
      surface: Colors.white,
      onSurface: Brand.ink,
      onSurfaceVariant: const Color(0xFF5B6270),
      outline: const Color(0xFF9AA1AE),
      outlineVariant: const Color(0xFFE4E7EC),
      surfaceTint: Colors.transparent,
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: const Color(0xFFF8F9FB),
      surfaceContainer: const Color(0xFFF4F6F9),
      surfaceContainerHigh: const Color(0xFFEEF1F5),
      surfaceContainerHighest: const Color(0xFFE8ECF1),
      inverseSurface: Brand.ink,
      onInverseSurface: Colors.white,
      inversePrimary: const Color(0xFF93B4FF),
      shadow: Colors.black,
    );
  }
  return base.copyWith(
    primary: Brand.blueBright,
    onPrimary: Colors.white,
    primaryContainer: const Color(0xFF10264F),
    onPrimaryContainer: const Color(0xFFC7DAFF),
    secondary: const Color(0xFFCBD5E1),
    onSecondary: Brand.ink,
    secondaryContainer: const Color(0xFF111C33),
    onSecondaryContainer: const Color(0xFFC7DAFF),
    tertiary: const Color(0xFF60A5FA),
    onTertiary: Brand.ink,
    tertiaryContainer: const Color(0xFF12305F),
    onTertiaryContainer: const Color(0xFFDCEBFF),
    error: const Color(0xFFF87171),
    onError: Brand.ink,
    errorContainer: const Color(0xFF3B1414),
    onErrorContainer: const Color(0xFFFECACA),
    surface: const Color(0xFF050506),
    onSurface: const Color(0xFFF4F5F7),
    onSurfaceVariant: const Color(0xFFA1A7B3),
    outline: const Color(0xFF6B7280),
    outlineVariant: const Color(0xFF26282D),
    surfaceTint: Colors.transparent,
    surfaceContainerLowest: Colors.black,
    surfaceContainerLow: const Color(0xFF0B0B0D),
    surfaceContainer: const Color(0xFF111113),
    surfaceContainerHigh: const Color(0xFF17181B),
    surfaceContainerHighest: const Color(0xFF1E1F23),
    inverseSurface: const Color(0xFFF4F5F7),
    onInverseSurface: Brand.ink,
    inversePrimary: Brand.blue,
    shadow: Colors.black,
  );
}

ThemeData buildTheme(Brightness b) {
  final scheme = _scheme(b);
  final base = ThemeData(brightness: b, useMaterial3: true).textTheme.apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface);
  final text = base.copyWith(
    displaySmall: base.displaySmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -1),
    headlineMedium: base.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.8),
    headlineSmall: base.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.6),
    titleLarge: base.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
    titleMedium: base.titleMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.1),
    titleSmall: base.titleSmall?.copyWith(fontWeight: FontWeight.w600),
    labelLarge: base.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    labelMedium: base.labelMedium?.copyWith(fontWeight: FontWeight.w600),
  );

  RoundedRectangleBorder rr(double r, {BorderSide side = BorderSide.none}) =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(r), side: side);
  final hairline = BorderSide(color: scheme.outlineVariant);
  OutlineInputBorder field(Color c, [double w = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(Brand.radiusSm),
        borderSide: BorderSide(color: c, width: w),
      );

  return ThemeData(
    useMaterial3: true,
    brightness: b,
    colorScheme: scheme,
    textTheme: text,
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: scheme.surface,
    visualDensity: VisualDensity.adaptivePlatformDensity,
    splashColor: scheme.primary.withOpacity(0.08),
    highlightColor: Colors.transparent,
    hoverColor: scheme.primary.withOpacity(0.05),
    dividerColor: scheme.outlineVariant,
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: SmoothPageTransitions(),
      TargetPlatform.windows: SmoothPageTransitions(),
      TargetPlatform.linux: SmoothPageTransitions(),
      TargetPlatform.macOS: SmoothPageTransitions(),
      TargetPlatform.iOS: SmoothPageTransitions(),
    }),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge?.copyWith(fontSize: 20, color: scheme.onSurface),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 72,
      elevation: 0,
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primaryContainer,
      indicatorShape: const StadiumBorder(),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            size: 24,
            color: s.contains(WidgetState.selected) ? scheme.primary : scheme.onSurfaceVariant,
          )),
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
            fontSize: 12,
            fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
            color: s.contains(WidgetState.selected) ? scheme.primary : scheme.onSurfaceVariant,
          )),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: scheme.surface,
      indicatorColor: scheme.primaryContainer,
      indicatorShape: const StadiumBorder(),
      selectedIconTheme: IconThemeData(color: scheme.primary),
      unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
      selectedLabelTextStyle: TextStyle(color: scheme.primary, fontWeight: FontWeight.w700, fontSize: 14),
      unselectedLabelTextStyle: TextStyle(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w500, fontSize: 14),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      elevation: 3,
      highlightElevation: 6,
      shape: rr(18),
      extendedTextStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: rr(26),
      titleTextStyle: text.titleLarge?.copyWith(color: scheme.onSurface),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: scheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: TextStyle(color: scheme.onInverseSurface, fontWeight: FontWeight.w500),
      actionTextColor: scheme.inversePrimary,
      shape: rr(14),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: scheme.inverseSurface, borderRadius: BorderRadius.circular(8)),
      textStyle: TextStyle(color: scheme.onInverseSurface, fontSize: 12, fontWeight: FontWeight.w500),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 5),
      color: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      shape: rr(Brand.radius, side: hairline),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1, space: 1),
    listTileTheme: ListTileThemeData(
      shape: rr(Brand.radiusSm),
      iconColor: scheme.onSurfaceVariant,
      selectedColor: scheme.primary,
      selectedTileColor: scheme.primaryContainer.withOpacity(0.7),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      titleTextStyle: text.titleSmall?.copyWith(color: scheme.onSurface),
      subtitleTextStyle: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      shape: rr(Brand.radius),
      collapsedShape: rr(Brand.radius),
      iconColor: scheme.primary,
      collapsedIconColor: scheme.onSurfaceVariant,
      textColor: scheme.onSurface,
      collapsedTextColor: scheme.onSurface,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        elevation: 0,
        minimumSize: const Size(64, 48),
        shape: rr(Brand.radiusSm),
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(elevation: 0, shape: rr(Brand.radiusSm), minimumSize: const Size(64, 48)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 48),
        foregroundColor: scheme.onSurface,
        side: BorderSide(color: scheme.outline.withOpacity(0.45)),
        shape: rr(Brand.radiusSm),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: scheme.primary,
        shape: rr(12),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(rr(12)),
        side: WidgetStatePropertyAll(hairline),
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? scheme.primary : Colors.transparent),
        foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? scheme.onPrimary : scheme.onSurface),
        textStyle: const WidgetStatePropertyAll(TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: rr(12, side: hairline),
      side: hairline,
      backgroundColor: scheme.surfaceContainer,
      selectedColor: scheme.primaryContainer,
      labelStyle: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: scheme.onSurface),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: rr(6),
      side: WidgetStateBorderSide.resolveWith((s) => s.contains(WidgetState.selected)
          ? BorderSide(color: scheme.primary, width: 1.5)
          : BorderSide(color: scheme.outline, width: 1.5)),
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? scheme.primary : Colors.transparent),
      checkColor: WidgetStatePropertyAll(scheme.onPrimary),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.primary.withOpacity(0.14),
    ),
    searchBarTheme: SearchBarThemeData(
      elevation: const WidgetStatePropertyAll(0),
      backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainer),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      shape: WidgetStatePropertyAll(rr(Brand.radiusSm, side: hairline)),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)),
      constraints: const BoxConstraints(minHeight: 48),
      hintStyle: WidgetStatePropertyAll(TextStyle(color: scheme.onSurfaceVariant)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainer,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: field(scheme.outlineVariant),
      enabledBorder: field(scheme.outlineVariant),
      focusedBorder: field(scheme.primary, 1.8),
      errorBorder: field(scheme.error),
      focusedErrorBorder: field(scheme.error, 1.8),
      prefixIconColor: scheme.onSurfaceVariant,
      floatingLabelStyle: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600),
    ),
  );
}
