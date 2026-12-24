/// Turns barcodes found on scanned pages into fields, for the few kinds
/// whose content is a known structure:
///
/// * Aadhaar secure QR (a big decimal number holding gzip-compressed,
///   0xFF-separated fields) and the older Aadhaar XML QR.
/// * AAMVA PDF417 on North American driving licences and ID cards.
///
/// Anything else is ignored: raw barcode contents never become fields.
/// Pure Dart (dart:io only for gzip); nothing leaves the device.
library;

import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'document_type_detector.dart';
import 'field_detector.dart';

/// A barcode as read by the scanner, without any plugin types so parsing
/// can be tested.
class ScanBarcode {
  /// `qr`, `pdf417` or another symbology name.
  final String format;
  final String? text;
  final Uint8List? bytes;
  const ScanBarcode({required this.format, this.text, this.bytes});
}

/// What a barcode said, already as fields.
class BarcodeReading {
  final DocumentKind kind;
  final List<DetectedField> fields;
  final String? surname;
  const BarcodeReading(this.kind, this.fields, {this.surname});
}

class BarcodeFields {
  /// Readings for every barcode that parsed; others are dropped.
  static List<BarcodeReading> readAll(List<ScanBarcode> codes) => [
        for (final c in codes) ?read(c),
      ];

  static BarcodeReading? read(ScanBarcode code) {
    final text = code.text?.trim() ?? '';
    try {
      if (RegExp(r'^\d{100,}$').hasMatch(text)) return aadhaarSecure(text);
      if (text.contains('PrintLetterBarcodeData')) return aadhaarXml(text);
      if (text.startsWith('@') || text.contains('ANSI ') || text.contains('AAMVA')) return aamva(text);
    } catch (_) {
      // Malformed content: ignore it.
    }
    return null;
  }

  // ----------------------------------------------------------- Aadhaar

