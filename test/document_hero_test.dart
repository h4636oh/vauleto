import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/models/vault_entry.dart';
import 'package:vauleto/models/vault_node.dart';
import 'package:vauleto/providers/vault_provider.dart';
import 'package:vauleto/screens/vault_home_screen.dart';
import 'package:vauleto/services/document_pages.dart';
import 'package:vauleto/widgets/document_pages_header.dart';

class _TestNotifier extends VaultNotifier {
  void seed(List<VaultEntry> entries) {
    state = state.copyWith(
      entries: entries,
      isLoading: false,
      isAppUnlocked: true,
    );
  }
}

const _native = MethodChannel('com.h4636oh.vauleto/native');

/// A portrait photo (so "contain" and "cover" would differ visibly).
Future<String> _photoDataUri() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    const Rect.fromLTWH(0, 0, 60, 90),
    Paint()..color = const Color(0xFF3366CC),
  );
  final image = await recorder.endRecording().toImage(60, 90);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return 'data:image/png;base64,${base64Encode(png!.buffer.asUint8List())}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the preview flies filling its box: BoxFit.cover, size and '
      'radius growing steadily', (tester) async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_native, (_) async => null);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_native, null),
    );
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    addTearDown(DocumentPages.clear);

    final uri = (await tester.runAsync(_photoDataUri))!;
    final entry = VaultEntry(
      id: 'passport',
      rootKey: 'Passport',
      payload: ScalarNode('P1234567'),
      createdAt: 1,
      updatedAt: 2,
      attachments: [
        VaultAttachment(id: 'photo', dataBase64: uri, createdAt: 1),
      ],
    );
    final notifier = _TestNotifier()..seed([entry]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [vaultProvider.overrideWith((ref) => notifier)],
        child: const MaterialApp(home: VaultHomeScreen()),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    notifier.seed([entry]);
    await tester.pumpAndSettle();

    // What DocumentHero.prepare does before the push, with real async for
    // the image decode (fake async can't decode).
    final context = tester.element(find.text('Passport'));
    await tester.runAsync(() async {
      final page = await DocumentPages.page(entry.attachments.single, 0);
      await DocumentPages.forEntry(entry);
      await precacheImage(
        DocumentHero.imageFor(page!.bytes, DocumentHero.decodeWidth(context)),
        context,
      );
    });

    await tester.tap(find.text('Passport'));
    await tester.pump(); // post-frame open
    await tester.pump(); // push
    await tester.pump(); // flight starts

    final sizes = <Size>[];
    final radii = <double>[];
    for (var i = 0; i < 40; i++) {
      final shuttle = find.byType(DocumentHeroShuttle);
      if (shuttle.evaluate().isEmpty) break;
      sizes.add(tester.getSize(shuttle));
      final image = tester.widget<Image>(
        find.descendant(of: shuttle, matching: find.byType(Image)).first,
      );
      expect(image.fit, BoxFit.cover);
      expect(image.image, isA<ResizeImage>());
      final clip = tester.widget<ClipRRect>(
        find.descendant(of: shuttle, matching: find.byType(ClipRRect)).first,
      );
      radii.add((clip.borderRadius as BorderRadius).topLeft.x);
      await tester.pump(const Duration(milliseconds: 16));
    }

    expect(sizes.length, greaterThan(5), reason: 'the flight should be seen');
    for (var i = 1; i < sizes.length; i++) {
      expect(sizes[i].width, greaterThanOrEqualTo(sizes[i - 1].width - 0.01));
      expect(sizes[i].height, greaterThanOrEqualTo(sizes[i - 1].height - 0.01));
      expect(radii[i], greaterThanOrEqualTo(radii[i - 1] - 0.01));
    }
    // Starts at the card's thumbnail, never past the page strip.
    expect(sizes.first.width, lessThan(120));
    expect(radii.first, closeTo(DocumentHero.cardRadius, 2));
    expect(radii.last, lessThanOrEqualTo(DocumentHero.detailRadius));

    await tester.pumpAndSettle();
    expect(find.byType(DocumentHeroShuttle), findsNothing);
    // The landed strip fills its box too.
    final landed = tester.widget<Image>(
      find
          .descendant(
            of: find.byType(DocumentPagesHeader),
            matching: find.byType(Image),
          )
          .first,
    );
    expect(landed.fit, BoxFit.cover);
  });
}
