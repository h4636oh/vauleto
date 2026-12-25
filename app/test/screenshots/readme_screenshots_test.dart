// Renders the README screenshots (docs/screenshots/*.png, docs/logo.png)
// from the real screens with made-up demo data. Never screenshot a real
// phone: the app blocks screenshots (FLAG_SECURE) and a real vault holds
// real documents.
//
// Skipped unless asked for:
//   VAULETO_SCREENSHOTS=1 flutter test test/screenshots
//
// Every phone picture is 1080 × 2340 with a status bar and a gesture bar
// drawn on, so they all line up in the README.
@Tags(['screenshots'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/link/link_controller.dart';
import 'package:vauleto/link/link_escrow.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/providers/vault_provider.dart';
import 'package:vauleto/screens/credential_detail_screen.dart';
import 'package:vauleto/screens/entry_editor_screen.dart';
import 'package:vauleto/screens/link_screen.dart';
import 'package:vauleto/screens/vault_home_screen.dart';
import 'package:vauleto/security/native_bridge.dart';
import 'package:vauleto/services/document_scanner_service.dart';
import 'package:vauleto/services/field_detector.dart';
import 'package:vauleto/theme/app_theme.dart';
import 'package:vauleto/widgets/image_text_picker.dart';
import 'package:vauleto/widgets/lock_screen.dart';
import 'package:vauleto/widgets/vauleto_app_icon.dart';
import 'package:vauleto/widgets/vauleto_wordmark.dart';

final _enabled = Platform.environment['VAULETO_SCREENSHOTS'] == '1';

const _outDir = '../docs/screenshots';
const _shotKey = ValueKey('screenshot');

/// 1080 × 2340 px at 3x: a common phone, 360 × 780 logical.
const _physical = Size(1080, 2340);
const _ratio = 3.0;

// ---------------------------------------------------------------------------
// Demo data. Every name and number below is made up.

// Relative to today, so "expires in 40 days" reads the same on any run.
final _day = DateTime.now().millisecondsSinceEpoch;
int _inDays(int d) => _day + d * Duration.millisecondsPerDay;

MapNode _fields(Map<String, String> m) => MapNode({for (final e in m.entries) e.key: ChildScalarNode(e.value)});

final _demo = <VaultEntry>[
  VaultEntry(
    id: 'licence',
    rootKey: 'Driving licence',
    person: 'Alex Rivera',
    iconName: 'car',
    accentColor: '#2E9E6B',
    tags: const ['ID'],
    isFavorite: true,
    expiresAt: _inDays(40),
    cardField: 'Licence no.',
    payload: _fields({
      'Surname': 'Rivera',
      'Given names': 'Alex',
      'Licence no.': 'DL-0000-1234',
      'Date of birth': '01 Jan 1990',
      'Issued': '03 Feb 2017',
      'Expires': '03 Feb 2027',
      'Classes': 'B, A1',
    }),
    createdAt: _inDays(-20),
    updatedAt: _day,
  ),
  VaultEntry(
    id: 'passport',
    rootKey: 'Passport',
    person: 'Alex Rivera',
    iconName: 'passport',
    accentColor: '#3F6FD8',
    tags: const ['Travel', 'ID'],
    expiresAt: DateTime(2031, 3, 1).millisecondsSinceEpoch,
    cardField: 'Passport no.',
    payload: _fields({
      'Name': 'Alex Rivera',
      'Passport no.': 'X1234567',
      'Nationality': 'Utopian',
      'Date of birth': '01 Jan 1990',
      'Place of birth': 'Sample City',
      'Issued': '02 Mar 2021',
      'Expires': '01 Mar 2031',
    }),
    createdAt: _inDays(-30),
    updatedAt: _inDays(-1),
  ),
  VaultEntry(
    id: 'health',
    rootKey: 'Health card',
    person: 'Sam Rivera',
    iconName: 'health',
    accentColor: '#D9455F',
    tags: const ['Health'],
    cardField: 'Member ID',
    payload: _fields({
      'Name': 'Sam Rivera',
      'Member ID': 'HC 9876 5432',
      'Plan': 'Family basic',
      'Emergency contact': '+00 555 0100',
    }),
    createdAt: _inDays(-15),
    updatedAt: _inDays(-3),
  ),
  VaultEntry(
    id: 'bank',
    rootKey: 'Bank card',
    person: 'Alex Rivera',
    iconName: 'card',
    accentColor: '#8A5CD6',
    tags: const ['Money'],
    expiresAt: _inDays(700),
    cardField: 'Card number',
    payload: _fields({
      'Name on card': 'ALEX RIVERA',
      'Card number': '0000 1111 2222 3333',
      'Valid thru': '11/28',
      'CVV': '000',
    }),
    createdAt: _inDays(-10),
    updatedAt: _inDays(-4),
  ),
  VaultEntry(
    id: 'wifi',
    rootKey: 'Home Wi-Fi',
    iconName: 'wifi',
    accentColor: '#E08A1E',
    tags: const ['Home'],
    cardField: 'Network',
    payload: _fields({'Network': 'Rivera-Home', 'Password': 'not-a-real-password'}),
    createdAt: _inDays(-8),
    updatedAt: _inDays(-5),
  ),
  VaultEntry(
    id: 'insurance',
    rootKey: 'Car insurance',
    person: 'Sam Rivera',
    iconName: 'insurance',
    accentColor: '#1E9BB0',
    tags: const ['Car'],
    expiresAt: _inDays(-3),
    cardField: 'Policy',
    payload: _fields({'Insurer': 'Example Mutual', 'Policy': 'POL-000-111', 'Plate': 'AB 12 CD 3456'}),
    createdAt: _inDays(-6),
    updatedAt: _inDays(-6),
  ),
];

/// A made-up driving licence, drawn here, with where each line of text is
/// (as on-device text recognition would report it).
Future<({Uint8List png, List<OcrLine> lines})> _fakeLicence() async {
  const w = 1012.0, h = 638.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final card = RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, w, h), const Radius.circular(36));
  canvas.clipRRect(card);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, w, h),
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(w, h), [
        const Color(0xFFE3F1F2),
        const Color(0xFFF6EBD6),
      ]),
  );
  canvas.drawRect(const Rect.fromLTWH(0, 0, w, 130), Paint()..color = const Color(0xFF1E6F86));
  // A faint "SPECIMEN" across the card.
  canvas.save();
  canvas.translate(w / 2, h / 2 + 40);
  canvas.rotate(-0.32);
  final mark = TextPainter(
    text: const TextSpan(
      text: 'SPECIMEN',
      style: TextStyle(fontFamily: 'Outfit', fontSize: 120, fontWeight: FontWeight.w800, color: Color(0x141E6F86)),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  mark.paint(canvas, Offset(-mark.width / 2, -mark.height / 2));
  canvas.restore();
  // Photo: a plain silhouette.
  const photo = Rect.fromLTWH(44, 168, 220, 290);
  canvas.drawRRect(RRect.fromRectAndRadius(photo, const Radius.circular(14)), Paint()..color = const Color(0xFFC5D4DA));
  canvas.save();
  canvas.clipRRect(RRect.fromRectAndRadius(photo, const Radius.circular(14)));
  final person = Paint()..color = const Color(0xFF8FA6AF);
  canvas.drawCircle(const Offset(154, 268), 52, person);
  canvas.drawOval(const Rect.fromLTWH(64, 336, 180, 180), person);
  canvas.restore();
  // Signature.
  final sign = Path()
    ..moveTo(60, 520)
    ..cubicTo(90, 480, 110, 560, 140, 515)
    ..cubicTo(160, 490, 175, 545, 205, 512)
    ..cubicTo(220, 498, 235, 520, 250, 505);
  canvas.drawPath(
    sign,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = const Color(0xFF2B3A55),
  );

  final lines = <OcrLine>[];
  void text(String t, double x, double y, double size, Color color, {FontWeight weight = FontWeight.w600}) {
    final tp = TextPainter(
      text: TextSpan(
        text: t,
        style: TextStyle(fontFamily: 'Outfit', fontSize: size, fontWeight: weight, color: color, letterSpacing: 0.5),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(x, y));
    lines.add(OcrLine(t, Rect.fromLTWH(x, y, tp.width, tp.height), 0));
  }

  const white = Color(0xFFFFFFFF), ink = Color(0xFF1B2A30);
  text('UTOPIA', 44, 18, 44, white, weight: FontWeight.w800);
  text('DRIVING LICENCE', 46, 76, 26, white);
  text('1. RIVERA', 300, 168, 32, ink);
  text('2. ALEX', 300, 222, 32, ink);
  text('3. 01.01.1990 SAMPLE CITY', 300, 276, 28, ink);
  text('4a. 03.02.2017', 300, 330, 28, ink);
  text('4b. 03.02.2027', 610, 330, 28, ink);
  text('5. DL-0000-1234', 300, 384, 32, ink, weight: FontWeight.w700);
  text('9. B, A1', 300, 438, 28, ink);

  final image = await recorder.endRecording().toImage(w.toInt(), h.toInt());
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return (png: bytes!.buffer.asUint8List(), lines: lines);
}

/// The made-up licence, drawn once before the tests.
late ({Uint8List png, List<OcrLine> lines}) _card;

/// The driving licence with its scan attached, as after scanning the card.
VaultEntry _licenceWithScan() => _demo[0].copyWith(
  attachments: [
    VaultAttachment(
      id: 'scan',
      dataBase64: 'data:image/png;base64,${base64Encode(_card.png)}',
      name: 'licence.jpg',
      createdAt: _inDays(-20),
    ),
  ],
);

/// Lets images decode (off the test clock) and draws them.
Future<void> _settleImages(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  for (final e in find.byType(Image).evaluate()) {
    await tester.runAsync(() => precacheImage((e.widget as Image).image, e));
  }
  await tester.pumpAndSettle();
}

/// An unlocked vault held in memory: no database, no keys.
class _DemoVault extends VaultNotifier {
  void seed(List<VaultEntry> entries) {
    state = state.copyWith(entries: entries, isLoading: false, isAppUnlocked: true);
  }
}

// ---------------------------------------------------------------------------
// Fonts: the test binding draws text with a placeholder font; load the real
// ones (Outfit, Fira Code, the Lucide icons, Material icons) from the asset
// bundle so the pictures show the real glyphs.

Future<void> _loadFonts() async {
  final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List<dynamic>;
  for (final family in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(family['family'] as String);
    for (final font in (family['fonts'] as List<dynamic>).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
  // Roboto for anything that names no font (system defaults).
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null) {
    final dir = Directory('$root/bin/cache/artifacts/material_fonts');
    if (dir.existsSync()) {
      final roboto = FontLoader('Roboto');
      for (final f in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']) {
        final file = File('${dir.path}/$f');
        if (file.existsSync()) roboto.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      }
      await roboto.load();
    }
  }
}

// ---------------------------------------------------------------------------
// Harness.

ThemeData _theme(Brightness b) => AppTheme.build(AppTheme.scheme('vauleto', b));

const _statusBar = 28.0;
const _navBar = 20.0;

Future<void> _phone(WidgetTester tester) async {
  tester.view.physicalSize = _physical;
  tester.view.devicePixelRatio = _ratio;
  // Edge to edge, as on a phone: the app draws under both bars.
  const pad = FakeViewPadding(top: _statusBar * _ratio, bottom: _navBar * _ratio);
  tester.view.padding = pad;
  tester.view.viewPadding = pad;
  addTearDown(tester.view.reset);
}

/// An Android status bar (clock, signal, Wi-Fi, battery) and gesture bar,
/// drawn over the app.
class _SystemBars extends StatelessWidget {
  const _SystemBars({required this.brightness, required this.child});
  final Brightness brightness;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fg = brightness == Brightness.dark ? const Color(0xFFF1F1F1) : const Color(0xFF1C1B1F);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: [
          Positioned.fill(child: child),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: _statusBar,
            child: IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 22),
                child: Row(
                  children: [
                    Text(
                      '9:41',
                      style: TextStyle(fontFamily: 'Roboto', fontSize: 14, fontWeight: FontWeight.w500, color: fg),
                    ),
                    const Spacer(),
                    Icon(Icons.wifi_rounded, size: 17, color: fg),
                    const SizedBox(width: 4),
                    Icon(Icons.signal_cellular_alt_rounded, size: 17, color: fg),
                    const SizedBox(width: 4),
                    RotatedBox(quarterTurns: 1, child: Icon(Icons.battery_5_bar_rounded, size: 17, color: fg)),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: _navBar,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  width: 108,
                  height: 4,
                  decoration: BoxDecoration(color: fg.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(2)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

void _mockPlatform(WidgetTester tester) {
  SharedPreferences.setMockInitialValues({'has_seen_vaulet_onboarding_v2': true, 'last_backup_at_ms': _inDays(-2)});
  FlutterSecureStorage.setMockInitialValues({
    'vauleto_link_enabled_v1': '1',
    'vauleto_link_pairings_v1': jsonEncode([
      {
        'id': 'demo-firefox',
        'secret': 'demo',
        'name': 'Firefox on laptop',
        'created': _inDays(-12),
        'lastUsed': _day - 2 * Duration.millisecondsPerHour,
        'v': 2,
      },
      {
        'id': 'demo-chrome',
        'secret': 'demo',
        'name': 'Chrome on desktop',
        'created': _inDays(-40),
        'lastUsed': _inDays(-6),
        'ask': true,
        'v': 2,
      },
    ]),
  });
  PackageInfo.setMockInitialValues(
    appName: 'Vauleto',
    packageName: 'com.h4636oh.vauleto',
    version: _pubspecVersion(),
    buildNumber: '1',
    buildSignature: '',
  );
  NativeBridge.debugSdkIntOverride = 34;
  addTearDown(() => NativeBridge.debugSdkIntOverride = null);
  final messenger = tester.binding.defaultBinaryMessenger;
  for (final channel in [
    SystemChannels.platform,
    const MethodChannel('com.h4636oh.vauleto/native'),
    const MethodChannel('com.h4636oh.vauleto/link'),
  ]) {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }
  messenger.setMockMethodCallHandler(
    MethodChannelLinkEscrowPlatform.channel,
    (call) async => call.method == 'all' ? <String, String?>{} : null,
  );
  addTearDown(() => messenger.setMockMethodCallHandler(MethodChannelLinkEscrowPlatform.channel, null));
}

String _pubspecVersion() =>
    RegExp(r'^version:\s*([0-9.]+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1)!;

/// Pumps [home] in the app theme inside an unlocked demo vault.
Future<_DemoVault> _pumpApp(
  WidgetTester tester,
  Widget home, {
  Brightness brightness = Brightness.light,
  bool reduceMotion = false,
}) async {
  await _phone(tester);
  _mockPlatform(tester);
  final vault = _DemoVault()..seed(_demo);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _shotKey,
      child: _SystemBars(
        brightness: brightness,
        child: ProviderScope(
          overrides: [vaultProvider.overrideWith((ref) => vault)],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _theme(brightness),
            darkTheme: _theme(Brightness.dark),
            themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
            builder: reduceMotion
                ? (context, child) =>
                      MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!)
                : null,
            home: home,
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  vault.seed(_demo); // after saved settings have loaded
  await _settle(tester);
  return vault;
}

Future<void> _settle(WidgetTester tester) async {
  // Storage mocks complete on real async; let them run outside the fake clock.
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await tester.pumpAndSettle();
}

/// Writes what is on screen to docs/screenshots/[name].png.
Future<void> _shoot(WidgetTester tester, String name, {Finder? of, double ratio = _ratio, String dir = _outDir}) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(of ?? find.byKey(_shotKey));
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: ratio);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File('$dir/$name.png');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void _each(
  String description,
  Future<void> Function(WidgetTester tester, Brightness b, String suffix) body, {
  bool dark = true,
}) {
  for (final b in [Brightness.light, if (dark) Brightness.dark]) {
    final suffix = b == Brightness.dark ? '-dark' : '';
    testWidgets('$description${suffix.isEmpty ? '' : ' (dark)'}', (tester) async {
      // Tests turn shadows off; the pictures should look like the app.
      debugDisableShadows = false;
      try {
        await body(tester, b, suffix);
      } finally {
        debugDisableShadows = true;
      }
    }, skip: !_enabled);
  }
}

Widget _opener(void Function(BuildContext context) open) => Builder(
  builder: (context) => Scaffold(
    body: Center(
      child: TextButton(onPressed: () => open(context), child: const Text('open')),
    ),
  ),
);

void main() {
  setUpAll(() async {
    if (_enabled) {
      await _loadFonts();
      _card = await _fakeLicence();
    }
  });

  _each('home', (tester, b, s) async {
    await _pumpApp(tester, const VaultHomeScreen(), brightness: b);
    await _shoot(tester, 'home$s');
  });

  _each('document detail', (tester, b, s) async {
    final entry = _licenceWithScan();
    final vault = await _pumpApp(tester, _opener((c) => CredentialDetailScreen.open(c, entry: entry)), brightness: b);
    vault.seed([entry, ..._demo.where((e) => e.id != entry.id)]);
    await tester.tap(find.text('open'));
    await _settleImages(tester);
    await _shoot(tester, 'detail$s');
  });

  _each('edit a document', (tester, b, s) async {
    final entry = _licenceWithScan();
    final vault = await _pumpApp(
      tester,
      _opener(
        (c) => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => EntryEditorScreen(existingEntry: entry))),
      ),
      brightness: b,
    );
    vault.seed([entry, ..._demo.where((e) => e.id != entry.id)]);
    await tester.tap(find.text('open'));
    await _settleImages(tester);
    await _shoot(tester, 'edit$s');
  }, dark: false);

  _each('scan field picker', (tester, b, s) async {
    final card = _card;
    final source = ExtractedDocumentResult(
      extractedLines: [for (final l in card.lines) l.text],
      ocrLines: card.lines,
      images: ['data:image/png;base64,${base64Encode(card.png)}'],
      sourceName: 'licence.jpg',
    );
    // What auto-fill would suggest for this card.
    final detected = [
      const DetectedField(FieldKind.name, 'Surname', 'RIVERA'),
      const DetectedField(FieldKind.name, 'Given names', 'ALEX'),
      DetectedField(FieldKind.expiry, 'Expires', '03.02.2027', date: DateTime(2027, 2, 3)),
      const DetectedField(FieldKind.licence, 'Licence number', 'DL-0000-1234'),
    ];
    await _pumpApp(tester, _opener((c) => ImageTextPicker.show(c, source, detected: detected)), brightness: b);
    await tester.tap(find.text('open'));
    // The page decodes off the test clock and a spinner shows meanwhile, so
    // pump by hand until it is drawn.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    final image = find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage);
    await tester.runAsync(() => precacheImage(tester.widget<Image>(image).image, tester.element(image)));
    await tester.pumpAndSettle();
    await _shoot(tester, 'scan-picker$s');
  }, dark: false);

  _each('browser link', (tester, b, s) async {
    await _pumpApp(tester, const LinkScreen(), brightness: b);
    await _shoot(tester, 'browser-link$s');
    // The screen started the link server (on this computer): stop it.
    await tester.runAsync(LinkController.stop);
    await tester.pumpWidget(const SizedBox());
    await _settle(tester);
  }, dark: false);

  _each('lock screen', (tester, b, s) async {
    await _pumpApp(tester, VauletoLockScreen(onUnlock: () {}), brightness: b, reduceMotion: true);
    await _shoot(tester, 'lock$s');
  }, dark: false);

  // The banner at the top of the README: the icon and the name in the
  // logo's coral on the app's cream background.
  testWidgets('logo banner', (tester) async {
    tester.view.physicalSize = const Size(1600, 480);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final cream = _theme(Brightness.light).colorScheme.surface;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          key: _shotKey,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(32),
            child: ColoredBox(
              color: cream,
              child: const Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    VauletoAppIcon(size: 104),
                    SizedBox(width: 24),
                    VauletoWordmark(height: 80, color: VauletoAppIcon.coral),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await _shoot(tester, 'logo', dir: '../docs', ratio: 2);
  }, skip: !_enabled);
}
