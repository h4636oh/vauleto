import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show Offset, Rect;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

import '../lifecycle/app_lifecycle_manager.dart';
import '../models/vault_entry.dart';
import '../models/vault_node.dart';
import '../widgets/document_widgets.dart' show tagLabel;

/// One attachment to put into the PDF: a photo (JPEG/PNG/other image) or a
/// PDF whose pages are appended.
class PdfExportAttachment {
  final bool isPdf;
  final Uint8List bytes;
  const PdfExportAttachment({required this.isPdf, required this.bytes});
}

/// Everything the PDF is made from, as plain data so it can be built on a
/// background isolate.
class PdfExportInput {
  final String title;

  /// Shown under the title: tags, expiry. Empty to leave out.
  final List<String> subtitleParts;

  /// Label/value pairs. A value may span several lines.
  final List<(String, String)> fields;

  /// Free text (notes / Markdown source), or null.
  final String? notes;

  final List<PdfExportAttachment> attachments;

  /// Small print at the end of the details, e.g. "Exported from Vauleto …".
  final String? footer;

  /// Optional TrueType fonts (regular, bold) for characters beyond Latin-1.
  final Uint8List? regularFont;
  final Uint8List? boldFont;

  const PdfExportInput({
    required this.title,
    this.subtitleParts = const [],
    this.fields = const [],
    this.notes,
    this.attachments = const [],
    this.footer,
    this.regularFont,
    this.boldFont,
  });

  bool get hasText => title.isNotEmpty || fields.isNotEmpty || (notes?.trim().isNotEmpty ?? false);
}

/// Exports a document as one clean A4 PDF: its name, fields, notes, tags and
/// expiry, then each photo scaled to fit a page, then the pages of each
/// attached PDF.
class PdfExport {
  /// The input for [entry]: its text when [includeText], and the attachments
  /// whose ids are in [attachmentIds] (in the document's order).
  static PdfExportInput inputFor(
    VaultEntry entry, {
    required bool includeText,
    required Set<String> attachmentIds,
    DateTime? now,
  }) {
    final attachments = <PdfExportAttachment>[
      for (final a in entry.resolvedAttachments)
        if (attachmentIds.contains(a.id))
          PdfExportAttachment(isPdf: a.isPdf, bytes: _decodeDataUrl(a.dataBase64)),
    ];
    if (!includeText) {
      return PdfExportInput(title: '', attachments: attachments);
    }

    final day = DateFormat.yMMMd();
    final subtitle = <String>[
      if (entry.tags.isNotEmpty) entry.tags.map(tagLabel).join(', '),
      if (entry.expiresAt != null)
        'Expires ${day.format(DateTime.fromMillisecondsSinceEpoch(entry.expiresAt!))}',
    ];

    final fields = <(String, String)>[];
    String? notes;
    final payload = entry.payload;
    switch (payload) {
      case ScalarNode(:final value):
        if (value.trim().isNotEmpty) notes = value.trim();
      case ListNode(:final items):
        final kept = items.where((i) => i.trim().isNotEmpty).toList();
        if (kept.isNotEmpty) notes = kept.map((i) => '•  ${i.trim()}').join('\n');
      case MapNode(:final entries):
        entries.forEach((key, child) {
          final label = key.replaceAll('​', '').trim();
          final String value = switch (child) {
            ChildScalarNode(:final value) => value.trim(),
            ChildListNode(:final items) =>
              items.where((i) => i.trim().isNotEmpty).map((i) => '•  ${i.trim()}').join('\n'),
          };
          if (value.isEmpty) return;
          fields.add((label, value));
        });
    }

    return PdfExportInput(
      title: entry.rootKey.trim().isEmpty ? 'Document' : entry.rootKey.trim(),
      subtitleParts: subtitle,
      fields: fields,
      notes: notes,
      attachments: attachments,
      footer: 'Exported from Vauleto on ${day.format(now ?? DateTime.now())}',
    );
  }