  /// UIDAI secure QR. The signature is not verified (that needs UIDAI's
  /// certificate); the fields are only offered for review.
  static BarcodeReading? aadhaarSecure(String digits) {
    var hex = BigInt.parse(digits).toRadixString(16);
    if (hex.length.isOdd) hex = '0$hex';
    final packed = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < packed.length; i++) {
      packed[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    final List<int> raw;
    try {
      raw = gzip.decode(packed);
    } catch (_) {
      return null;
    }
    // Text fields are separated by 0xFF; the photo and signature follow.
    final parts = <String>[];
    var start = 0;
    for (var i = 0; i < raw.length && parts.length < 20; i++) {
      if (raw[i] == 255) {
        parts.add(latin1.decode(raw.sublist(start, i)).trim());
        start = i + 1;
      }
    }
    // Version 2+ starts with "V2"; version 1 starts with the email/mobile flag.
    final o = parts.isNotEmpty && RegExp(r'^V\d$').hasMatch(parts.first) ? 1 : 0;
    if (parts.length < 16 + o) return null;
    String at(int i) => parts[i + o];
    final name = at(2), dob = at(3), gender = at(4), pin = at(10);
    if (!RegExp(r'^\d{2}[-/]\d{2}[-/]\d{4}$').hasMatch(dob) ||
        !RegExp(r'^[MFT]$').hasMatch(gender) ||
        !RegExp(r'^\d{6}$').hasMatch(pin) ||
        name.isEmpty) {
      return null;
    }
    final fields = <DetectedField>[
      DetectedField(FieldKind.name, 'Name', _titleCase(name)),
      ?_dob(dob),
      DetectedField(FieldKind.gender, 'Gender', _gender(gender)),
      ?_careOf(at(5)),
    ];
    // house, street, landmark, location, vtc, sub-district, district, state, pin
    final address = _address([at(8), at(13), at(7), at(9), at(15), at(14), at(6), at(12), pin]);
    if (address != null) fields.add(DetectedField(FieldKind.address, 'Address', address));
    return BarcodeReading(DocumentKind.aadhaar, fields);
  }

  /// Older Aadhaar cards: `<PrintLetterBarcodeData uid="…" name="…" …/>`.
  static BarcodeReading? aadhaarXml(String xml) {
    final attrs = <String, String>{
      for (final m in RegExp(r'''(\w+)\s*=\s*["']([^"']*)["']''').allMatches(xml)) m[1]!: m[2]!.trim(),
    };
    final fields = <DetectedField>[];
    final uid = (attrs['uid'] ?? '').replaceAll(RegExp(r'\s'), '');
    if (RegExp(r'^[2-9]\d{11}$').hasMatch(uid) && FieldDetector.verhoeffValid(uid)) {
      fields.add(DetectedField(FieldKind.aadhaar, 'Aadhaar number',
          '${uid.substring(0, 4)} ${uid.substring(4, 8)} ${uid.substring(8)}'));
    }
    final name = attrs['name'] ?? '';
    if (name.isNotEmpty) fields.add(DetectedField(FieldKind.name, 'Name', _titleCase(name)));
    final dob = _dob(attrs['dob'] ?? '');
    if (dob != null) {
      fields.add(dob);
    } else if (RegExp(r'^(19|20)\d{2}$').hasMatch(attrs['yob'] ?? '')) {
      fields.add(DetectedField(FieldKind.dob, 'Year of birth', attrs['yob']!));
    }
    final g = (attrs['gender'] ?? '').toUpperCase();
    if (g.isNotEmpty && 'MFT'.contains(g[0])) fields.add(DetectedField(FieldKind.gender, 'Gender', _gender(g[0])));
    final co = _careOf(attrs['co'] ?? '');
    if (co != null) fields.add(co);
    final address = _address([
      for (final k in const ['house', 'street', 'lm', 'loc', 'vtc', 'subdist', 'dist', 'state', 'pc']) attrs[k] ?? '',
    ]);
    if (address != null) fields.add(DetectedField(FieldKind.address, 'Address', address));
    if (fields.length < 2) return null;
    return BarcodeReading(DocumentKind.aadhaar, fields);
  }

  static DetectedField? _dob(String s) {
    final m = RegExp(r'^(\d{2})[-/](\d{2})[-/](\d{4})$').firstMatch(s) ??
        RegExp(r'^(\d{4})[-/](\d{2})[-/](\d{2})$').firstMatch(s);
    if (m == null) return null;
    final yearFirst = m[1]!.length == 4;
    final y = int.parse(yearFirst ? m[1]! : m[3]!);
    final mo = int.parse(m[2]!);
    final d = int.parse(yearFirst ? m[3]! : m[1]!);
    final date = _safeDate(y, mo, d);
    return date == null ? null : DetectedField(FieldKind.dob, 'Date of birth', _fmt(date), date: date);
  }

  static String _gender(String g) => switch (g) {
        'F' => 'Female',
        'T' => 'Transgender',
        _ => 'Male',
      };

  /// "S/O: Suresh Kumar" → Father's name.
  static DetectedField? _careOf(String co) {
    final m = RegExp(r'^\s*([SDWC])\s*/\s*O\s*[:\-]?\s*(.+)$', caseSensitive: false).firstMatch(co);
    if (m == null) {
      return co.trim().isEmpty ? null : DetectedField(FieldKind.guardian, 'Care of', _titleCase(co.trim()));
    }
    final label = switch (m[1]!.toUpperCase()) {
      'W' => "Spouse's name",
      'C' => 'Care of',
      _ => "Father's name",
    };
    return DetectedField(FieldKind.guardian, label, _titleCase(m[2]!.trim()));
  }

  static String? _address(List<String> parts) {
    final seen = <String>{};
    final kept = [
      for (final p in parts.map((p) => p.trim()))
        if (p.isNotEmpty && seen.add(p.toLowerCase())) p,
    ];
    return kept.length < 2 ? null : kept.join(', ');
  }

  // ------------------------------------------------------------- AAMVA

  /// AAMVA DL/ID PDF417: element ids such as DAQ (number), DCS (surname),
  /// DAC (first name), DBB (birth), DBA (expiry).
  static BarcodeReading? aamva(String text) {
    final ansi = text.indexOf('ANSI');
    final from = ansi < 0 ? 0 : ansi;
    final start = RegExp(r'(DL|ID)(?=D[A-Z]{2})').firstMatch(text.substring(from));
    if (start == null) return null;
    final isId = start[1] == 'ID';
    final body = text.substring(from + start.start + 2);
    final el = <String, String>{};
    for (final line in body.split(RegExp(r'[\n\r\x1e\x1d]+'))) {
      var l = line.trim();
      // A subfile's type comes right before its first element.
      if (RegExp(r'^(DL|ID)D[A-Z]{2}').hasMatch(l)) l = l.substring(2);
      final m = RegExp(r'^(D[A-Z]{2})(.*)$').firstMatch(l);
      if (m != null) el.putIfAbsent(m[1]!, () => m[2]!.trim());
    }
    if (el.length < 3) return null;

    String? v(String k) {
      final s = el[k];
      if (s == null || s.isEmpty || RegExp(r'^(NONE|UNAVL|unavl)$').hasMatch(s)) return null;
      return s;
    }

    var surname = v('DCS') ?? v('DAB');
    var given = [v('DAC') ?? v('DCT'), v('DAD')].whereType<String>().join(' ').replaceAll(',', ' ');
    if (surname == null && v('DAA') != null) {
      final parts = v('DAA')!.split(RegExp(r'[,$]')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
      if (parts.isNotEmpty) {
        surname = parts.first;
        given = parts.skip(1).join(' ');
      }
    }
    final fields = <DetectedField>[];
    final number = v('DAQ');
    if (number != null) {
      fields.add(isId
          ? DetectedField(FieldKind.idNumber, 'ID number', number)
          : DetectedField(FieldKind.licence, 'Licence number', number));
    }
    final full = [given, surname ?? ''].where((s) => s.trim().isNotEmpty).join(' ');
    if (full.isNotEmpty) fields.add(DetectedField(FieldKind.name, 'Name', _titleCase(full)));
    final dob = _aamvaDate(v('DBB'));
    if (dob != null) fields.add(DetectedField(FieldKind.dob, 'Date of birth', _fmt(dob), date: dob));
    final exp = _aamvaDate(v('DBA'));
    if (exp != null) fields.add(DetectedField(FieldKind.expiry, 'Expires', _fmt(exp), date: exp));
    final iss = _aamvaDate(v('DBD'));
    if (iss != null) fields.add(DetectedField(FieldKind.issued, 'Issued', _fmt(iss), date: iss));
    final sex = v('DBC');
    if (sex == '1' || sex == 'M') fields.add(const DetectedField(FieldKind.gender, 'Gender', 'Male'));
    if (sex == '2' || sex == 'F') fields.add(const DetectedField(FieldKind.gender, 'Gender', 'Female'));
    var zip = v('DAK')?.replaceAll(RegExp(r'[^0-9A-Z ]'), '');
    if (zip != null && RegExp(r'^\d{9}$').hasMatch(zip)) {
      zip = zip.endsWith('0000') ? zip.substring(0, 5) : '${zip.substring(0, 5)}-${zip.substring(5)}';
    }
    final cityLine = [v('DAI'), [v('DAJ'), zip].whereType<String>().join(' ')]
        .whereType<String>()
        .where((s) => s.isNotEmpty)
        .join(', ');
    final address = [v('DAG'), v('DAH'), cityLine].whereType<String>().where((s) => s.isNotEmpty).toList();
    if (address.length >= 2) fields.add(DetectedField(FieldKind.address, 'Address', address.join(', ')));
    if (fields.length < 2) return null;
    return BarcodeReading(isId ? DocumentKind.idCard : DocumentKind.drivingLicence, fields,
        surname: surname == null ? null : _titleCase(surname));
  }

  /// MMDDCCYY (US) or CCYYMMDD (Canada).
  static DateTime? _aamvaDate(String? s) {
    if (s == null || !RegExp(r'^\d{8}$').hasMatch(s)) return null;
    if (s.startsWith('19') || s.startsWith('20')) {
      final d = _safeDate(int.parse(s.substring(0, 4)), int.parse(s.substring(4, 6)), int.parse(s.substring(6, 8)));
      if (d != null) return d;
    }
    return _safeDate(int.parse(s.substring(4, 8)), int.parse(s.substring(0, 2)), int.parse(s.substring(2, 4)));
  }

  static DateTime? _safeDate(int y, int m, int d) {
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    final dt = DateTime(y, m, d);
    return dt.month == m ? dt : null;
  }

  static String _fmt(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  static String _titleCase(String s) => s
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');
}
