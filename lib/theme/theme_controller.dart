import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/app_settings.dart';
import 'palettes.dart';

class ThemeSettings {
  final String themeId;
  final ThemeMode mode;
  const ThemeSettings({this.themeId = VaultThemes.dynamicId, this.mode = ThemeMode.system});
}

class ThemeController extends StateNotifier<ThemeSettings> {
  ThemeController() : super(const ThemeSettings()) {
    _load();
  }

  Future<void> _load() async {
    final id = await AppSettings.getThemeId();
    final mode = await AppSettings.getThemeMode();
    state = ThemeSettings(themeId: id, mode: _parse(mode));
  }

  static ThemeMode _parse(String s) =>
      ThemeMode.values.firstWhere((m) => m.name == s, orElse: () => ThemeMode.system);

  Future<void> setTheme(String id) async {
    state = ThemeSettings(themeId: id, mode: state.mode);
    await AppSettings.setThemeId(id);
  }

  Future<void> setMode(ThemeMode mode) async {
    state = ThemeSettings(themeId: state.themeId, mode: mode);
    await AppSettings.setThemeMode(mode.name);
  }
}

final themeProvider = StateNotifierProvider<ThemeController, ThemeSettings>((ref) => ThemeController());

/// Display names, in picker order.
List<(String id, String name)> themeChoices() => [
      (VaultThemes.dynamicId, 'Dynamic'),
      (VaultThemes.vauletoId, 'Vauleto'),
      for (final f in VaultThemes.families) (f.id, f.name),
    ];