  static Uint8List _decodeDataUrl(String raw) =>
      base64Decode(raw.contains(',') ? raw.split(',').last : raw);

  /// Builds the PDF bytes on a background isolate (falls back to this
  /// isolate if that is not possible).
  static Future<Uint8List> build(PdfExportInput input) async {
    try {
      return await Isolate.run(() => buildSync(input));
    } on ArgumentError {
      // Input could not be sent to another isolate: build here instead.
      return buildSync(input);
    }
  }

  /// Builds the PDF bytes. Throws [StateError] when there is nothing to export.
  static Uint8List buildSync(PdfExportInput input) {
    if (input.regularFont != null) {
      try {
        return _build(input, useTrueType: true);
      } catch (e) {
        debugPrint('PDF export with system font failed, using built-in fonts: $e');
      }
    }
    return _build(input, useTrueType: false);
  }

  static const double _margin = 48;
  static const double _photoMargin = 24;

  static Uint8List _build(PdfExportInput input, {required bool useTrueType}) {
    final doc = PdfDocument();
    try {
      doc.pageSettings.size = PdfPageSize.a4;
      doc.pageSettings.margins.all = 0;
      doc.documentInformation.title = input.title.isEmpty ? 'Document' : input.title;
      doc.documentInformation.creator = 'Vauleto';
      doc.documentInformation.producer = 'Vauleto';

      var pages = 0;
      if (input.hasText) {
        _drawDetails(doc, input, useTrueType: useTrueType);
        pages++;
      }
      for (final a in input.attachments) {
        pages += a.isPdf ? _appendPdf(doc, a.bytes) : _appendPhoto(doc, a.bytes);
      }
      if (pages == 0) throw StateError('Nothing to export');
      return Uint8List.fromList(doc.saveSync());
    } finally {
      doc.dispose();
    }
  }

  static void _drawDetails(PdfDocument doc, PdfExportInput input, {required bool useTrueType}) {
    PdfFont font(double size, {bool bold = false}) {
      final ttf = bold ? (input.boldFont ?? input.regularFont) : input.regularFont;
      if (useTrueType && ttf != null) {
        return PdfTrueTypeFont(ttf, size, style: bold ? PdfFontStyle.bold : PdfFontStyle.regular);
      }
      return PdfStandardFont(PdfFontFamily.helvetica, size, style: bold ? PdfFontStyle.bold : PdfFontStyle.regular);
    }

    final titleFont = font(20, bold: true);
    final subtitleFont = font(10);
    final labelFont = font(9, bold: true);
    final valueFont = font(12);
    final monoFont = PdfStandardFont(PdfFontFamily.courier, 12);
    final smallFont = font(8);

    final ink = PdfSolidBrush(PdfColor(28, 28, 30));
    final muted = PdfSolidBrush(PdfColor(110, 110, 118));
    final rule = PdfPen(PdfColor(210, 210, 216), width: 0.75);

    final section = doc.sections!.add();
    section.pageSettings.size = PdfPageSize.a4;
    section.pageSettings.margins.all = _margin;
    var page = section.pages.add();
    final width = page.getClientSize().width;
    final format = PdfLayoutFormat(layoutType: PdfLayoutType.paginate, breakType: PdfLayoutBreakType.fitPage);
    var y = 0.0;

    void text(String s, PdfFont f, PdfBrush b, {double after = 0}) {
      if (s.isEmpty) return;
      final res = PdfTextElement(text: f is PdfStandardFont ? _latin1(s) : s, font: f, brush: b)
          .draw(page: page, bounds: Rect.fromLTWH(0, y, width, 0), format: format);
      if (res == null) return;
      page = res.page;
      y = res.bounds.bottom + after;
    }

    void spaceFor(double h) {
      if (y + h > page.getClientSize().height) {
        page = section.pages.add();
        y = 0;
      }
    }

    text(input.title, titleFont, ink, after: 4);
    if (input.subtitleParts.isNotEmpty) text(input.subtitleParts.join('  ·  '), subtitleFont, muted);
    y += 10;
    page.graphics.drawLine(rule, Offset(0, y), Offset(width, y));
    y += 14;

    for (final (label, value) in input.fields) {
      spaceFor(40); // keep a label with the start of its value
      if (label.isNotEmpty) text(label.toUpperCase(), labelFont, muted, after: 2);
      text(value, _looksNumeric(value) ? monoFont : valueFont, ink, after: 12);
    }

    final notes = input.notes?.trim();
    if (notes != null && notes.isNotEmpty) {
      if (input.fields.isNotEmpty) {
        spaceFor(40);
        text('NOTES', labelFont, muted, after: 4);
      }
      text(notes, valueFont, ink, after: 12);
    }

    final footer = input.footer;
    if (footer != null && footer.isNotEmpty) {
      spaceFor(30);
      y += 6;
      page.graphics.drawLine(rule, Offset(0, y), Offset(width, y));
      y += 6;
      text(footer, smallFont, muted);
    }
  }

