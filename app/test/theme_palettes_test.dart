import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/theme/app_theme.dart';
import 'package:vauleto/theme/palettes.dart';
import 'package:vauleto/theme/theme_controller.dart';

double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  final schemes = <String, ColorScheme>{
    for (final f in VaultThemes.families) ...{
      '${f.name} light': f.light.toScheme(),
      '${f.name} dark': f.dark.toScheme(),
    },
  };

  test('every family has a light and a dark palette of the right brightness', () {
    for (final f in VaultThemes.families) {
      expect(f.light.brightness, Brightness.light, reason: f.name);
      expect(f.dark.brightness, Brightness.dark, reason: f.name);
    }
  });

  test('ids are unique and offered in the picker after Dynamic and Vauleto', () {
    final ids = themeChoices().map((c) => c.$1).toList();
    expect(ids.toSet().length, ids.length);
    expect(ids.take(2), [VaultThemes.dynamicId, VaultThemes.vauletoId]);
  });

  for (final MapEntry(key: name, value: cs) in schemes.entries) {
    group(name, () {
      test('body text is readable on the background and on cards (4.5:1)', () {
        expect(contrast(cs.onSurface, cs.surface), greaterThanOrEqualTo(4.5));
        expect(contrast(cs.onSurface, cs.surfaceContainer), greaterThanOrEqualTo(4.5));
      });

      test('secondary text and accents stand out (3:1)', () {
        expect(contrast(cs.onSurfaceVariant, cs.surface), greaterThanOrEqualTo(3));
        expect(contrast(cs.onPrimary, cs.primary), greaterThanOrEqualTo(3));
        expect(contrast(cs.onPrimaryContainer, cs.primaryContainer), greaterThanOrEqualTo(3));
        expect(contrast(cs.onErrorContainer, cs.errorContainer), greaterThanOrEqualTo(3));
      });

      test('cards sit on a layer distinct from the background', () {
        expect(cs.surfaceContainer, isNot(cs.surface));
      });
    });
  }

  test('Dynamic falls back to coral without wallpaper colours', () {
    AppTheme.dynamicLight = null;
    final cs = AppTheme.scheme(VaultThemes.dynamicId, Brightness.light);
    expect(cs.primary, ColorScheme.fromSeed(seedColor: AppTheme.coral).primary);
  });

  test('an unknown id falls back instead of failing', () {
    expect(() => AppTheme.scheme('nope', Brightness.dark), returnsNormally);
  });
}
