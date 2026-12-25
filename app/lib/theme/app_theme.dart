import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'expressive_shapes.dart';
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

  /// WCAG contrast ratio between two opaque colours (1–21).
  static double contrast(Color a, Color b) {
    final la = a.computeLuminance(), lb = b.computeLuminance();
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  /// [fg], nudged toward black or white until it reads on [bg] at [ratio].
  static Color readableOn(Color fg, Color bg, {double ratio = 4.5}) {
    if (contrast(fg, bg) >= ratio) return fg;
    final toward = bg.computeLuminance() > 0.18 ? Colors.black : Colors.white;
    for (var t = 0.1; t < 1; t += 0.1) {
      final c = Color.lerp(fg, toward, t)!;
      if (contrast(c, bg) >= ratio) return c;
    }
    return toward;
  }

  /// Snackbar colours: the inverse surface, its text and icons, and an
  /// accent for actions, each at least 4.5:1 on the background.
  static ({Color background, Color text, Color action}) snackColors(ColorScheme cs) {
    final background = cs.inverseSurface;
    return (
      background: background,
      text: readableOn(cs.onInverseSurface, background),
      action: readableOn(cs.inversePrimary, background),
    );
  }

  static ThemeData build(ColorScheme colorScheme) {
    final base = _build(colorScheme);
    return base.copyWith(snackBarTheme: snackBarTheme(colorScheme, base.textTheme.bodyMedium));
  }

  /// Toasts: floating, inverse surface, readable text and icons, accent
  /// action; the same in every theme (see lib/widgets/app_snack.dart).
  static SnackBarThemeData snackBarTheme(ColorScheme colorScheme, [TextStyle? body]) {
    final snack = snackColors(colorScheme);
    return SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: snack.background,
      contentTextStyle: (body ?? const TextStyle(fontSize: 14)).copyWith(
        color: snack.text,
        fontWeight: FontWeight.w500,
        height: 1.35,
      ),
      actionTextColor: snack.action,
      disabledActionTextColor: snack.text.withValues(alpha: 0.38),
      closeIconColor: snack.text,
      elevation: 3,
      insetPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    );
  }

  static ThemeData _build(ColorScheme colorScheme) {
    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      brightness: colorScheme.brightness,
      scaffoldBackgroundColor: colorScheme.surface,
      fontFamily: 'Outfit', // bundled in assets/fonts (no runtime download)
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
      // Material 3 Expressive: held, a pill squares off a little.
      filledButtonTheme: FilledButtonThemeData(style: _pill),
      outlinedButtonTheme: OutlinedButtonThemeData(style: _pill),
      elevatedButtonTheme: ElevatedButtonThemeData(style: _pill),
      textButtonTheme: TextButtonThemeData(style: ButtonStyle(shape: pressMorph(pressedRadius: 10))),
      segmentedButtonTheme: const SegmentedButtonThemeData(style: ButtonStyle(shape: WidgetStatePropertyAll(StadiumBorder()))),
    );
  }

  static final ButtonStyle _pill = ButtonStyle(
    shape: pressMorph(),
    minimumSize: const WidgetStatePropertyAll(Size(64, 48)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 20)),
  );
}
