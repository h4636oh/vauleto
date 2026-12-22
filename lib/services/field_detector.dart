/// Finds useful fields (ID numbers, dates, account details…) in OCR text.
///
/// Everything runs on-device and is pure Dart so it can be unit tested.
library;

enum FieldKind {
  aadhaar,
  pan,
  gstin,
  passport,
  licence,
  vehicle,
  voterId,
  ifsc,
  iban,
  account,
  card,
  email,
  phone,
  name,
  nationality,
  dob,
  expiry,
  issued,
  date,
  policy,
  amount,
  bloodGroup,
  labeled,
}

class DetectedField {
  final FieldKind kind;
  final String label;
  final String value;

  /// Parsed date for date-like kinds.
  final DateTime? date;

  const DetectedField(this.kind, this.label, this.value, {this.date});

  /// Field names in templates this can fill, best match first.
  List<String> get templateLabels => switch (kind) {
        FieldKind.aadhaar || FieldKind.voterId => ['ID number'],
        FieldKind.pan || FieldKind.gstin => ['Tax ID number'],
        FieldKind.passport => ['Passport number'],
        FieldKind.licence => ['Licence number'],
        FieldKind.vehicle => ['Registration number'],
        FieldKind.ifsc => ['IFSC / Routing'],
        FieldKind.iban || FieldKind.account => ['Account number'],
        FieldKind.card => ['Card number'],
        FieldKind.name => ['Name', 'Account holder', 'Card holder', 'Patient', 'Owner', 'Insured'],
        FieldKind.nationality => ['Nationality'],
        FieldKind.dob => ['Date of birth'],
        FieldKind.expiry => ['Expires', 'Valid till', 'Expiry', 'Insurance valid till', 'Warranty till'],
        FieldKind.issued => ['Issued'],
        FieldKind.date => ['Date'],
        FieldKind.policy => ['Policy number'],
        FieldKind.amount => ['Amount'],
        FieldKind.bloodGroup => ['Blood group'],
        FieldKind.email || FieldKind.phone || FieldKind.labeled => const [],
      };

  @override
  String toString() => '$label: $value';
}

class DetectionResult {
  /// Matches an [EntryTemplate.id] when the document type is recognised.
  final String? documentType;
  final String? suggestedTitle;
  final List<DetectedField> fields;

  const DetectionResult({this.documentType, this.suggestedTitle, this.fields = const []});

  DateTime? get expiry => fields.where((f) => f.kind == FieldKind.expiry).firstOrNull?.date;
  bool get isEmpty => fields.isEmpty && suggestedTitle == null;
}

class FieldDetector {
  static DetectionResult detect(List<String> rawLines, {DateTime? now}) {
    final today = now ?? DateTime.now();
    final lines = rawLines.map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim()).where((l) => l.isNotEmpty).toList();
    final text = lines.join('\n');
    final lower = text.toLowerCase();

    final out = <DetectedField>[];
    final seen = <String>{};
    void add(DetectedField f) {
      final key = '${f.kind.name}|${f.value.replaceAll(RegExp(r'[\s-]'), '').toUpperCase()}';
      final valueKey = f.value.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
      if (seen.contains(key) || seen.contains('v|$valueKey')) return;
      seen
        ..add(key)
        ..add('v|$valueKey');
      out.add(f);
    }

