import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/screens/backup_screen.dart';
import 'package:vauleto/screens/lock_settings_screen.dart';
import 'package:vauleto/screens/scan_languages_screen.dart';
import 'package:vauleto/screens/settings_screen.dart';
import 'package:vauleto/screens/theme_screen.dart';
import 'package:vauleto/services/app_settings.dart';
import 'package:vauleto/widgets/settings_tiles.dart';
import 'package:vauleto/widgets/vauleto_wordmark.dart';

Future<void> _pump(WidgetTester tester, Widget home) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  await tester.pumpWidget(ProviderScope(child: MaterialApp(home: home)));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await tester.pumpAndSettle();
}

/// `version:` in pubspec.yaml without the build number: the single source of
/// the version (Android's versionName and the extension's manifest follow it).
String _pubspecVersion() {
  final m = RegExp(r'^version:\s*([0-9.]+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync());
  return m!.group(1)!;
}

void main() {
  testWidgets('Settings: grouped sections with current values', (tester) async {
    // What the platform reports on a build of this pubspec.
    final version = _pubspecVersion();
    PackageInfo.setMockInitialValues(
        appName: 'Vauleto', packageName: 'vauleto', version: version, buildNumber: '1', buildSignature: '');
    // A phone-sized screen, tall enough for the header plus the first groups.
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await _pump(tester, const SettingsScreen());
    for (final h in ['Appearance', 'Security', 'Scanning', 'Your data']) {
      expect(find.widgetWithText(SettingsSectionHeader, h), findsOneWidget);
    }
    expect(find.text('Immediately'), findsOneWidget);
    expect(find.text('Never backed up'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    expect(find.byType(SettingsGroup), findsWidgets);

    // Name and version sit under the app icon; no About row, no footer.
    expect(find.byType(VauletoWordmark), findsOneWidget);
    expect(find.text('Version $version'), findsOneWidget);
    expect(await tester.runAsync(appVersion), version);
    expect(find.widgetWithText(SettingsTile, 'About'), findsNothing);
    expect(find.byType(SettingsFooter), findsNothing);
    expect(find.textContaining('Your documents stay on this phone'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('License'),
      200,
      scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
    );
    expect(find.text('Guide'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Lock after leaving'),
      -200,
      scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
    );

    // Lock after leaving opens a page; the choice applies at once and the
    // row shows it on the way back.
    expect(tester.widget<SettingsTile>(find.widgetWithText(SettingsTile, 'Lock after leaving')).chevron, isTrue);
    await tester.tap(find.text('Lock after leaving'));
    await tester.pumpAndSettle();
    expect(find.byType(LockSettingsScreen), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Lock after leaving'), findsOneWidget);
    expect(find.byType(SettingsRadioTile), findsNWidgets(4));
    expect(find.byType(SettingsFooter), findsOneWidget);
    await tester.tap(find.text('After 1 minute'));
    await tester.pumpAndSettle();
    expect(tester.widget<SettingsRadioTile>(find.widgetWithText(SettingsRadioTile, 'After 1 minute')).selected, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('lock_timeout_seconds'), 60);
    await tester.pageBack();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    expect(find.byType(LockSettingsScreen), findsNothing);
    expect(find.text('After 1 minute'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);

    // Scan languages: Latin always on, others toggle and persist.
    expect(tester.widget<SettingsTile>(find.widgetWithText(SettingsTile, 'Scan languages')).chevron, isTrue);
    await tester.tap(find.text('Scan languages'));
    await tester.pumpAndSettle();
    expect(find.byType(ScanLanguagesScreen), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Scan languages'), findsOneWidget);
    final latin = tester.widget<SettingsCheckboxTile>(find.widgetWithText(SettingsCheckboxTile, 'Latin'));
    expect(latin.value, isTrue);
    expect(latin.onChanged, isNull);
    await tester.tap(find.text('Korean'));
    await tester.pumpAndSettle();
    expect(tester.widget<SettingsCheckboxTile>(find.widgetWithText(SettingsCheckboxTile, 'Korean')).value, isTrue);
    expect(prefs.getStringList('scan_scripts'), contains('korean'));
    expect(await AppSettings.getScanScripts(), contains('korean'));
    await tester.pageBack();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Korean'), findsOneWidget);
  });

  testWidgets('Theme page switches the mode', (tester) async {
    await _pump(tester, const ThemeScreen());
    final dark = find.widgetWithText(SettingsRadioTile, 'Dark');
    expect(tester.widget<SettingsRadioTile>(dark).selected, isFalse);
    await tester.tap(dark);
    await tester.pumpAndSettle();
    expect(tester.widget<SettingsRadioTile>(dark).selected, isTrue);
  });

  testWidgets('Restore from a backup: only the restore part', (tester) async {
    await _pump(tester, const BackupScreen(restoreOnly: true));
    expect(find.text('Restore from a backup'), findsOneWidget);
    expect(find.text('Create backup'), findsNothing);
    expect(find.widgetWithText(SettingsMainSwitch, 'Use automatic backups'), findsNothing);
    expect(find.text('Choose backup file'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Restore'), findsOneWidget);
    // Let the file picker's grace timer (it opened on its own) run out.
    await tester.pump(const Duration(minutes: 4));
  });

  testWidgets('Backup and restore: one page, no tabs', (tester) async {
    await _pump(tester, const BackupScreen());
    expect(find.byType(TabBar), findsNothing);
    expect(find.widgetWithText(SettingsSectionHeader, 'Back up now'), findsOneWidget);
    expect(find.text('Create backup'), findsOneWidget);
    expect(find.widgetWithText(SettingsMainSwitch, 'Use automatic backups'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Choose backup file'),
      200,
      scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
    );
    expect(find.widgetWithText(SettingsSectionHeader, 'Restore'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Restore'), findsOneWidget);
  });

  test('relativeBackupDate', () {
    final now = DateTime(2026, 5, 20, 12);
    expect(relativeBackupDate(DateTime(2026, 5, 20, 1), now), 'today');
    expect(relativeBackupDate(DateTime(2026, 5, 19), now), 'yesterday');
    expect(relativeBackupDate(DateTime(2026, 5, 10), now), '10 days ago');
  });

  group('row insets', () {
    // Page margin (16) + row inset inside the card (16).
    const inner = 32.0;

    Future<void> pumpGroup(WidgetTester tester, List<Widget> rows) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [SettingsGroup(children: rows)]))));
    }

    testWidgets('a row without an icon starts its text at the group inset', (tester) async {
      await pumpGroup(tester, [
        SettingsTile(title: 'Plain', subtitle: 'No icon', onTap: () {}),
        SettingsTile(icon: Icons.lock, title: 'With icon', onTap: () {}),
      ]);
      expect(tester.getTopLeft(find.text('Plain')).dx, inner);
      expect(tester.getTopLeft(find.text('No icon')).dx, inner);
      // An icon row puts the icon at the inset and the text after it.
      expect(tester.getTopLeft(find.byIcon(Icons.lock)).dx, inner);
      expect(tester.getTopLeft(find.text('With icon')).dx, inner + 28 + 16);
    });

    testWidgets('radio rows: the mark at the inset, the text right after it', (tester) async {
      await pumpGroup(tester, [
        for (final t in ['Immediately', '1 minute'])
          SettingsRadioTile(title: t, selected: t == 'Immediately', onTap: () {}),
      ]);
      final mark = find.byIcon(Icons.radio_button_checked_rounded);
      expect(tester.getTopLeft(mark).dx, inner);
      expect(tester.getTopRight(mark).dx, inner + 24);
      expect(tester.getTopLeft(find.text('Immediately')).dx, inner + 24 + 16);
      expect(tester.getTopLeft(find.text('1 minute')).dx, inner + 24 + 16);
    });

    testWidgets('checkbox rows: the box at the start, the text right after it', (tester) async {
      var on = false;
      await pumpGroup(tester, [
        SettingsCheckboxTile(title: 'Korean', value: on, onChanged: (v) => on = v),
      ]);
      final box = find.byType(Checkbox);
      expect(tester.getTopLeft(box).dx, inner);
      expect(tester.getSize(box).width, 24);
      expect(tester.getTopLeft(find.text('Korean')).dx, inner + 24 + 16);
      await tester.tap(find.text('Korean'));
      expect(on, isTrue);
    });

    testWidgets('no settings page leaves an empty leading gap', (tester) async {
      for (final page in const [LockSettingsScreen(), ScanLanguagesScreen(), ThemeScreen()]) {
        await _pump(tester, page);
        for (final tile in tester.widgetList<ListTile>(find.byType(ListTile))) {
          final leading = tile.leading;
          if (leading is SizedBox) expect(leading.child, isNotNull, reason: 'empty leading slot on ${page.runtimeType}');
        }
      }
    });
  });
}
