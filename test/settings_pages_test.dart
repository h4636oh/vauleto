import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/screens/backup_screen.dart';
import 'package:vauleto/screens/settings_screen.dart';
import 'package:vauleto/screens/theme_screen.dart';
import 'package:vauleto/widgets/settings_tiles.dart';

Future<void> _pump(WidgetTester tester, Widget home) async {
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});
  await tester.pumpWidget(ProviderScope(child: MaterialApp(home: home)));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Settings: grouped sections with current values', (tester) async {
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
    final name = tester.widget<Text>(find.text('Vauleto'));
    expect(name.style?.fontFamily, vauletoWordmarkFont);
    expect(find.text('Version $appVersion'), findsOneWidget);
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

    await tester.tap(find.text('Lock after leaving'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsRadioTile), findsNWidgets(4));
    await tester.tap(find.text('After 1 minute'));
    await tester.pumpAndSettle();
    expect(find.text('After 1 minute'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('lock_timeout_seconds'), 60);
  });

  testWidgets('Theme page switches the mode', (tester) async {
    await _pump(tester, const ThemeScreen());
    final dark = find.widgetWithText(SettingsRadioTile, 'Dark');
    expect(tester.widget<SettingsRadioTile>(dark).selected, isFalse);
    await tester.tap(dark);
    await tester.pumpAndSettle();
    expect(tester.widget<SettingsRadioTile>(dark).selected, isTrue);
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
}
