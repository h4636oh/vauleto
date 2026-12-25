import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:vauleto/screens/error_log_screen.dart';
import 'package:vauleto/services/error_log.dart';
import 'package:vauleto/widgets/settings_tiles.dart';

/// Lets real file reads and writes started from the widget finish.
Future<void> _settleFiles(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

void main() {
  late Directory dir;
  late Directory shareDir;

  setUp(() {
    ErrorLog.debugReset();
    dir = Directory.systemTemp.createTempSync('error_log_test');
    shareDir = Directory('${dir.path}/share')..createSync();
    ErrorLog.debugDirectory = () async => dir;
    ErrorLog.debugShareDirectory = () async => shareDir;
    ErrorLog.debugDeviceInfo = (android: '15 (API 35)', model: 'Google Pixel 8');
    PackageInfo.setMockInitialValues(
      appName: 'Vauleto',
      packageName: 'vauleto',
      version: '0.1.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  tearDown(() {
    ErrorLog.debugReset();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('sanitizeMessage', () {
    String s(String raw) => ErrorLog.sanitizeMessage(raw);

    test('long digit runs become ••••, short numbers stay', () {
      expect(s('card 4111 1111 1111 1111 failed'), 'card •••• failed');
      expect(s('passport K1234567'), 'passport K••••');
      expect(s('phone +91 98765-43210'), 'phone +••••');
      expect(s('index 3 out of range 0..12'), 'index 3 out of range 0..12');
    });

    test('quoted text is removed, apostrophes in words are not', () {
      expect(s('Bad name: "Anna Smith passport"'), 'Bad name: "…"');
      expect(s("No element 'Driving licence' here"), "No element '…' here");
      expect(s("Can't read the value"), "Can't read the value");
      expect(s('Unterminated "secret text'), 'Unterminated "…"');
      expect(s('Smart “quoted” text'), 'Smart “…” text');
    });

    test('emails, paths and URIs are replaced', () {
      expect(s('send to anna.smith+x@example.co.uk now'), 'send to [email] now');
      expect(
        s('Cannot open /data/user/0/com.h4636oh.vauleto/cache/share/Passport.pdf: denied'),
        'Cannot open [path] denied',
      );
      expect(s('FileSystemException: /storage/emulated/0/Download/x.jpg'), 'FileSystemException: [path]');
      expect(s('uri content://media/external/images/12 gone'), 'uri [path] gone');
      expect(s('url file:///data/data/x/files/a.txt'), 'url [path]');
    });

    test('encoded blobs and hex keys are replaced', () {
      expect(s('payload aGVsbG8gd29ybGQgdGhpcyBpcyBzZWNyZXQ= bad'), 'payload [data] bad');
      expect(s('key deadbeefcafe0123456789ab'), 'key [data]');
      expect(s('img data:image/png;base64,iVBORw0KGgo='), 'img [data]');
      // Long words and type names are not blobs.
      expect(s('MissingPluginExceptionHandlerFactory failed'), 'MissingPluginExceptionHandlerFactory failed');
    });

    test('messages are cut to the maximum length', () {
      final out = s('x' * 1000);
      expect(out.length, ErrorLog.maxMessageChars);
      expect(out.endsWith('…'), isTrue);
    });

    test('describe leaves out a FormatException source and PlatformException details', () {
      const f = FormatException('Unexpected character', '{"name": "Anna", "id": 1234}', 9);
      expect(ErrorLog.describe(f), 'Unexpected character (at offset 9)');
      expect(ErrorLog.describe(f), isNot(contains('Anna')));
      final p = PlatformException(code: 'io', message: 'failed', details: 'Anna Smith');
      expect(ErrorLog.describe(p), 'io: failed');
      expect(ErrorLog.describe(StateError('Bad')), 'Bad state: Bad');
    });

    test('stack traces keep line numbers but lose paths', () {
      final out = ErrorLog.sanitizeStack(
        '#0      main (package:vauleto/main.dart:1234:5)\n'
        '#1      open (file:///data/user/0/com.h4636oh.vauleto/files/doc.dart:12:3)\n',
      );
      expect(out, contains('main.dart:1234:5'));
      expect(out, contains('[path]'));
      expect(out, isNot(contains('doc.dart')));
      final long = ErrorLog.sanitizeStack(List.generate(100, (i) => '#$i frame').join('\n'));
      expect(long.split('\n').length, ErrorLog.maxStackLines + 1);
    });
  });

  test('records to the file, folds repeats, keeps at most maxEntries', () async {
    await ErrorLog.record(StateError('first 12345'), StackTrace.current, context: 'Create backup');
    var list = await ErrorLog.entries();
    expect(list, hasLength(1));
    expect(list.single.type, 'StateError');
    expect(list.single.message, 'Bad state: first ••••');
    expect(list.single.context, 'Create backup');
    expect(list.single.version, '0.1.0 (1)');

    final stack = StackTrace.current;
    await ErrorLog.record(StateError('same'), stack);
    await ErrorLog.record(StateError('same'), stack);
    list = await ErrorLog.entries();
    expect(list, hasLength(2));
    expect(list.first.count, 2);

    for (var i = 0; i < ErrorLog.maxEntries + 20; i++) {
      await ErrorLog.record(ArgumentError('n$i'), null);
    }
    list = await ErrorLog.entries();
    expect(list, hasLength(ErrorLog.maxEntries));
    expect(list.first.message, contains('n${ErrorLog.maxEntries + 19}'));

    // Stored, and read back after a restart.
    final file = File('${dir.path}/${ErrorLog.fileName}');
    expect(file.existsSync(), isTrue);
    expect(file.lengthSync(), lessThanOrEqualTo(ErrorLog.maxBytes));
    ErrorLog.debugReset();
    ErrorLog.debugDirectory = () async => dir;
    expect(await ErrorLog.entries(), hasLength(ErrorLog.maxEntries));
  });

  test('the file stays under maxBytes', () async {
    for (var i = 0; i < ErrorLog.maxEntries; i++) {
      // Distinct, long stacks: about 6 KB each.
      final stack = StackTrace.fromString(List.generate(40, (j) => '#$j frame$i ${'f' * 140}').join('\n'));
      await ErrorLog.record(StateError('e$i'), stack);
    }
    final file = File('${dir.path}/${ErrorLog.fileName}');
    expect(file.lengthSync(), lessThanOrEqualTo(ErrorLog.maxBytes));
    final list = await ErrorLog.entries();
    expect(list.length, lessThan(ErrorLog.maxEntries));
    expect(list.first.message, contains('e${ErrorLog.maxEntries - 1}'));
  });

  test('Android crashes are cleaned and folded in at start, then deleted', () async {
    final native = File('${dir.path}/${ErrorLog.nativeFileName}');
    native.writeAsStringSync(
      '${jsonEncode({
        'time': DateTime(2026, 12, 24).millisecondsSinceEpoch,
        'type': 'java.lang.IllegalStateException',
        'message': 'Bad card 4111111111111111 for anna@example.com',
        'stack': 'at com.h4636oh.vauleto.MainActivity.onCreate(MainActivity.kt:44)\n',
        'version': '0.1.0',
      })}\n',
    );
    final list = await ErrorLog.entries();
    expect(list, hasLength(1));
    expect(list.single.source, ErrorSource.native);
    expect(list.single.type, 'java.lang.IllegalStateException');
    expect(list.single.message, 'Bad card •••• for [email]');
    expect(list.single.stack, contains('MainActivity.kt:44'));
    expect(native.existsSync(), isFalse);
  });

  test('install records FlutterError.onError and chains the old handler', () async {
    final oldFlutter = FlutterError.onError;
    final oldPlatform = PlatformDispatcher.instance.onError;
    final passedOn = <FlutterErrorDetails>[];
    FlutterError.onError = passedOn.add;
    try {
      ErrorLog.install(isolateListener: false);
      FlutterError.onError!(
        FlutterErrorDetails(
          exception: FlutterError('A RenderFlex overflowed by 42 pixels.\nText("Anna Smith")'),
          stack: StackTrace.current,
          library: 'rendering library',
          context: ErrorDescription('during layout'),
        ),
      );
      expect(passedOn, hasLength(1));
      final list = await ErrorLog.entries();
      expect(list, hasLength(1));
      expect(list.single.source, ErrorSource.flutter);
      expect(list.single.type, 'FlutterError');
      expect(list.single.message, 'A RenderFlex overflowed by 42 pixels.');
      expect(list.single.context, 'during layout · rendering library');

      PlatformDispatcher.instance.onError!(StateError('async'), StackTrace.current);
      await Future<void>.delayed(Duration.zero);
      final after = await ErrorLog.entries();
      expect(after.first.source, ErrorSource.async);
    } finally {
      FlutterError.onError = oldFlutter;
      PlatformDispatcher.instance.onError = oldPlatform;
      ErrorLog.debugUninstall();
    }
  });

  test('summary', () {
    final now = DateTime(2026, 12, 25, 12);
    expect(ErrorLog.summaryOf(const [], now), 'No errors');
    ErrorLogEntry e(DateTime t, {int n = 1}) =>
        ErrorLogEntry(time: t, source: ErrorSource.caught, type: 'E', message: '', stack: '', count: n);
    expect(ErrorLog.summaryOf([e(DateTime(2026, 12, 25, 9), n: 2), e(DateTime(2026, 12, 1))], now),
        '3 errors · last today');
    expect(ErrorLog.summaryOf([e(DateTime(2026, 12, 24))], now), '1 error · last yesterday');
  });

  test('export text starts with the header', () async {
    await ErrorLog.record(StateError('x'), null);
    final text = await ErrorLog.exportText();
    final lines = text.split('\n');
    expect(lines[0], 'Vauleto error log');
    expect(lines[1], 'App version: 0.1.0 (1)');
    expect(lines[2], 'Android: 15 (API 35)');
    expect(lines[3], 'Device: Google Pixel 8');
    expect(text, contains('No document contents are included.'));
    expect(text, contains('StateError'));
  });

  testWidgets('page lists entries, expands the stack, shares and clears', (tester) async {
    final shared = <String>[];
    ErrorLog.debugShare = (file, subject) async => shared.add(await File(file.path).readAsString());
    await tester.runAsync(() async {
      await ErrorLog.record(StateError('first problem'), StackTrace.fromString('#0 alpha (package:vauleto/a.dart:1:1)'));
      await ErrorLog.record(ArgumentError('second problem'), StackTrace.fromString('#0 beta (package:vauleto/b.dart:2:2)'));
    });

    await tester.pumpWidget(const MaterialApp(home: ErrorLogScreen()));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(find.text('Errors (2)'), findsOneWidget);
    expect(find.text('Bad state: first problem'), findsOneWidget);
    expect(find.text('Invalid argument(s): second problem'), findsOneWidget);
    expect(find.textContaining('alpha'), findsNothing);
    await tester.tap(find.text('Bad state: first problem'));
    await tester.pumpAndSettle();
    expect(find.textContaining('alpha'), findsOneWidget);
    final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text("What's in the log"), 200, scrollable: list);
    expect(find.text("What's in the log"), findsOneWidget);
    await tester.drag(list, const Offset(0, 3000));
    await tester.pumpAndSettle();

    // Share: a text file with the header and both entries, then removed.
    await tester.tap(find.text('Share log'));
    await _settleFiles(tester);
    expect(shared, hasLength(1));
    expect(shared.single, startsWith('Vauleto error log\n'));
    expect(shared.single, contains('No document contents are included.'));
    expect(shared.single, contains('first problem'));
    expect(shareDir.listSync(), isEmpty);

    // Clear asks first.
    await tester.tap(find.text('Clear log'));
    await tester.pumpAndSettle();
    expect(find.text('Clear error log?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Clear'));
    await _settleFiles(tester);
    expect(find.text('No errors recorded.'), findsOneWidget);
    expect(File('${dir.path}/${ErrorLog.fileName}').existsSync(), isFalse);
    expect(tester.widget<SettingsTile>(find.widgetWithText(SettingsTile, 'Share log')).enabled, isFalse);
    await tester.pump(const Duration(seconds: 5));
  });
}