  /// Numbers, codes and IDs read better in a fixed-width font.
  static bool _looksNumeric(String v) {
    final t = v.trim();
    if (t.length < 4 || t.contains('\n')) return false;
    final digits = RegExp(r'\d').allMatches(t).length;
    return RegExp(r'^[0-9A-Za-z \-/.+]+$').hasMatch(t) && digits * 2 >= t.replaceAll(' ', '').length;
  }

  /// One A4 page with the photo scaled to fit. Returns pages added.
  static int _appendPhoto(PdfDocument doc, Uint8List bytes) {
    final PdfBitmap bitmap;
    try {
      bitmap = PdfBitmap(_asJpegOrPng(bytes));
    } catch (e) {
      debugPrint('PDF export: skipped unreadable photo: $e');
      return 0;
    }
    final landscape = bitmap.width > bitmap.height;
    final section = doc.sections!.add();
    section.pageSettings.orientation = landscape ? PdfPageOrientation.landscape : PdfPageOrientation.portrait;
    section.pageSettings.size = PdfPageSize.a4;
    section.pageSettings.margins.all = _photoMargin;
    final page = section.pages.add();
    final area = page.getClientSize();
    final scale = [area.width / bitmap.width, area.height / bitmap.height].reduce((a, b) => a < b ? a : b);
    final w = bitmap.width * scale, h = bitmap.height * scale;
    page.graphics.drawImage(bitmap, Rect.fromLTWH((area.width - w) / 2, (area.height - h) / 2, w, h));
    return 1;
  }

  /// PdfBitmap reads JPEG and PNG; anything else is converted to JPEG.
  static List<int> _asJpegOrPng(Uint8List bytes) {
    final isJpeg = bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8;
    final isPng = bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47;
    if (isJpeg || isPng) return bytes;
    final decoded = img.decodeImage(bytes);
    if (decoded == null) throw const FormatException('Unknown image format');
    return img.encodeJpg(decoded, quality: 90);
  }

  /// Appends every page of [bytes] at its own size. Returns pages added; a
  /// PDF that can't be opened (damaged, password-protected) gets one notice
  /// page instead.
  static int _appendPdf(PdfDocument doc, Uint8List bytes) {
    PdfDocument? source;
    try {
      source = PdfDocument(inputBytes: bytes);
      var added = 0;
      for (var i = 0; i < source.pages.count; i++) {
        final src = source.pages[i];
        final size = src.size;
        if (size.width <= 0 || size.height <= 0) continue;
        final template = src.createTemplate();
        final section = doc.sections!.add();
        section.pageSettings.orientation =
            size.width > size.height ? PdfPageOrientation.landscape : PdfPageOrientation.portrait;
        section.pageSettings.size = size;
        section.pageSettings.margins.all = 0;
        section.pageSettings.rotate = src.rotation;
        final page = section.pages.add();
        page.graphics.drawPdfTemplate(template, Offset.zero, size);
        added++;
      }
      return added;
    } catch (e) {
      debugPrint('PDF export: attached PDF could not be read: $e');
      final section = doc.sections!.add();
      section.pageSettings.size = PdfPageSize.a4;
      section.pageSettings.margins.all = _margin;
      final page = section.pages.add();
      page.graphics.drawString(
        'An attached PDF could not be included (it may be damaged or password-protected).',
        PdfStandardFont(PdfFontFamily.helvetica, 12),
        brush: PdfSolidBrush(PdfColor(110, 110, 118)),
        bounds: Rect.fromLTWH(0, 0, page.getClientSize().width, 0),
      );
      return 1;
    } finally {
      source?.dispose();
    }
  }