    // --- Document type --------------------------------------------------
    String? type;
    String? title;
    final mrz = _parseMrz(lines, today);
    if (mrz.isNotEmpty || lower.contains('passport')) {
      type = 'passport';
      title = 'Passport';
    } else if (RegExp(r'aadhaar|aadhar|uidai|unique identification|आधार').hasMatch(lower)) {
      type = 'id';
      title = 'Aadhaar card';
    } else if (RegExp(r'income tax department|permanent account number').hasMatch(lower)) {
      type = 'tax';
      title = 'PAN card';
    } else if (RegExp(r'driving licen[cs]e|\bdl no\b').hasMatch(lower)) {
      type = 'licence';
      title = 'Driving licence';
    } else if (RegExp(r'registration certificate|chassis|engine no').hasMatch(lower)) {
      type = 'vehicle';
      title = 'Vehicle RC';
    } else if (RegExp(r'election commission|elector|voter').hasMatch(lower)) {
      type = 'id';
      title = 'Voter ID';
    } else if (RegExp(r'\bpolicy\b').hasMatch(lower) && RegExp(r'insur').hasMatch(lower)) {
      type = 'insurance';
      title = 'Insurance policy';
    } else if (RegExp(r'\b(invoice|receipt|bill no|tax invoice|grand total)\b').hasMatch(lower)) {
      type = 'receipt';
      title = 'Bill';
    } else if (RegExp(r'\b(ifsc|account no|a/c no|passbook)\b').hasMatch(lower)) {
      type = 'bank';
      title = 'Bank account';
    }

    out.addAll(mrz);
    for (final f in mrz) {
      seen.add('v|${f.value.replaceAll(RegExp(r'[\s-]'), '').toUpperCase()}');
    }

    // --- Strong patterns over the whole text -----------------------------
    for (final m in RegExp(r'(?<![\dA-Z])(\d{4})\s?(\d{4})\s?(\d{4})(?![\dA-Z])').allMatches(text)) {
      final digits = '${m[1]}${m[2]}${m[3]}';
      if (digits[0] != '0' && digits[0] != '1' && _verhoeff(digits)) {
        add(DetectedField(FieldKind.aadhaar, 'Aadhaar number', '${m[1]} ${m[2]} ${m[3]}'));
      }
    }
    for (final m in RegExp(r'\b\d{2}[A-Z]{5}\d{4}[A-Z][1-9A-Z]Z[0-9A-Z]\b').allMatches(text)) {
      add(DetectedField(FieldKind.gstin, 'GSTIN', m[0]!));
    }
    for (final m in RegExp(r'\b[A-Z]{3}[PCHFATBLJG][A-Z]\d{4}[A-Z]\b').allMatches(text)) {
      add(DetectedField(FieldKind.pan, 'PAN', m[0]!));
    }
    for (final m in RegExp(r'\b[A-Z]{4}0[A-Z0-9]{6}\b').allMatches(text)) {
      add(DetectedField(FieldKind.ifsc, 'IFSC', m[0]!));
    }
    for (final m in RegExp(r'\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){2,7}(?: ?[A-Z0-9]{1,4})?\b').allMatches(text)) {
      final compact = m[0]!.replaceAll(' ', '');
      if (compact.length >= 15 && _ibanValid(compact)) {
        add(DetectedField(FieldKind.iban, 'IBAN', _group(compact, 4)));
      }
    }
    for (final m in RegExp(r'(?<!\d)(?:\d[ -]?){12,18}\d(?!\d)').allMatches(text)) {
      final digits = m[0]!.replaceAll(RegExp(r'[ -]'), '');
      if (digits.length >= 13 && digits.length <= 19 && RegExp(r'^[2-6]').hasMatch(digits) && _luhn(digits)) {
        add(DetectedField(FieldKind.card, 'Card number', _group(digits, 4)));
      }
    }
    for (final m in RegExp(r'\b[A-Z]{3}\d{7}\b').allMatches(text)) {
      if (type == 'id' && title == 'Voter ID') add(DetectedField(FieldKind.voterId, 'Voter ID number', m[0]!));
    }
    for (final m in RegExp(r'\b([A-Z]{2})[ -]?(\d{2})[ -]?((?:19|20)\d{2})[ -]?(\d{7})\b').allMatches(text)) {
      add(DetectedField(FieldKind.licence, 'Licence number', '${m[1]}${m[2]} ${m[3]}${m[4]}'));
    }
    for (final m in RegExp(r'\b([A-Z]{2})[ -]?(\d{1,2})[ -]?([A-Z]{1,3})[ -]?(\d{4})\b').allMatches(text)) {
      if (_stateCodes.contains(m[1])) {
        add(DetectedField(FieldKind.vehicle, 'Registration number', '${m[1]} ${m[2]} ${m[3]} ${m[4]}'));
      }
    }
    if (type == 'passport') {
      for (final m in RegExp(r'\b[A-Z][0-9]{7}\b').allMatches(text)) {
        add(DetectedField(FieldKind.passport, 'Passport number', m[0]!));
      }
    }
    for (final m in RegExp(r'[\w.+-]+@[\w-]+\.[\w.-]+').allMatches(text)) {
      add(DetectedField(FieldKind.email, 'Email', m[0]!.toLowerCase()));
    }
    for (final m in RegExp(r'(?<![\d+])(?:\+91[ -]?|0)?([6-9]\d{4})[ -]?(\d{5})(?!\d)').allMatches(text)) {
      add(DetectedField(FieldKind.phone, 'Phone', '${m[1]}${m[2]}'));
    }
    for (final m in RegExp(r'\+(?!91)\d{1,3}[ -]?\d(?:[ -]?\d){6,13}').allMatches(text)) {
      add(DetectedField(FieldKind.phone, 'Phone', m[0]!.trim()));
    }

