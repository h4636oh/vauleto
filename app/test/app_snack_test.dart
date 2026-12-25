import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/security/native_bridge.dart';
import 'package:vauleto/theme/app_theme.dart';
import 'package:vauleto/theme/palettes.dart';
import 'package:vauleto/widgets/app_snack.dart';
import 'package:vauleto/widgets/document_widgets.dart';
import 'package:vauleto/widgets/leaf_value_widget.dart';

void main() {
  final schemes = <String, ColorScheme>{
    'Vauleto light': AppTheme.scheme(VaultThemes.vauletoId, Brightness.light),
    'Vauleto dark': AppTheme.scheme(VaultThemes.vauletoId, Brightness.dark),
    'Wallpaper light': ColorScheme.fromSeed(seedColor: const Color(0xFF2E7D32)),
    'Wallpaper dark': ColorScheme.fromSeed(seedColor: const Color(0xFF2E7D32), brightness: Brightness.dark),
    for (final f in VaultThemes.families) ...{
      '${f.name} light': f.light.toScheme(),
      '${f.name} dark': f.dark.toScheme(),
    },
  };

  group('toast colours are readable (4.5:1)', () {
    for (final MapEntry(key: name, value: cs) in schemes.entries) {
      test(name, () {
        final t = AppTheme.snackBarTheme(cs);
        final bg = t.backgroundColor!;
        expect(bg, cs.inverseSurface);
        expect(AppTheme.contrast(t.contentTextStyle!.color!, bg), greaterThanOrEqualTo(4.5), reason: 'text');
        expect(AppTheme.contrast(t.actionTextColor!, bg), greaterThanOrEqualTo(4.5), reason: 'action');
        expect(AppTheme.contrast(t.closeIconColor!, bg), greaterThanOrEqualTo(4.5), reason: 'close icon');
        expect(t.behavior, SnackBarBehavior.floating);
      });
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets('a toast icon takes the toast text colour ($brightness)', (tester) async {
      final cs = AppTheme.scheme(VaultThemes.vauletoId, brightness);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: cs, snackBarTheme: AppTheme.snackBarTheme(cs)),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showAppSnack(context, 'Saved', icon: Icons.check_rounded, actionLabel: 'Undo', onAction: () {}),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      final icon = tester.widget<Icon>(find.byIcon(Icons.check_rounded));
      final bg = cs.inverseSurface;
      expect(icon.color, AppTheme.snackColors(cs).text);
      expect(AppTheme.contrast(icon.color!, bg), greaterThanOrEqualTo(4.5));
      expect(find.text('Undo'), findsOneWidget);
    });
  }

  group('copy toast', () {
    const native = MethodChannel('com.h4636oh.vauleto/native');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    setUp(() {
      // The copy itself and its haptic tick.
      messenger.setMockMethodCallHandler(native, (_) async => true);
      messenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    });
    tearDown(() {
      NativeBridge.debugSdkIntOverride = null;
      messenger.setMockMethodCallHandler(native, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    Future<void> pumpLeaf(WidgetTester tester) => tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: LeafValueWidget(label: 'Number', value: '123'),
        ),
      ),
    );

    testWidgets('none on Android 13+, which confirms copies itself', (tester) async {
      NativeBridge.debugSdkIntOverride = 33;
      await pumpLeaf(tester);
      await tester.tap(find.text('123'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('shown on Android 12 and older', (tester) async {
      NativeBridge.debugSdkIntOverride = 31;
      await pumpLeaf(tester);
      await tester.tap(find.text('123'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('Copied Number'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
    });

    testWidgets('copyField follows the same rule', (tester) async {
      const field = DocField('Passport', 'X1');
      for (final (sdk, expected) in [(34, findsNothing), (30, findsOneWidget)]) {
        NativeBridge.debugSdkIntOverride = sdk;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(onPressed: () => copyField(context, field), child: const Text('copy')),
              ),
            ),
          ),
        );
        await tester.tap(find.text('copy'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.textContaining('Copied Passport'), expected, reason: 'API $sdk');
        await tester.pumpAndSettle(const Duration(seconds: 3));
      }
    });
  });
}