  /// Characters beyond Latin-1 that the built-in PDF fonts can still show.
  static const String _winAnsiExtra = '•–—·‘’“”…€';

  static bool _beyondBuiltIn(int rune) => rune > 0xFF && !_winAnsiExtra.runes.contains(rune);

  /// The built-in fonts throw on anything else: show it as "?".
  static String _latin1(String s) =>
      s.runes.any(_beyondBuiltIn) ? String.fromCharCodes(s.runes.map((r) => _beyondBuiltIn(r) ? 0x3F : r)) : s;

  /// True when the text has characters the built-in PDF fonts (Latin-1 plus
  /// a few typographic marks) can't show.
  static bool needsUnicodeFont(PdfExportInput input) {
    bool beyond(String s) => s.runes.any(_beyondBuiltIn);
    return beyond(input.title) ||
        input.subtitleParts.any(beyond) ||
        input.fields.any((f) => beyond(f.$1) || beyond(f.$2)) ||
        beyond(input.notes ?? '');
  }

  /// Android's own fonts cover far more scripts than the PDF built-ins
  /// (Latin-1 only). Missing on other platforms and in tests: null.
  static Future<(Uint8List?, Uint8List?)> _systemFonts() async {
    Future<Uint8List?> read(String path) async {
      try {
        final f = File(path);
        return await f.exists() ? await f.readAsBytes() : null;
      } catch (_) {
        return null;
      }
    }

    if (!Platform.isAndroid) return (null, null);
    final regular = await read('/system/fonts/Roboto-Regular.ttf');
    final bold = await read('/system/fonts/Roboto-Bold.ttf');
    return (regular, bold);
  }

  /// Builds the PDF for [entry] and opens the share sheet. The temporary
  /// file is deleted afterwards (and by TempFiles.wipe at the latest).
  static Future<bool> share(
    VaultEntry entry, {
    required bool includeText,
    required Set<String> attachmentIds,
  }) async {
    final created = <File>[];
    try {
      final base = inputFor(entry, includeText: includeText, attachmentIds: attachmentIds);
      final fonts = needsUnicodeFont(base) ? await _systemFonts() : (null, null);
      final input = PdfExportInput(
        title: base.title,
        subtitleParts: base.subtitleParts,
        fields: base.fields,
        notes: base.notes,
        attachments: base.attachments,
        footer: base.footer,
        regularFont: fonts.$1,
        boldFont: fonts.$2,
      );
      final bytes = await build(input);
      final dir = await getTemporaryDirectory();
      final safe = entry.rootKey.replaceAll(RegExp(r'[^\w\s-]'), '').trim();
      final name = '${safe.isEmpty ? 'document' : safe}.pdf';
      final file = File('${dir.path}/$name');
      await file.writeAsBytes(bytes, flush: true);
      created.add(file);
      await AppLifecycleManager.runWithPickerIgnore(
        () => Share.shareXFiles(
          [XFile(file.path, mimeType: 'application/pdf', name: name)],
          subject: entry.rootKey,
        ),
      );
      return true;
    } catch (e) {
      debugPrint('Error exporting PDF: $e');
      return false;
    } finally {
      for (final f in created) {
        try {
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
  }
}