    // --- Line-by-line with labels (same line or the line above) ----------
    var genericDates = 0;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final l = line.toLowerCase();
      final prev = i > 0 ? lines[i - 1].toLowerCase() : '';
      final context = '$prev $l';

      // Dates
      for (final d in _findDates(line, today)) {
        final kind = _dateKind(l, prev);
        if (kind == FieldKind.date) {
          if (genericDates++ > 0) continue;
        }
        final label = switch (kind) {
          FieldKind.dob => 'Date of birth',
          FieldKind.expiry => 'Expires',
          FieldKind.issued => 'Issued',
          _ => 'Date',
        };
        add(DetectedField(kind, label, d.$1, date: d.$2));
      }
      final yob = RegExp(r'(year of birth|yob)\D{0,6}((?:19|20)\d{2})').firstMatch(l);
      if (yob != null) add(DetectedField(FieldKind.dob, 'Year of birth', yob[2]!));

      // Account number
      final acc = RegExp(r'(?:a/?c|account|acct)\.?\s*(?:no|number|num)?\.?\s*[:\-]?\s*(\d[\d ]{7,20}\d)').firstMatch(l);
      if (acc != null) {
        add(DetectedField(FieldKind.account, 'Account number', acc[1]!.replaceAll(' ', '')));
      } else if (RegExp(r'(account|a/c)\s*(no|number)').hasMatch(prev) && RegExp(r'^\d{9,18}$').hasMatch(line.replaceAll(' ', ''))) {
        add(DetectedField(FieldKind.account, 'Account number', line.replaceAll(' ', '')));
      }

      // Policy number
      final pol = RegExp(r'policy\s*(?:no|number|#)?\.?\s*[:\-]?\s*([A-Z0-9][A-Z0-9/\-]{5,})', caseSensitive: false).firstMatch(line);
      if (pol != null && RegExp(r'\d').hasMatch(pol[1]!)) {
        add(DetectedField(FieldKind.policy, 'Policy number', pol[1]!.toUpperCase()));
      }

      // Amount
      final amt = RegExp(r'(grand total|total amount|amount due|net amount|total)\b[^\d₹$€£]{0,12}?((?:₹|rs\.?|inr|\$|€|£)?\s*[\d,]+(?:\.\d{1,2})?)', caseSensitive: false).firstMatch(line);
      if (amt != null && RegExp(r'\d').hasMatch(amt[2]!)) {
        add(DetectedField(FieldKind.amount, 'Amount', amt[2]!.trim()));
      }

