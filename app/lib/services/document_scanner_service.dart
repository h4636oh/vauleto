import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart' as bc;
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import '../lifecycle/app_lifecycle_manager.dart';
import 'app_settings.dart';
import 'scan_barcodes.dart';
import 'error_log.dart';

/// A recognised line and where it sits on its page, in image pixels.
class OcrLine {
  final String text;
  final Rect box;
  final int page;
  const OcrLine(this.text, this.box, this.page);
}

class ExtractedDocumentResult {
  final List<String> extractedLines;

  /// Line positions on photo pages; empty for PDFs.
  final List<OcrLine> ocrLines;

  /// One data URI per page (photos) or the whole PDF.
  final List<String> images;
  final String sourceName;
  final bool isPdf;

  /// QR / PDF417 codes found on photo pages (read on-device).
  final List<ScanBarcode> barcodes;

  ExtractedDocumentResult({
    required this.extractedLines,
    String? imageBase64,
    List<String>? images,
    required this.sourceName,
    this.isPdf = false,
    this.ocrLines = const [],
    this.barcodes = const [],
  }) : images = images ?? [?imageBase64];

  /// First page, used for previews.
  String? get imageBase64 => images.firstOrNull;
}

/// Pages from the camera: already cropped when the system document scanner
/// ran, raw photos otherwise.
class CameraCapture {
  final List<String> paths;
  final bool cropped;
  const CameraCapture(this.paths, {required this.cropped});
}

/// A page ready for cropping: upright, at most [_maxPrepared] px, on disk.
class PreparedPage {
  final String path;
  final int width;
  final int height;
  const PreparedPage(this.path, this.width, this.height);
}

class DocumentScannerService {
  static final ImagePicker _imagePicker = ImagePicker();
  static const _maxPrepared = 2000;
  static const _maxStored = 1600;

  /// Camera with edge detection, auto crop, corner adjust and multi-page
  /// (Android's ML Kit document scanner). Falls back to a plain photo where
  /// that scanner is unavailable; such photos still need [cropped] = false.
  static Future<CameraCapture?> captureWithCamera() async {
    return AppLifecycleManager.runWithPickerIgnore(() async {
      if (!kIsWeb && Platform.isAndroid) {
        final scanner = DocumentScanner(
          options: DocumentScannerOptions(
            documentFormats: const {DocumentFormat.jpeg},
            pageLimit: 20,
            mode: ScannerMode.full,
            isGalleryImport: true,
          ),
        );
        try {
          final result = await scanner.scanDocument();
          final paths = result.images ?? const [];
          return paths.isEmpty ? null : CameraCapture(paths, cropped: true);
        } on PlatformException catch (e) {
          if ((e.message ?? '').toLowerCase().contains('cancel')) return null;
          debugPrint('Document scanner unavailable, using camera: $e');
        } catch (e, s) {
          ErrorLog.record(e, s, context: 'Document scanner');
          debugPrint('Document scanner unavailable, using camera: $e');
        } finally {
          scanner.close();
        }
      }
      final photo = await _imagePicker.pickImage(source: ImageSource.camera, imageQuality: 90);
      return photo == null ? null : CameraCapture([photo.path], cropped: false);
    });
  }

  /// Several photos from the gallery at once.
  static Future<List<String>> pickPhotos() async {
    return AppLifecycleManager.runWithPickerIgnore(() async {
      final images = await _imagePicker.pickMultiImage(imageQuality: 90);
      return images.map((i) => i.path).toList();
    });
  }

  /// Bakes EXIF rotation and downsizes, so on-screen and pixel coordinates
  /// agree for cropping. [quarterTurns] rotates clockwise.
  static Future<PreparedPage> preparePage(String path, {int quarterTurns = 0}) async {
    final bytes = await File(path).readAsBytes();
    final out = await compute(_prepare, (bytes, quarterTurns));
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/vauleto_page_${DateTime.now().microsecondsSinceEpoch}.jpg');
    await file.writeAsBytes(out.$1, flush: true);
    return PreparedPage(file.path, out.$2, out.$3);
  }

