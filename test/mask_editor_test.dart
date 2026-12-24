import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:vauleto/screens/mask_editor_screen.dart';

void main() {
  group('containRect', () {
    test('wide image in tall box is letterboxed top and bottom', () {
      final r = containRect(const Size(400, 800), const Size(2000, 1000));
      expect(r, const Rect.fromLTWH(0, 300, 400, 200));
    });

    test('tall image in wide box is pillarboxed left and right', () {
      final r = containRect(const Size(800, 400), const Size(1000, 2000));
      expect(r, const Rect.fromLTWH(300, 0, 200, 400));
    });
  });

  group('widget to image mapping', () {
    const shown = Rect.fromLTWH(0, 300, 400, 200); // 2000x1000 image

    test('maps a widget rect to the matching pixels', () {
      final n = widgetToNormalized(const Rect.fromLTWH(100, 350, 40, 20), shown);
      expect(n.left, closeTo(0.25, 1e-9));
      expect(n.top, closeTo(0.25, 1e-9));
      expect(n.right, closeTo(0.35, 1e-9));
      expect(n.bottom, closeTo(0.35, 1e-9));
      final p = normalizedToPixels(n, 2000, 1000);
      expect((p.x1, p.y1, p.x2, p.y2), (500, 250, 700, 350));
    });

    test('clips to the image and round-trips', () {
      final n = widgetToNormalized(const Rect.fromLTWH(-50, 250, 100, 100), shown);
      expect(n, const Rect.fromLTRB(0, 0, 0.125, 0.25));
      expect(normalizedToWidget(n, shown), const Rect.fromLTRB(0, 300, 50, 350));
    });

    test('pixel bounds round outwards and stay inside the image', () {
      final p = normalizedToPixels(const Rect.fromLTRB(0.101, 0.101, 1.2, 0.999), 10, 10);
      expect((p.x1, p.y1, p.x2, p.y2), (1, 1, 10, 10));
    });
  });

  group('renderMaskedJpeg', () {
    test('paints black exactly over the box, at full resolution', () {
      final source = img.Image(width: 200, height: 100);
      img.fill(source, color: img.ColorRgb8(255, 255, 255));
      final jpeg = img.encodeJpg(source, quality: 100);

      final out = renderMaskedJpeg(jpeg, const [Rect.fromLTRB(0.5, 0.2, 0.75, 0.6)], quality: 100)!;
      final masked = img.decodeJpg(out)!;
      expect((masked.width, masked.height), (200, 100));

      int lum(int x, int y) => masked.getPixel(x, y).luminance.toInt();
      // Inside the box (pixels 100..149 x 20..59): black.
      for (final (x, y) in [(100, 20), (125, 40), (149, 59)]) {
        expect(lum(x, y), lessThan(30), reason: 'inside at $x,$y');
      }
      // Outside, away from JPEG ringing at the edges: still white.
      for (final (x, y) in [(10, 10), (90, 40), (160, 40), (125, 10), (125, 70), (199, 99)]) {
        expect(lum(x, y), greaterThan(225), reason: 'outside at $x,$y');
      }
    });

    test('follows EXIF orientation so boxes land where they were drawn', () {
      // Stored 100x200 sideways, tagged "rotate 90° clockwise" (6): shown
      // upright as 200x100.
      final source = img.Image(width: 100, height: 200);
      img.fill(source, color: img.ColorRgb8(255, 255, 255));
      source.exif.imageIfd.orientation = 6;
      final jpeg = img.encodeJpg(source, quality: 100);

      final out = renderMaskedJpeg(jpeg, const [Rect.fromLTRB(0, 0, 0.25, 1)], quality: 100)!;
      final masked = img.decodeJpg(out)!;
      expect((masked.width, masked.height), (200, 100));
      expect(masked.getPixel(20, 50).luminance.toInt(), lessThan(30));
      expect(masked.getPixel(150, 50).luminance.toInt(), greaterThan(225));
    });

    test('returns null for bytes that are not an image', () {
      expect(renderMaskedJpeg(Uint8List.fromList([1, 2, 3]), const []), isNull);
    });
  });
}