      // Blood group
      final bg = RegExp(r'blood\s*(?:group|grp)?\W{0,4}(AB|A|B|O)\s*(\+|-|\+ve|-ve|positive|negative)', caseSensitive: false).firstMatch(line);
      if (bg != null) {
        final sign = bg[2]!.toLowerCase().startsWith('+') || bg[2]!.toLowerCase().startsWith('p') ? '+' : '-';
        add(DetectedField(FieldKind.bloodGroup, 'Blood group', '${bg[1]!.toUpperCase()}$sign'));
      }

      // Name
      final name = RegExp(r"^(?:name|full name|holder'?s? name|card ?holder)\s*[:\-/]?\s*([A-Za-z][A-Za-z .']{2,})$", caseSensitive: false).firstMatch(line);
      if (name != null) {
        add(DetectedField(FieldKind.name, 'Name', _titleCase(name[1]!)));
      } else if (RegExp(r'^(name|नाम)\b.{0,6}$').hasMatch(prev) &&
          RegExp(r"^[A-Za-z][A-Za-z .']{2,40}$").hasMatch(line) &&
          !context.contains('father')) {
        add(DetectedField(FieldKind.name, 'Name', _titleCase(line)));
      }

      // Generic "Label: value" lines not covered above
      final kv = RegExp(r'^([A-Za-z][A-Za-z ./()]{1,28}?)\s*[:：]\s*(.{1,60})$').firstMatch(line);
      if (kv != null) {
        final label = _titleCase(kv[1]!.trim());
        final value = kv[2]!.trim();
        final already = out.any((f) => f.value.replaceAll(' ', '') == value.replaceAll(' ', '') || value.contains(f.value));
        if (!already && value.isNotEmpty && !RegExp(r'^(name|date|dob)$', caseSensitive: false).hasMatch(label)) {
          add(DetectedField(FieldKind.labeled, label, value));
        }
      }
    }

    // Stable order: identifiers first, then people, dates, the rest.
    out.sort((a, b) => _rank(a.kind).compareTo(_rank(b.kind)));
    return DetectionResult(documentType: type, suggestedTitle: title, fields: out);
  }

  static int _rank(FieldKind k) => switch (k) {
        FieldKind.aadhaar ||
        FieldKind.pan ||
        FieldKind.passport ||
        FieldKind.licence ||
        FieldKind.vehicle ||
        FieldKind.voterId ||
        FieldKind.gstin ||
        FieldKind.policy ||
        FieldKind.card ||
        FieldKind.account ||
        FieldKind.iban =>
          0,
        FieldKind.ifsc => 1,
        FieldKind.name || FieldKind.nationality => 2,
        FieldKind.dob || FieldKind.issued || FieldKind.expiry || FieldKind.date => 3,
        FieldKind.amount || FieldKind.bloodGroup => 4,
        FieldKind.email || FieldKind.phone => 5,
        FieldKind.labeled => 6,
      };

  // ------------------------------------------------------------- dates

  static const _months = {
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
    'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
  };

  static FieldKind _dateKind(String line, String prev) {
    bool has(RegExp r) => r.hasMatch(line) || (!_anyDateLabel.hasMatch(line) && r.hasMatch(prev));
    if (has(RegExp(r'expir|valid\s*(till|upto|up to|thru|through|until)|validity|\bexp\b|\bvalid to\b|warranty'))) {
      return FieldKind.expiry;
    }
    if (has(RegExp(r'birth|\bdob\b|d\.o\.b|जन्म'))) return FieldKind.dob;
    if (has(RegExp(r'issue|\bdoi\b|date of reg'))) return FieldKind.issued;
    return FieldKind.date;
  }

  static final _anyDateLabel = RegExp(r'expir|valid|birth|dob|issue|date');

  /// Returns (display text, parsed date) for each date in [line].
  static List<(String, DateTime)> _findDates(String line, DateTime today) {
    final found = <(String, DateTime)>[];
    // 31/12/2030, 31-12-2030, 31.12.2030
    for (final m in RegExp(r'(?<!\d)(\d{1,2})[/\-.](\d{1,2})[/\-.]((?:19|20)\d{2})(?!\d)').allMatches(line)) {
      final d = _safeDate(int.parse(m[3]!), int.parse(m[2]!), int.parse(m[1]!));
      if (d != null) found.add((m[0]!, d));
    }
    // 2030-12-31
    for (final m in RegExp(r'(?<!\d)((?:19|20)\d{2})-(\d{1,2})-(\d{1,2})(?!\d)').allMatches(line)) {
      final d = _safeDate(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
      if (d != null) found.add((m[0]!, d));
    }
    // 31 Dec 2030, 31-DEC-2030, Dec 31, 2030
    for (final m in RegExp(r'(?<!\d)(\d{1,2})[\s\-/]*([A-Za-z]{3})[A-Za-z]*[\s\-/,]*((?:19|20)\d{2})', caseSensitive: false).allMatches(line)) {
      final mon = _months[m[2]!.toLowerCase()];
      final d = mon == null ? null : _safeDate(int.parse(m[3]!), mon, int.parse(m[1]!));
      if (d != null) found.add((m[0]!, d));
    }
    for (final m in RegExp(r'\b([A-Za-z]{3})[A-Za-z]*\s+(\d{1,2}),?\s+((?:19|20)\d{2})', caseSensitive: false).allMatches(line)) {
      final mon = _months[m[1]!.toLowerCase()];
      final d = mon == null ? null : _safeDate(int.parse(m[3]!), mon, int.parse(m[2]!));
      if (d != null) found.add((m[0]!, d));
    }
    // 12/2030 (cards, licences: month/year)
    if (found.isEmpty) {
      for (final m in RegExp(r'(?<![\d/])(0[1-9]|1[0-2])\s?/\s?((?:20)?\d{2})(?![\d/])').allMatches(line)) {
        var y = int.parse(m[2]!);
        if (y < 100) y += 2000;
        final d = DateTime(y, int.parse(m[1]!) + 1, 0); // last day of month
        found.add((m[0]!, d));
      }
    }
    return found;
  }

  static DateTime? _safeDate(int y, int m, int d) {
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    final dt = DateTime(y, m, d);
    if (dt.month != m) return null;
    return dt;
  }

  // -------------------------------------------------------------- MRZ

  /// ICAO 9303 TD3 (passport) machine readable zone.
  static List<DetectedField> _parseMrz(List<String> lines, DateTime today) {
    final cleaned = lines.map((l) => l.replaceAll(' ', '').toUpperCase().replaceAll('«', '<')).toList();
    for (var i = 0; i < cleaned.length - 1; i++) {
      final l1 = cleaned[i];
      final l2 = cleaned[i + 1];
      if (!RegExp(r'^P[A-Z<][A-Z<]{3}[A-Z<]{20,}$').hasMatch(l1)) continue;
      if (!RegExp(r'^[A-Z0-9<]{28,44}$').hasMatch(l2)) continue;
      final out = <DetectedField>[];
      final number = l2.substring(0, 9).replaceAll('<', '');
      if (number.isNotEmpty) out.add(DetectedField(FieldKind.passport, 'Passport number', number));
      final names = l1.substring(5).split('<<');
      final surname = names.first.replaceAll('<', ' ').trim();
      final given = names.length > 1 ? names[1].replaceAll('<', ' ').trim() : '';
      final full = _titleCase('$given $surname'.trim());
      if (full.isNotEmpty) out.add(DetectedField(FieldKind.name, 'Name', full));
      final nat = l2.substring(10, 13).replaceAll('<', '');
      if (nat.length == 3) out.add(DetectedField(FieldKind.nationality, 'Nationality', nat));
      final dob = _mrzDate(l2.substring(13, 19), today, past: true);
      if (dob != null) out.add(DetectedField(FieldKind.dob, 'Date of birth', _fmt(dob), date: dob));
      if (l2.length >= 27) {
        final exp = _mrzDate(l2.substring(21, 27), today, past: false);
        if (exp != null) out.add(DetectedField(FieldKind.expiry, 'Expires', _fmt(exp), date: exp));
      }
      return out;
    }
    return const [];
  }

  static DateTime? _mrzDate(String yymmdd, DateTime today, {required bool past}) {
    if (!RegExp(r'^\d{6}$').hasMatch(yymmdd)) return null;
    final yy = int.parse(yymmdd.substring(0, 2));
    final mm = int.parse(yymmdd.substring(2, 4));
    final dd = int.parse(yymmdd.substring(4, 6));
    final century = past ? (yy > today.year % 100 ? 1900 : 2000) : 2000;
    return _safeDate(century + yy, mm, dd);
  }

  static String _fmt(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

  // -------------------------------------------------------- checksums

  static const _vd = [
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [1, 2, 3, 4, 0, 6, 7, 8, 9, 5],
    [2, 3, 4, 0, 1, 7, 8, 9, 5, 6], [3, 4, 0, 1, 2, 8, 9, 5, 6, 7],
    [4, 0, 1, 2, 3, 9, 5, 6, 7, 8], [5, 9, 8, 7, 6, 0, 4, 3, 2, 1],
    [6, 5, 9, 8, 7, 1, 0, 4, 3, 2], [7, 6, 5, 9, 8, 2, 1, 0, 4, 3],
    [8, 7, 6, 5, 9, 3, 2, 1, 0, 4], [9, 8, 7, 6, 5, 4, 3, 2, 1, 0],
  ];
  static const _vp = [
    [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], [1, 5, 7, 6, 2, 8, 3, 0, 9, 4],
    [5, 8, 0, 3, 7, 9, 6, 1, 4, 2], [8, 9, 1, 6, 0, 4, 3, 5, 2, 7],
    [9, 4, 5, 3, 1, 2, 6, 8, 7, 0], [4, 2, 8, 6, 5, 7, 3, 9, 0, 1],
    [2, 7, 9, 3, 8, 0, 6, 4, 1, 5], [7, 0, 4, 6, 9, 1, 3, 2, 5, 8],
  ];

  static bool _verhoeff(String digits) {
    var c = 0;
    final rev = digits.split('').reversed.map(int.parse).toList();
    for (var i = 0; i < rev.length; i++) {
      c = _vd[c][_vp[i % 8][rev[i]]];
    }
    return c == 0;
  }

  static bool _luhn(String digits) {
    var sum = 0;
    var alt = false;
    for (var i = digits.length - 1; i >= 0; i--) {
      var n = digits.codeUnitAt(i) - 48;
      if (alt) {
        n *= 2;
        if (n > 9) n -= 9;
      }
      sum += n;
      alt = !alt;
    }
    return sum % 10 == 0;
  }

  static bool _ibanValid(String iban) {
    final moved = iban.substring(4) + iban.substring(0, 4);
    var rem = 0;
    for (final ch in moved.split('')) {
      final code = ch.codeUnitAt(0);
      final v = code >= 65 ? (code - 55).toString() : ch;
      for (final d in v.split('')) {
        rem = (rem * 10 + int.parse(d)) % 97;
      }
    }
    return rem == 1;
  }

  static String _group(String s, int n) {
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && i % n == 0) b.write(' ');
      b.write(s[i]);
    }
    return b.toString();
  }

  static String _titleCase(String s) => s
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');

  static const _stateCodes = {
    'AN', 'AP', 'AR', 'AS', 'BR', 'CH', 'CG', 'DD', 'DL', 'DN', 'GA', 'GJ', 'HP', 'HR', 'JH', 'JK',
    'KA', 'KL', 'LA', 'LD', 'MH', 'ML', 'MN', 'MP', 'MZ', 'NL', 'OD', 'OR', 'PB', 'PY', 'RJ', 'SK',
    'TN', 'TR', 'TS', 'UK', 'UP', 'WB', 'BH',
  };
}