  static (Uint8List, int, int) _prepare((Uint8List, int) args) {
    var image = img.decodeImage(args.$1);
    if (image == null) throw const FormatException('Unsupported image');
    image = img.bakeOrientation(image);
    if (args.$2 % 4 != 0) image = img.copyRotate(image, angle: 90 * (args.$2 % 4));
    final longest = image.width > image.height ? image.width : image.height;
    if (longest > _maxPrepared) {
      image = image.width >= image.height
          ? img.copyResize(image, width: _maxPrepared, interpolation: img.Interpolation.average)
          : img.copyResize(image, height: _maxPrepared, interpolation: img.Interpolation.average);
    }
    return (img.encodeJpg(image, quality: 92), image.width, image.height);
  }

  /// Suggested crop: the area holding text, with a margin. Corners are
  /// top-left, top-right, bottom-right, bottom-left in image pixels.
  /// Null when no text was found.
  static Future<List<Offset>?> autoCropQuad(PreparedPage page) async {
    try {
      final reader = await _MultiScriptReader.open();
      final lines = await reader.read(page.path).whenComplete(reader.close);
      final boxes = [
        for (final l in lines)
          if (l.$1.trim().length > 1) l.$2,
      ];
      if (boxes.isEmpty) return null;
      var minX = boxes.first.left, maxX = boxes.first.right;
      var minY = boxes.first.top, maxY = boxes.first.bottom;
      for (final b in boxes) {
        if (b.left < minX) minX = b.left;
        if (b.right > maxX) maxX = b.right;
        if (b.top < minY) minY = b.top;
        if (b.bottom > maxY) maxY = b.bottom;
      }
      final pad = (page.width > page.height ? page.width : page.height) * 0.05;
      final l = (minX - pad).clamp(0.0, page.width.toDouble());
      final t = (minY - pad).clamp(0.0, page.height.toDouble());
      final r = (maxX + pad).clamp(0.0, page.width.toDouble());
      final b = (maxY + pad).clamp(0.0, page.height.toDouble());
      if (r - l < page.width * 0.15 || b - t < page.height * 0.1) return null;
      return [Offset(l, t), Offset(r, t), Offset(r, b), Offset(l, b)];
    } catch (e) {
      debugPrint('Auto crop failed: $e');
      return null;
    }
  }

  /// Straightens the [quad] (tl, tr, br, bl in pixels) into a flat JPEG.
  static Future<Uint8List> cropPage(PreparedPage page, List<Offset> quad) async {
    final bytes = await File(page.path).readAsBytes();
    return compute(_crop, (bytes, [for (final o in quad) (o.dx, o.dy)]));
  }

  static Uint8List _crop((Uint8List, List<(double, double)>) args) {
    var image = img.decodeJpg(args.$1)!;
    final q = args.$2;
    double dist((double, double) a, (double, double) b) {
      final dx = a.$1 - b.$1, dy = a.$2 - b.$2;
      return math.sqrt(dx * dx + dy * dy);
    }

    final full = q[0].$1 <= 1 && q[0].$2 <= 1 &&
        q[2].$1 >= image.width - 1 && q[2].$2 >= image.height - 1 &&
        q[1].$1 >= image.width - 1 && q[1].$2 <= 1 && q[3].$1 <= 1 && q[3].$2 >= image.height - 1;
    if (!full) {
      final w = math.max(dist(q[0], q[1]), dist(q[3], q[2])).round().clamp(16, 4000);
      final h = math.max(dist(q[0], q[3]), dist(q[1], q[2])).round().clamp(16, 4000);
      image = img.copyRectify(
        image,
        topLeft: img.Point(q[0].$1, q[0].$2),
        topRight: img.Point(q[1].$1, q[1].$2),
        bottomRight: img.Point(q[2].$1, q[2].$2),
        bottomLeft: img.Point(q[3].$1, q[3].$2),
        interpolation: img.Interpolation.linear,
        toImage: img.Image(width: w, height: h, numChannels: image.numChannels),
      );
    }
    return _shrinkEncode(image);
  }

