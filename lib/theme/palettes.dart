import 'package:flutter/material.dart';

/// The handful of colours a community theme defines; turned into a full
/// Material 3 [ColorScheme] by [VaultPalette.toScheme].
class VaultPalette {
  final Brightness brightness;
  final Color background;
  final Color dim; // darker/deeper than the background (crust/mantle)
  final Color card; // the raised layer cards sit on
  final Color high;
  final Color highest;
  final Color text;
  final Color muted;
  final Color outline;
  final Color primary;
  final Color secondary;
  final Color tertiary;
  final Color error;

  const VaultPalette({
    required this.brightness,
    required this.background,
    required this.dim,
    required this.card,
    required this.high,
    required this.highest,
    required this.text,
    required this.muted,
    required this.outline,
    required this.primary,
    required this.secondary,
    required this.tertiary,
    required this.error,
  });

  bool get _dark => brightness == Brightness.dark;

  /// Near-black or white, whichever reads better on [c].
  Color _on(Color c) {
    const dark = Color(0xFF111111);
    final l = c.computeLuminance();
    final onDark = (l + 0.05) / (dark.computeLuminance() + 0.05);
    final onWhite = 1.05 / (l + 0.05);
    return onDark >= onWhite ? dark : Colors.white;
  }

  Color _container(Color c) => Color.alphaBlend(c.withValues(alpha: _dark ? 0.24 : 0.16), background);

  Color _onContainer(Color c) => _dark ? Color.lerp(c, Colors.white, 0.25)! : Color.lerp(c, Colors.black, 0.35)!;

  ColorScheme toScheme() {
    return ColorScheme(
      brightness: brightness,
      primary: primary,
      onPrimary: _on(primary),
      primaryContainer: _container(primary),
      onPrimaryContainer: _onContainer(primary),
      secondary: secondary,
      onSecondary: _on(secondary),
      secondaryContainer: _container(secondary),
      onSecondaryContainer: _onContainer(secondary),
      tertiary: tertiary,
      onTertiary: _on(tertiary),
      tertiaryContainer: _container(tertiary),
      onTertiaryContainer: _onContainer(tertiary),
      error: error,
      onError: _on(error),
      errorContainer: _container(error),
      onErrorContainer: _onContainer(error),
      surface: background,
      onSurface: text,
      onSurfaceVariant: muted,
      surfaceDim: dim,
      surfaceBright: Color.lerp(background, highest, 0.6),
      surfaceContainerLowest: _dark ? dim : Color.lerp(background, Colors.white, 0.5),
      surfaceContainerLow: Color.lerp(background, card, 0.5),
      surfaceContainer: card,
      surfaceContainerHigh: high,
      surfaceContainerHighest: highest,
      outline: outline,
      outlineVariant: Color.lerp(highest, outline, 0.35),
      inverseSurface: text,
      onInverseSurface: background,
      // Accent on the inverse surface (snackbar actions): a light primary
      // on the dark inverse of a light theme, a deep one in dark themes.
      inversePrimary: _dark ? Color.lerp(primary, Colors.black, 0.45)! : Color.lerp(primary, Colors.white, 0.45)!,
      shadow: Colors.black,
      scrim: Colors.black,
      surfaceTint: Colors.transparent,
    );
  }
}

/// A theme family: one palette per brightness (dark-only themes reuse it).
class VaultThemeFamily {
  final String id;
  final String name;
  final VaultPalette light;
  final VaultPalette dark;
  const VaultThemeFamily(this.id, this.name, {required this.light, required this.dark});
}

const _l = Brightness.light;
const _d = Brightness.dark;

/// Popular editor/terminal themes, using each project's published colours.
class VaultThemes {
  static const dynamicId = 'dynamic';
  static const vauletoId = 'vauleto';

