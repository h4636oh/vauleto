import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'palettes.dart';

class AppTheme {
  static const coral = Color(0xFFFA6E5A);

  static const _transitions = PageTransitionsTheme(
    builders: {
      TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
    },
  );

  /// The phone's wallpaper schemes, remembered for theme previews.
  static ColorScheme? dynamicLight, dynamicDark;

  /// The colour scheme for [themeId]: wallpaper colours for 'dynamic' (coral
  /// when the phone has none), coral for 'vauleto', otherwise a palette.
  static ColorScheme scheme(String themeId, Brightness brightness, [ColorScheme? dynamicScheme]) {
    dynamicScheme ??= brightness == Brightness.dark ? dynamicDark : dynamicLight;
    final family = VaultThemes.byId(themeId);
    if (family != null) {
      return (brightness == Brightness.dark ? family.dark : family.light).toScheme();
    }
    if (themeId == VaultThemes.dynamicId && dynamicScheme != null) {
      // Harmonize: dynamic_color gives a partial scheme; fill the surface
      // container tones from its seed so cards stand above the background.
      return ColorScheme.fromSeed(seedColor: dynamicScheme.primary, brightness: brightness);
    }
    return ColorScheme.fromSeed(seedColor: coral, brightness: brightness);
  }

  static ThemeData build(ColorScheme colorScheme) {
    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      brightness: colorScheme.brightness,
      scaffoldBackgroundColor: colorScheme.surface,
      fontFamily: GoogleFonts.outfit().fontFamily,
      pageTransitionsTheme: _transitions,
      cardTheme: CardThemeData(
        elevation: 0,
        color: colorScheme.surfaceContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surfaceContainerHighest,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
      ),
      // Every button is a pill, so buttons look the same on every screen.
      filledButtonTheme: const FilledButtonThemeData(style: _pill),
      outlinedButtonTheme: const OutlinedButtonThemeData(style: _pill),
      elevatedButtonTheme: const ElevatedButtonThemeData(style: _pill),
      textButtonTheme: const TextButtonThemeData(style: ButtonStyle(shape: WidgetStatePropertyAll(StadiumBorder()))),
      segmentedButtonTheme: const SegmentedButtonThemeData(style: ButtonStyle(shape: WidgetStatePropertyAll(StadiumBorder()))),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  static const ButtonStyle _pill = ButtonStyle(
    shape: WidgetStatePropertyAll(StadiumBorder()),
    minimumSize: WidgetStatePropertyAll(Size(64, 48)),
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 20)),
  );
}