  static Uint8List _shrinkEncode(img.Image image) {
    final longest = math.max(image.width, image.height);
    if (longest > _maxStored) {
      image = image.width >= image.height
          ? img.copyResize(image, width: _maxStored, interpolation: img.Interpolation.average)
          : img.copyResize(image, height: _maxStored, interpolation: img.Interpolation.average);
    }
    return img.encodeJpg(image, quality: 85);
  }

  /// Reads already-cropped pages (from the system scanner) at storage size.
  static Future<List<Uint8List>> loadCroppedPages(List<String> paths) async {
    final pages = <Uint8List>[];
    for (final path in paths) {
      final bytes = await File(path).readAsBytes();
      pages.add(await compute(_loadCropped, bytes));
    }
    return pages;
  }

  static Uint8List _loadCropped(Uint8List bytes) {
    final image = img.decodeImage(bytes);
    if (image == null) return bytes;
    return _shrinkEncode(img.bakeOrientation(image));
  }

  /// OCR over every page; lines keep page order.
  static Future<ExtractedDocumentResult> recognizePages(List<Uint8List> pages, String sourceName) async {
    final lines = <String>[];
    final boxes = <OcrLine>[];
    final codes = <ScanBarcode>[];
    final dir = await getTemporaryDirectory();
    final reader = await _MultiScriptReader.open();
    final barcodes = _BarcodeReader();
    try {
      for (var i = 0; i < pages.length; i++) {
        final temp = File('${dir.path}/vauleto_ocr_${DateTime.now().microsecondsSinceEpoch}_$i.jpg');
        try {
          await temp.writeAsBytes(pages[i], flush: true);
          for (final (t, box) in await reader.read(temp.path)) {
            lines.add(t);
            boxes.add(OcrLine(t, box, i));
          }
          codes.addAll(await barcodes.read(temp.path));
        } catch (e) {
          debugPrint('OCR failed on page ${i + 1}: $e');
        } finally {
          deleteQuietly(temp.path);
        }
      }
    } finally {
      await reader.close();
      await barcodes.close();
    }
    return ExtractedDocumentResult(
      extractedLines: lines,
      ocrLines: boxes,
      barcodes: codes,
      images: [for (final p in pages) 'data:image/jpeg;base64,${base64Encode(p)}'],
      sourceName: sourceName,
    );
  }

  /// Reads a file that is already attached again: photo pages go through
  /// OCR, a PDF through text extraction. The stored data URIs are kept as
  /// they are so the file isn't attached twice.
  static Future<ExtractedDocumentResult> recognizeStored(List<String> dataUris, String sourceName) async {
    Uint8List bytesOf(String uri) => base64Decode(uri.contains(',') ? uri.split(',').last : uri);
    if (dataUris.length == 1 && dataUris.first.startsWith('data:application/pdf')) {
      return ExtractedDocumentResult(
        extractedLines: _pdfLines(bytesOf(dataUris.first)),
        imageBase64: dataUris.first,
        sourceName: sourceName,
        isPdf: true,
      );
    }
    final read = await recognizePages([for (final u in dataUris) bytesOf(u)], sourceName);
    return ExtractedDocumentResult(
      extractedLines: read.extractedLines,
      ocrLines: read.ocrLines,
      barcodes: read.barcodes,
      images: dataUris,
      sourceName: sourceName,
    );
  }

  static List<String> _pdfLines(Uint8List pdfBytes) {
    final lines = <String>[];
    try {
      final document = PdfDocument(inputBytes: pdfBytes);
      final text = PdfTextExtractor(document).extractText();
      document.dispose();
      for (final line in text.split(RegExp(r'\r?\n'))) {
        final trimmed = line.trim();
        if (trimmed.isNotEmpty) lines.add(trimmed);
      }
    } catch (e) {
      debugPrint('Error parsing PDF text: $e');
    }
    return lines;
  }

  /// Scans are sensitive: don't leave copies in the cache.
  static void deleteQuietly(String path) {
    File(path).delete().catchError((_) => File(path));
  }