  static const families = <VaultThemeFamily>[
    VaultThemeFamily(
      'catppuccin',
      'Catppuccin',
      light: VaultPalette(
        brightness: _l,
        background: Color(0xFFEFF1F5), dim: Color(0xFFDCE0E8), card: Color(0xFFE6E9EF),
        high: Color(0xFFDCE0E8), highest: Color(0xFFCCD0DA),
        text: Color(0xFF4C4F69), muted: Color(0xFF6C6F85), outline: Color(0xFF9CA0B0),
        primary: Color(0xFF8839EF), secondary: Color(0xFF1E66F5), tertiary: Color(0xFF179299),
        error: Color(0xFFD20F39),
      ),
      dark: VaultPalette(
        brightness: _d,
        background: Color(0xFF1E1E2E), dim: Color(0xFF11111B), card: Color(0xFF313244),
        high: Color(0xFF45475A), highest: Color(0xFF585B70),
        text: Color(0xFFCDD6F4), muted: Color(0xFFA6ADC8), outline: Color(0xFF6C7086),
        primary: Color(0xFFCBA6F7), secondary: Color(0xFF89B4FA), tertiary: Color(0xFF94E2D5),
        error: Color(0xFFF38BA8),
      ),
    ),
    VaultThemeFamily(
      'dracula',
      'Dracula',
      light: VaultPalette(
        // Alucard, Dracula's official light variant.
        brightness: _l,
        background: Color(0xFFFFFBEB), dim: Color(0xFFEFEDDC), card: Color(0xFFF5F2DE),
        high: Color(0xFFE9E6D4), highest: Color(0xFFDEDCCF),
        text: Color(0xFF1F1F1F), muted: Color(0xFF635D97), outline: Color(0xFF9D99C0),
        primary: Color(0xFF644AC9), secondary: Color(0xFFA3144D), tertiary: Color(0xFF036A96),
        error: Color(0xFFCB3A2A),
      ),
      dark: VaultPalette(
        brightness: _d,
        background: Color(0xFF282A36), dim: Color(0xFF191A21), card: Color(0xFF343746),
        high: Color(0xFF44475A), highest: Color(0xFF515469),
        text: Color(0xFFF8F8F2), muted: Color(0xFFBFBFD0), outline: Color(0xFF6272A4),
        primary: Color(0xFFBD93F9), secondary: Color(0xFFFF79C6), tertiary: Color(0xFF8BE9FD),
        error: Color(0xFFFF5555),
      ),
    ),
    VaultThemeFamily(
      'gruvbox',
      'Gruvbox',
      light: VaultPalette(
        brightness: _l,
        background: Color(0xFFFBF1C7), dim: Color(0xFFEBDBB2), card: Color(0xFFF2E5BC),
        high: Color(0xFFEBDBB2), highest: Color(0xFFD5C4A1),
        text: Color(0xFF3C3836), muted: Color(0xFF7C6F64), outline: Color(0xFFBDAE93),
        primary: Color(0xFFAF3A03), secondary: Color(0xFF076678), tertiary: Color(0xFF427B58),
        error: Color(0xFF9D0006),
      ),
      dark: VaultPalette(
        brightness: _d,
        background: Color(0xFF282828), dim: Color(0xFF1D2021), card: Color(0xFF3C3836),
        high: Color(0xFF504945), highest: Color(0xFF665C54),
        text: Color(0xFFEBDBB2), muted: Color(0xFFA89984), outline: Color(0xFF7C6F64),
        primary: Color(0xFFFE8019), secondary: Color(0xFF83A598), tertiary: Color(0xFF8EC07C),
        error: Color(0xFFFB4934),
      ),
    ),
    VaultThemeFamily(
      'nord',
      'Nord',
      light: VaultPalette(
        brightness: _l,
        background: Color(0xFFECEFF4), dim: Color(0xFFD8DEE9), card: Color(0xFFE5E9F0),
        high: Color(0xFFD8DEE9), highest: Color(0xFFCBD2DE),
        text: Color(0xFF2E3440), muted: Color(0xFF4C566A), outline: Color(0xFF9AA3B5),
        primary: Color(0xFF5E81AC), secondary: Color(0xFF81A1C1), tertiary: Color(0xFF8FBCBB),
        error: Color(0xFFBF616A),
      ),
      dark: VaultPalette(
        brightness: _d,
        background: Color(0xFF2E3440), dim: Color(0xFF242933), card: Color(0xFF3B4252),
        high: Color(0xFF434C5E), highest: Color(0xFF4C566A),
        text: Color(0xFFECEFF4), muted: Color(0xFFD8DEE9), outline: Color(0xFF616E88),
        primary: Color(0xFF88C0D0), secondary: Color(0xFF81A1C1), tertiary: Color(0xFFA3BE8C),
        error: Color(0xFFBF616A),
      ),
    ),
    VaultThemeFamily(
      'tokyonight',
      'Tokyo Night',
      light: VaultPalette(
        brightness: _l,
        background: Color(0xFFE1E2E7), dim: Color(0xFFD0D5E3), card: Color(0xFFECEDF1),
        high: Color(0xFFC4C8DA), highest: Color(0xFFB7BCD1),
        text: Color(0xFF3760BF), muted: Color(0xFF6172B0), outline: Color(0xFF848CB5),
        primary: Color(0xFF2E7DE9), secondary: Color(0xFF9854F1), tertiary: Color(0xFF007197),
        error: Color(0xFFF52A65),
      ),
      dark: VaultPalette(
        brightness: _d,
        background: Color(0xFF1A1B26), dim: Color(0xFF16161E), card: Color(0xFF24283B),
        high: Color(0xFF292E42), highest: Color(0xFF3B4261),
        text: Color(0xFFC0CAF5), muted: Color(0xFFA9B1D6), outline: Color(0xFF565F89),
        primary: Color(0xFF7AA2F7), secondary: Color(0xFFBB9AF7), tertiary: Color(0xFF7DCFFF),
        error: Color(0xFFF7768E),
      ),
    ),
    VaultThemeFamily(
      'rosepine',
      'Rosé Pine',
      light: VaultPalette(
        brightness: _l,
        background: Color(0xFFFAF4ED), dim: Color(0xFFF2E9E1), card: Color(0xFFFFFAF3),
        high: Color(0xFFF2E9E1), highest: Color(0xFFDFDAD9),
        text: Color(0xFF575279), muted: Color(0xFF797593), outline: Color(0xFF9893A5),
        primary: Color(0xFFD7827E), secondary: Color(0xFF286983), tertiary: Color(0xFF907AA9),
        error: Color(0xFFB4637A),
      ),
      dark: VaultPalette(
        brightness: _d,
        background: Color(0xFF191724), dim: Color(0xFF12101A), card: Color(0xFF1F1D2E),
        high: Color(0xFF26233A), highest: Color(0xFF403D52),
        text: Color(0xFFE0DEF4), muted: Color(0xFF908CAA), outline: Color(0xFF6E6A86),
        primary: Color(0xFFEBBCBA), secondary: Color(0xFF9CCFD8), tertiary: Color(0xFFC4A7E7),
        error: Color(0xFFEB6F92),
      ),
    ),
    VaultThemeFamily(
      'solarized',
      'Solarized',
      light: VaultPalette(
        brightness: _l,
        background: Color(0xFFFDF6E3), dim: Color(0xFFEEE8D5), card: Color(0xFFF5EFDC),
        high: Color(0xFFEEE8D5), highest: Color(0xFFE2DBC5),
        text: Color(0xFF586E75), muted: Color(0xFF657B83), outline: Color(0xFF93A1A1),
        primary: Color(0xFF268BD2), secondary: Color(0xFF6C71C4), tertiary: Color(0xFF2AA198),
        error: Color(0xFFDC322F),
      ),
      dark: VaultPalette(
        brightness: _d,
        background: Color(0xFF002B36), dim: Color(0xFF00212B), card: Color(0xFF073642),
        high: Color(0xFF0D3F4C), highest: Color(0xFF194B58),
        text: Color(0xFF93A1A1), muted: Color(0xFF839496), outline: Color(0xFF586E75),
        primary: Color(0xFF268BD2), secondary: Color(0xFF6C71C4), tertiary: Color(0xFF2AA198),
        error: Color(0xFFDC322F),
      ),
    ),
    VaultThemeFamily(
      'everforest',
      'Everforest',
      light: VaultPalette(
        brightness: _l,
        background: Color(0xFFFDF6E3), dim: Color(0xFFEFEBD4), card: Color(0xFFF4F0D9),
        high: Color(0xFFEFEBD4), highest: Color(0xFFE6E2CC),
        text: Color(0xFF5C6A72), muted: Color(0xFF829181), outline: Color(0xFFA6B0A0),
        primary: Color(0xFF8DA101), secondary: Color(0xFF3A94C5), tertiary: Color(0xFF35A77C),
        error: Color(0xFFF85552),
      ),
      dark: VaultPalette(
        brightness: _d,
        background: Color(0xFF2D353B), dim: Color(0xFF232A2E), card: Color(0xFF343F44),
        high: Color(0xFF3D484D), highest: Color(0xFF475258),
        text: Color(0xFFD3C6AA), muted: Color(0xFF9DA9A0), outline: Color(0xFF859289),
        primary: Color(0xFFA7C080), secondary: Color(0xFF7FBBB3), tertiary: Color(0xFF83C092),
        error: Color(0xFFE67E80),
      ),
    ),
  ];

  static VaultThemeFamily? byId(String id) => families.where((f) => f.id == id).firstOrNull;
}
