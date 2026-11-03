import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import '../lifecycle/app_lifecycle_manager.dart';

class ExtractedDocumentResult {
  final List<String> extractedLines;
  final String? imageBase64;
  final String sourceName;
  final bool isPdf;

  ExtractedDocumentResult({
    required this.extractedLines,
    this.imageBase64,
    required this.sourceName,
    this.isPdf = false,
  });
}

/// File attachment without OCR — photo or PDF bytes for vault storage.
class AttachedMediaResult {
  final String imageBase64;
  final String sourceName;
  final bool isPdf;

  AttachedMediaResult({
    required this.imageBase64,
    required this.sourceName,
    this.isPdf = false,
  });
}

class DocumentScannerService {
  static final ImagePicker _imagePicker = ImagePicker();

  /// Camera photo stored as attachment only (no OCR).
  static Future<AttachedMediaResult?> attachCameraPhoto() async {
    return AppLifecycleManager.runWithPickerIgnore(() async {
      try {
        final XFile? photo = await _imagePicker.pickImage(
          source: ImageSource.camera,
          imageQuality: 85,
          maxWidth: 1600,
          maxHeight: 1600,
        );
        if (photo == null) return null;
        return await _encodeImageAttachment(photo, 'Camera Photo');
      } catch (e) {
        debugPrint('Error attaching camera photo: $e');
        return null;
      }
    });
  }

  /// Gallery photo stored as attachment only (no OCR).
  static Future<AttachedMediaResult?> attachGalleryPhoto() async {
    return AppLifecycleManager.runWithPickerIgnore(() async {
      try {
        final XFile? image = await _imagePicker.pickImage(
          source: ImageSource.gallery,
          imageQuality: 85,
          maxWidth: 1600,
          maxHeight: 1600,
        );
        if (image == null) return null;
        return await _encodeImageAttachment(image, image.name);
      } catch (e) {
        debugPrint('Error attaching gallery photo: $e');
        return null;
      }
    });
  }

  /// PDF stored as attachment only (no text extraction).
  static Future<AttachedMediaResult?> attachPdf() async {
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

        return AttachedMediaResult(
          imageBase64: 'data:application/pdf;base64,${base64Encode(pdfBytes)}',
          sourceName: file.name,
          isPdf: true,
        );
      } catch (e) {
        debugPrint('Error attaching PDF: $e');
        return null;
      }
    });
  }

  static Future<AttachedMediaResult> _encodeImageAttachment(XFile file, String sourceName) async {
    final bytes = await file.readAsBytes();
    return AttachedMediaResult(
      imageBase64: 'data:image/jpeg;base64,${base64Encode(bytes)}',
      sourceName: sourceName,
      isPdf: false,
    );
  }

  /// Captures a photo using the camera, extracts text via OCR, and encodes image data.
  static Future<ExtractedDocumentResult?> takePhoto() async {
    return AppLifecycleManager.runWithPickerIgnore(() async {
      try {
        final XFile? photo = await _imagePicker.pickImage(
          source: ImageSource.camera,
          imageQuality: 85,
          maxWidth: 1600,
          maxHeight: 1600,
        );
        if (photo == null) return null;

        return await _processImageFile(photo, 'Camera Photo');
      } catch (e) {
        debugPrint('Error taking photo: $e');
        return null;
      }
    });
  }

  /// Selects an image photo from gallery, extracts text via OCR, and encodes image data.
  static Future<ExtractedDocumentResult?> uploadPhoto() async {
    return AppLifecycleManager.runWithPickerIgnore(() async {
      try {
        final XFile? image = await _imagePicker.pickImage(
          source: ImageSource.gallery,
          imageQuality: 85,
          maxWidth: 1600,
          maxHeight: 1600,
        );
        if (image == null) return null;

        return await _processImageFile(image, image.name);
      } catch (e) {
        debugPrint('Error picking photo: $e');
        return null;
      }
    });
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

        final List<String> lines = [];
        try {
          final PdfDocument document = PdfDocument(inputBytes: pdfBytes);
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
          debugPrint('Error parsing PDF text: $e');
        }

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
          final temp = File('${dir.path}/vaulet_shared_${DateTime.now().millisecondsSinceEpoch}.jpg');
          await temp.writeAsBytes(bytes, flush: true);
          final inputImage = InputImage.fromFilePath(temp.path);
          final textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
          final RecognizedText recognizedText = await textRecognizer.processImage(inputImage);
          await textRecognizer.close();
          for (final block in recognizedText.blocks) {
            for (final line in block.lines) {
              final text = line.text.trim();
              if (text.isNotEmpty) lines.add(text);
            }
          }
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
        );
      }
    } catch (e) {
      debugPrint('Error processing shared media: $e');
      return null;
    }
  }

  /// Private helper to run MLKit text recognition on an image file
  static Future<ExtractedDocumentResult> _processImageFile(XFile file, String sourceName) async {
    final Uint8List imageBytes = await file.readAsBytes();
    final String base64Image = base64Encode(imageBytes);
    final String dataUri = 'data:image/jpeg;base64,$base64Image';

    final List<String> lines = [];

    try {
      final inputImage = InputImage.fromFilePath(file.path);
      final textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
      final RecognizedText recognizedText = await textRecognizer.processImage(inputImage);
      await textRecognizer.close();

      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          final text = line.text.trim();
          if (text.isNotEmpty) {
            lines.add(text);
          }
        }
      }
    } catch (e) {
      debugPrint('MLKit OCR error or unsupported platform: $e');
    }

    return ExtractedDocumentResult(
      extractedLines: lines,
      imageBase64: dataUri,
      sourceName: sourceName,
      isPdf: false,
    );
  }
}