  /// Selects a PDF document, extracts text using Syncfusion PDF Extractor, and encodes bytes.
  static Future<ExtractedDocumentResult?> uploadPdf() async {
    return AppLifecycleManager.runWithPickerIgnore(() async {
      try {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['pdf'],
          withData: true,
        );
        if (result == null || result.files.isEmpty) return null;

        final file = result.files.first;
        Uint8List? pdfBytes = file.bytes;

        if (pdfBytes == null && file.path != null) {
          pdfBytes = await File(file.path!).readAsBytes();
        }

        if (pdfBytes == null) return null;

        final lines = _pdfLines(pdfBytes);

        final base64String = base64Encode(pdfBytes);
        final dataUri = 'data:application/pdf;base64,$base64String';

        return ExtractedDocumentResult(
          extractedLines: lines,
          imageBase64: dataUri,
          sourceName: file.name,
          isPdf: true,
        );
      } catch (e) {
        debugPrint('Error uploading PDF: $e');
        return null;
      }
    });
  }

  /// Processes raw incoming shared media data map from Android Send Intent
  static Future<ExtractedDocumentResult?> processRawSharedMedia(Map<String, dynamic> mediaMap) async {
    try {
      final String name = mediaMap['name'] as String? ?? 'Shared Document';
      final String rawBase64 = mediaMap['base64'] as String? ?? '';
      final bool isPdf = mediaMap['isPdf'] as bool? ?? false;

      if (rawBase64.isEmpty) return null;

      final bytes = base64Decode(rawBase64);
      final List<String> lines = [];
      final boxes = <OcrLine>[];
      final codes = <ScanBarcode>[];

      if (isPdf) {
        try {
          final PdfDocument document = PdfDocument(inputBytes: bytes);
          final PdfTextExtractor extractor = PdfTextExtractor(document);
          final String extractedText = extractor.extractText();
          document.dispose();

          final rawLines = extractedText.split(RegExp(r'\r?\n'));
          for (var line in rawLines) {
            final trimmed = line.trim();
            if (trimmed.isNotEmpty) {
              lines.add(trimmed);
            }
          }
        } catch (e) {
          debugPrint('Error parsing shared PDF text: $e');
        }

        return ExtractedDocumentResult(
          extractedLines: lines,
          imageBase64: 'data:application/pdf;base64,$rawBase64',
          sourceName: name,
          isPdf: true,
        );
      } else {
        // Run ML Kit OCR on shared images (write temp file for InputImage)
        try {
          final dir = await getTemporaryDirectory();
          final temp = File('${dir.path}/vauleto_shared_${DateTime.now().millisecondsSinceEpoch}.jpg');
          await temp.writeAsBytes(bytes, flush: true);
          final reader = await _MultiScriptReader.open();
          for (final (text, box) in await reader.read(temp.path).whenComplete(reader.close)) {
            lines.add(text);
            boxes.add(OcrLine(text, box, 0));
          }
          final barcodes = _BarcodeReader();
          codes.addAll(await barcodes.read(temp.path).whenComplete(barcodes.close));
          try {
            await temp.delete();
          } catch (_) {}
        } catch (e) {
          debugPrint('Error OCR shared image: $e');
        }

        return ExtractedDocumentResult(
          extractedLines: lines,
          imageBase64: 'data:image/jpeg;base64,$rawBase64',
          sourceName: name,
          isPdf: false,
          ocrLines: boxes,
          barcodes: codes,
        );
      }
    } catch (e, s) {
      ErrorLog.record(e, s, context: 'Shared file');
      debugPrint('Error processing shared media: $e');
      return null;
    }
  }
}

/// ML Kit's bundled barcode model, for the codes ID documents carry
/// (Aadhaar QR, PDF417 on licences). Failures just mean no barcodes.
class _BarcodeReader {
  bc.BarcodeScanner? _scanner;

  Future<List<ScanBarcode>> read(String path) async {
    try {
      _scanner ??= bc.BarcodeScanner(formats: const [
        bc.BarcodeFormat.qrCode,
        bc.BarcodeFormat.pdf417,
        bc.BarcodeFormat.dataMatrix,
        bc.BarcodeFormat.aztec,
      ]);
      final found = await _scanner!.processImage(bc.InputImage.fromFilePath(path));
      return [
        for (final b in found)
          if ((b.rawValue ?? '').isNotEmpty || (b.rawBytes?.isNotEmpty ?? false))
            ScanBarcode(format: b.format.name, text: b.rawValue, bytes: b.rawBytes),
      ];
    } catch (e, s) {
      ErrorLog.record(e, s, context: 'Barcode scan');
      debugPrint('Barcode scan unavailable: $e');
      return const [];
    }
  }

  Future<void> close() async {
    try {
      await _scanner?.close();
    } catch (_) {}
  }
}

/// Runs ML Kit's Latin reader plus the other scripts chosen in settings,
/// and merges their lines: where two readers saw the same spot, the one
/// that actually produced that script wins (Latin reads Hindi as junk).
class _MultiScriptReader {
  final Map<TextRecognitionScript, TextRecognizer> _readers;
  _MultiScriptReader(this._readers);

  static const _byName = {
    'devanagari': TextRecognitionScript.devanagiri,
    'chinese': TextRecognitionScript.chinese,
    'japanese': TextRecognitionScript.japanese,
    'korean': TextRecognitionScript.korean,
  };

  static final _scriptChars = {
    TextRecognitionScript.devanagiri: RegExp(r'[ऀ-ॿ]'),
    TextRecognitionScript.chinese: RegExp(r'[一-鿿]'),
    TextRecognitionScript.japanese: RegExp(r'[぀-ヿ一-鿿]'),
    TextRecognitionScript.korean: RegExp(r'[가-힯ᄀ-ᇿ]'),
  };

  static Future<_MultiScriptReader> open() async {
    final chosen = await AppSettings.getScanScripts();
    return _MultiScriptReader({
      TextRecognitionScript.latin: TextRecognizer(script: TextRecognitionScript.latin),
      for (final name in chosen)
        if (_byName[name] != null) _byName[name]!: TextRecognizer(script: _byName[name]!),
    });
  }

  Future<void> close() async {
    for (final r in _readers.values) {
      await r.close();
    }
  }

  static Future<List<(String, Rect)>> _lines(TextRecognizer r, InputImage image) async {
    final text = await r.processImage(image);
    return [
      for (final block in text.blocks)
        for (final line in block.lines)
          if (line.text.trim().isNotEmpty) (line.text.trim(), line.boundingBox),
    ];
  }

  static double _overlap(Rect a, Rect b) {
    final i = a.intersect(b);
    if (i.width <= 0 || i.height <= 0) return 0;
    final smaller = math.min(a.width * a.height, b.width * b.height);
    return smaller <= 0 ? 0 : (i.width * i.height) / smaller;
  }

  Future<List<(String, Rect)>> read(String path) async {
    final image = InputImage.fromFilePath(path);
    final merged = await _lines(_readers[TextRecognitionScript.latin]!, image);
    for (final entry in _readers.entries) {
      if (entry.key == TextRecognitionScript.latin) continue;
      final chars = _scriptChars[entry.key]!;
      List<(String, Rect)> extra;
      try {
        extra = await _lines(entry.value, image);
      } catch (e) {
        // Model not downloaded yet or not supported: Latin still works.
        debugPrint('OCR ${entry.key.name} unavailable: $e');
        continue;
      }
      for (final line in extra) {
        if (!chars.hasMatch(line.$1)) continue;
        final at = merged.indexWhere((m) => _overlap(m.$2, line.$2) > 0.5);
        if (at >= 0) {
          if (!chars.hasMatch(merged[at].$1)) merged[at] = line;
          continue;
        }
        final before = merged.indexWhere((m) => m.$2.top > line.$2.top + line.$2.height * 0.3);
        merged.insert(before < 0 ? merged.length : before, line);
      }
    }
    return merged;
  }
}
