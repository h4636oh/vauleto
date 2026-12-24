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
  guardian,
  gender,
  address,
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

  /// Other names the same field often goes by, best match first.
  List<String> get aliases => switch (kind) {
        FieldKind.aadhaar || FieldKind.voterId => ['ID number'],
        FieldKind.pan || FieldKind.gstin => ['Tax ID number'],
        FieldKind.passport => ['Passport number'],
        FieldKind.licence => ['Licence number'],
        FieldKind.vehicle => ['Registration number'],
        FieldKind.ifsc => ['IFSC / Routing'],
        FieldKind.iban || FieldKind.account => ['Account number'],
        FieldKind.card => ['Card number'],
        FieldKind.name => ['Name', 'Account holder', 'Card holder', 'Patient', 'Owner', 'Insured'],
        FieldKind.address => ['Address'],
        FieldKind.nationality => ['Nationality'],
        FieldKind.dob => ['Date of birth'],
        FieldKind.expiry => ['Expires', 'Valid till', 'Expiry', 'Insurance valid till', 'Warranty till'],
        FieldKind.issued => ['Issued'],
        FieldKind.date => ['Date'],
        FieldKind.policy => ['Policy number'],
        FieldKind.amount => ['Amount'],
        FieldKind.bloodGroup => ['Blood group'],
        FieldKind.guardian => [label],
        FieldKind.gender => ['Gender'],
        FieldKind.email || FieldKind.phone || FieldKind.labeled => const [],
      };

  @override
  String toString() => '$label: $value';
}

class DetectionResult {
  /// A short type id (passport, bank, …) when the document is recognised.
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
    final lines = rawLines.map(normalizeLine).where((l) => l.isNotEmpty).toList();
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

      // Names: "Name: X", "नाम / Name" then X on the next line, relatives.
      final latin = _latin(line);
      final latinPrev = i > 0 ? _latin(lines[i - 1]) : '';
      final rel = _relationLabel.firstMatch(latin);
      if (rel != null) {
        final value = latin.substring(rel.end).replaceFirst(RegExp(r'^\s*[:\-./]?\s*'), '');
        final label = _relationName(rel[0]!);
        if (_nameLike(value)) {
          add(DetectedField(FieldKind.guardian, label, _titleCase(value)));
        } else if (value.isEmpty && i + 1 < lines.length && _nameLike(_latin(lines[i + 1]))) {
          add(DetectedField(FieldKind.guardian, label, _titleCase(_latin(lines[i + 1]))));
        }
      } else {
        final nm = _nameLabel.firstMatch(latin);
        if (nm != null) {
          final value = latin.substring(nm.end).replaceFirst(RegExp(r'^\s*[:\-./]?\s*'), '');
          if (_nameLike(value)) add(DetectedField(FieldKind.name, 'Name', _titleCase(value)));
        } else if (_nameLabel.hasMatch(latinPrev) &&
            _latin(latinPrev).replaceFirst(_nameLabel, '').replaceAll(RegExp(r'[\s:\-./]'), '').isEmpty &&
            _nameLike(latin)) {
          add(DetectedField(FieldKind.name, 'Name', _titleCase(latin)));
        }
      }

      // Gender
      final g = RegExp(r'(?:^|[\s/:])(male|female|transgender)\b', caseSensitive: false).firstMatch(latin) ??
          RegExp(r'\b(?:sex|gender)\s*[:\-/]?\s*(m|f)\b', caseSensitive: false).firstMatch(latin);
      if (g != null && latin.length < 40) {
        final v = g[1]!.toLowerCase();
        add(DetectedField(FieldKind.gender, 'Gender',
            v.startsWith('t') ? 'Transgender' : (v.startsWith('f') ? 'Female' : 'Male')));
      }

      // Address: the label's line and the lines after it, up to the PIN code.
      final addr = RegExp(r'^(?:permanent\s+|present\s+|residential\s+)?address\b\s*[:\-]?\s*', caseSensitive: false)
          .firstMatch(latin);
      if (addr != null) {
        final parts = <String>[];
        final first = latin.substring(addr.end).trim();
        if (first.isNotEmpty) parts.add(first);
        for (var j = i + 1; j < lines.length && parts.length < 6; j++) {
          if (parts.isNotEmpty && RegExp(r'\b\d{6}\b').hasMatch(parts.last)) break;
          final next = _latin(lines[j]);
          if (next.isEmpty) continue;
          if (RegExp(r'^\d{4}\s?\d{4}\s?\d{4}$').hasMatch(next) ||
              RegExp(r'^[A-Za-z ]{2,20}:').hasMatch(next) ||
              RegExp(r'uidai|help@|www\.|1947').hasMatch(next.toLowerCase())) {
            break;
          }
          parts.add(next);
        }
        final value = parts.join(', ').replaceAll(RegExp(r',\s*,'), ',').replaceAll(RegExp(r'\s+'), ' ').trim();
        if (value.length >= 8) add(DetectedField(FieldKind.address, 'Address', value));
      }

      // Generic "Label: value" lines not covered above
      final kv = RegExp(r"^(\p{L}[\p{L}\p{M} ./()']{1,28}?)\s*[:：]\s*(.{1,60})$", unicode: true).firstMatch(line);
      if (kv != null) {
        final label = _titleCase(kv[1]!.trim());
        final value = kv[2]!.trim();
        final already = out.any((f) => f.value.replaceAll(' ', '') == value.replaceAll(' ', '') || value.contains(f.value));
        if (!already && value.isNotEmpty && !RegExp(r'^(name|date|dob|address|gender|sex)$', caseSensitive: false).hasMatch(label) &&
            !_nameLabel.hasMatch(kv[1]!) &&
            !_relationLabel.hasMatch(kv[1]!)) {
          add(DetectedField(FieldKind.labeled, label, value));
        }
      }
    }

    // --- Unlabelled names ------------------------------------------------
    if (!out.any((f) => f.kind == FieldKind.name)) {
      final name = _passportName(lines) ?? _nameNearAnchor(lines);
      if (name != null) add(DetectedField(FieldKind.name, 'Name', name));
    }

    // Several names/addresses in different scripts (Aadhaar prints both):
    // the Latin one fills the field, the others are kept alongside.
    for (final kind in const [FieldKind.name, FieldKind.address]) {
      final same = out.where((f) => f.kind == kind).toList();
      if (same.length < 2 || !same.any((f) => _isLatin(f.value))) continue;
      final primary = same.firstWhere((f) => _isLatin(f.value));
      for (final f in same) {
        if (identical(f, primary) || _isLatin(f.value)) continue;
        out[out.indexOf(f)] = DetectedField(FieldKind.labeled, '${f.label} (original script)', f.value);
      }
      out
        ..remove(primary)
        ..insert(out.indexWhere((f) => f.kind == kind).clamp(0, out.length), primary);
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
        FieldKind.name || FieldKind.guardian || FieldKind.gender || FieldKind.nationality => 2,
        FieldKind.address => 4,
        FieldKind.dob || FieldKind.issued || FieldKind.expiry || FieldKind.date => 3,
        FieldKind.amount || FieldKind.bloodGroup => 4,
        FieldKind.email || FieldKind.phone => 5,
        FieldKind.labeled => 6,
      };


  // ------------------------------------------------------ languages

  static bool _isLatin(String s) => !RegExp(r'[^\x00-\x7F\u00C0-\u024F\u1E00-\u1EFF]').hasMatch(s);

  /// Zero code points of each script's decimal digits (Devanagari, Bengali,
  /// Gurmukhi, Gujarati, Oriya, Tamil, Telugu, Kannada, Malayalam,
  /// Arabic-Indic, Extended Arabic-Indic, full width).
  static const _digitZeros = [
    0x0966, 0x09E6, 0x0A66, 0x0AE6, 0x0B66, 0x0BE6, 0x0C66, 0x0CE6, 0x0D66, 0x0660, 0x06F0, 0xFF10,
  ];

  static String _asciiDigits(String s) {
    final b = StringBuffer();
    for (final r in s.runes) {
      var out = r;
      for (final z in _digitZeros) {
        if (r >= z && r <= z + 9) {
          out = 0x30 + r - z;
          break;
        }
      }
      b.writeCharCode(out);
    }
    return b.toString();
  }

  /// Common ID-card labels in other languages, mapped to the English the
  /// rest of the detector understands. Longer phrases first.
  static const _labelTranslations = [
    // Hindi / Marathi (Devanagari)
    ('भारत का निर्वाचन आयोग', 'Election Commission of India'),
    ('निर्वाचन आयोग', 'Election Commission'),
    ('भारत सरकार', 'Government of India'),
    ('आयकर विभाग', 'Income Tax Department'),
    ('स्थायी लेखा संख्या', 'Permanent Account Number'),
    ('पिता का नाम', "Father's Name"),
    ('पति का नाम', "Husband's Name"),
    ('माता का नाम', "Mother's Name"),
    ('अभिभावक का नाम', "Guardian's Name"),
    ('निर्वाचक का नाम', "Elector's Name"),
    ('जन्म की तारीख', 'Date of Birth'),
    ('जन्म तिथि', 'Date of Birth'),
    ('जन्मतिथि', 'Date of Birth'),
    ('जन्म दिनांक', 'Date of Birth'),
    ('जन्म वर्ष', 'Year of Birth'),
    ('जारी करने की तिथि', 'Date of Issue'),
    ('जारी करने की तारीख', 'Date of Issue'),
    ('जारी करने की तिथी', 'Date of Issue'),
    ('समाप्ति तिथि', 'Expiry Date'),
    ('वैधता', 'Validity'),
    ('रक्त समूह', 'Blood Group'),
    ('राष्ट्रीयता', 'Nationality'),
    ('मोबाइल', 'Mobile'),
    ('नामांकन', 'Enrolment'),
    ('पत्ता', 'Address'),
    ('पता', 'Address'),
    ('लिंग', 'Gender'),
    ('पुरुष', 'Male'),
    ('महिला', 'Female'),
    ('स्त्री', 'Female'),
    ('नाम', 'Name'),
    ('नाव', 'Name'),
    // Spanish
    ('fecha de nacimiento', 'Date of Birth'),
    ('fecha de caducidad', 'Expiry Date'),
    ('fecha de vencimiento', 'Expiry Date'),
    ('válido hasta', 'Valid till'),
    ('valido hasta', 'Valid till'),
    ('fecha de expedición', 'Date of Issue'),
    ('fecha de expedicion', 'Date of Issue'),
    ('fecha de emisión', 'Date of Issue'),
    ('primer apellido', 'Surname'),
    ('apellidos', 'Surname'),
    ('apellido', 'Surname'),
    ('nombres', 'Given Names'),
    ('nombre', 'Given Names'),
    ('nacionalidad', 'Nationality'),
    ('domicilio', 'Address'),
    ('dirección', 'Address'),
    ('direccion', 'Address'),
    ('sexo', 'Sex'),
    ('masculino', 'Male'),
    ('femenino', 'Female'),
    // French
    ('date de naissance', 'Date of Birth'),
    ("date d'expiration", 'Expiry Date'),
    ('valable jusqu', 'Valid till'),
    ('date de délivrance', 'Date of Issue'),
    ('date de delivrance', 'Date of Issue'),
    ("nom d'usage", 'Surname'),
    ('prénoms', 'Given Names'),
    ('prénom', 'Given Names'),
    ('prenoms', 'Given Names'),
    ('prenom', 'Given Names'),
    ('nationalité', 'Nationality'),
    ('nationalite', 'Nationality'),
    ('adresse', 'Address'),
    ('sexe', 'Sex'),
    ('masculin', 'Male'),
    ('féminin', 'Female'),
    ('nom', 'Surname'),
    // German
    ('geburtsdatum', 'Date of Birth'),
    ('gültig bis', 'Valid till'),
    ('gultig bis', 'Valid till'),
    ('ablaufdatum', 'Expiry Date'),
    ('ausstellungsdatum', 'Date of Issue'),
    ('familienname', 'Surname'),
    ('nachname', 'Surname'),
    ('vornamen', 'Given Names'),
    ('vorname', 'Given Names'),
    ('staatsangehörigkeit', 'Nationality'),
    ('anschrift', 'Address'),
    ('geschlecht', 'Sex'),
    ('männlich', 'Male'),
    ('weiblich', 'Female'),
    // Italian / Portuguese
    ('data di nascita', 'Date of Birth'),
    ('data de nascimento', 'Date of Birth'),
    ('data di rilascio', 'Date of Issue'),
    ('data de emissão', 'Date of Issue'),
    ('data de emissao', 'Date of Issue'),
    ('scadenza', 'Expiry Date'),
    ('validade', 'Valid till'),
    ('cognome', 'Surname'),
    ('sobrenome', 'Surname'),
    ('nazionalità', 'Nationality'),
    ('nacionalidade', 'Nationality'),
    ('indirizzo', 'Address'),
    ('endereço', 'Address'),
    ('sesso', 'Sex'),
    ('nome', 'Given Names'),
    // Chinese / Japanese / Korean
    ('出生日期', 'Date of Birth'),
    ('生年月日', 'Date of Birth'),
    ('有効期限', 'Expiry Date'),
    ('有效期限', 'Expiry Date'),
    ('有效期至', 'Valid till'),
    ('签发日期', 'Date of Issue'),
    ('交付日', 'Date of Issue'),
    ('姓名', 'Name'),
    ('氏名', 'Name'),
    ('住址', 'Address'),
    ('地址', 'Address'),
    ('住所', 'Address'),
    ('性别', 'Sex'),
    ('性別', 'Sex'),
    ('国籍', 'Nationality'),
    ('생년월일', 'Date of Birth'),
    ('만료일', 'Expiry Date'),
    ('유효기간', 'Validity'),
    ('발급일', 'Date of Issue'),
    ('성명', 'Name'),
    ('이름', 'Name'),
    ('주소', 'Address'),
    ('국적', 'Nationality'),
    ('성별', 'Sex'),
  ];

  static final List<(RegExp, String)> _translators = [
    for (final (from, to) in _labelTranslations)
      (
        RegExp.escape(from).contains(RegExp(r'[a-z]'))
            ? RegExp('(?<![\\p{L}])${RegExp.escape(from)}(?![\\p{L}])', caseSensitive: false, unicode: true)
            : RegExp(RegExp.escape(from)),
        to,
      ),
  ];

  /// ASCII digits, collapsed spaces, foreign labels in English, and
  /// bilingual "Name / Name" pairs merged into one.
  static String normalizeLine(String raw) {
    var s = _asciiDigits(raw).replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.isEmpty) return s;
    for (final (re, to) in _translators) {
      if (re.hasMatch(s)) s = s.replaceAll(re, to);
    }
    s = s.replaceAllMapped(
      RegExp(r"([\p{L}' ]{2,}?)\s*/\s*\1(?![\p{L}])", caseSensitive: false, unicode: true),
      (m) => m[1]!,
    );
    return s.trim();
  }

  // ------------------------------------------------------------- names

  /// Drops Devanagari and other non-Latin script so bilingual labels like
  /// "नाम / Name" read as "Name".
  /// Labels are already translated by [normalizeLine]; this only trims
  /// stray punctuation around the text.
  static String _latin(String s) => s
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceFirst(RegExp(r'^[\s/|:.\-]+'), '')
      .trim();

  static final _nameLabel = RegExp(
    r"^(?:(?:full|holder'?s?|card ?holder'?s?|elector'?s?|applicant'?s?|customer|patient'?s?|insured'?s?|"
    r"student'?s?|candidate'?s?|account holder'?s?|member'?s?|employee'?s?)\s*)?name(?:\(s\))?"
    r"(?:\s+of\s+(?:the\s+)?(?:holder|applicant|insured|patient|account holder|card ?holder|candidate|student|member))?"
    r"(?!\s+of\b)(?=$|[\s:\-./])|^card ?holder\b|^account holder\b|^insured\b(?=\s*[:\-])|^patient\b(?=\s*[:\-])",
    caseSensitive: false,
  );

  static final _relationLabel = RegExp(
    r"^(?:(?:father|mother|husband|guardian|spouse)'?s?\s*(?:/\s*\w+'?s?\s*)?name|"
    r"s\s*/\s*o|d\s*/\s*o|w\s*/\s*o|c\s*/\s*o|s\s*/\s*d\s*/\s*w\s*/?\s*o(?:f)?|son of|daughter of|wife of|care of)\b",
    caseSensitive: false,
  );

  static String _relationName(String label) {
    final l = label.toLowerCase();
    if (l.startsWith('mother')) return "Mother's name";
    if (l.startsWith('husband') || l.startsWith('w') || l.startsWith('spouse')) return "Spouse's name";
    if (l.startsWith('guardian') || l.startsWith('c') || l.startsWith('s/d') || l.startsWith('s / d')) {
      return "Guardian's name";
    }
    return "Father's name";
  }

  static const _notNameWords = {
    'government', 'govt', 'india', 'of', 'the', 'republic', 'income', 'tax', 'department', 'card', 'number',
    'permanent', 'account', 'date', 'birth', 'dob', 'male', 'female', 'transgender', 'address', 'father',
    'mother', 'husband', 'signature', 'issue', 'issued', 'valid', 'validity', 'expiry', 'authority',
    'unique', 'identification', 'aadhaar', 'aadhar', 'enrolment', 'election', 'commission', 'identity',
    'passport', 'driving', 'licence', 'license', 'union', 'state', 'transport', 'bank', 'branch', 'ifsc',
    'nationality', 'indian', 'sex', 'gender', 'year', 'vid', 'download', 'help', 'www', 'mera', 'aam',
    'admi', 'adhikar', 'name', 'type', 'code', 'country', 'surname', 'given', 'place', 'blood', 'group',
    'policy', 'insurance', 'certificate', 'registration', 'vehicle', 'form', 'details', 'holder',
  };

  /// Looks like a person's name: 1–5 words of letters, no document words.
  static bool _nameLike(String s, {int minWords = 1}) {
    final t = s.trim();
    if (!RegExp(r"^\p{L}[\p{L}\p{M}.' ]{1,45}$", unicode: true).hasMatch(t)) return false;
    final words = t.split(RegExp(r'\s+')).where((w) => w.replaceAll('.', '').isNotEmpty).toList();
    if (words.length < minWords || words.length > 5) return false;
    if (words.every((w) => w.replaceAll('.', '').length <= 1)) return false;
    return !words.any((w) => _notNameWords.contains(w.toLowerCase().replaceAll(RegExp(r"[.']"), '')));
  }

  /// Passport data page: "Surname" / "Given Name(s)" with values below.
  static String? _passportName(List<String> lines) {
    String? surname;
    String? given;
    for (var i = 0; i < lines.length; i++) {
      final line = _latin(lines[i]);
      final next = i + 1 < lines.length ? _latin(lines[i + 1]) : '';
      String? valueFor(RegExp label) {
        final m = label.firstMatch(line);
        if (m == null) return null;
        final rest = line.substring(m.end).replaceFirst(RegExp(r'^[\s:\-./]+'), '').trim();
        if (rest.isNotEmpty) return _nameLike(rest) ? rest : null;
        return _nameLike(next) ? next : null;
      }

      surname ??= valueFor(RegExp(r'^surname\b', caseSensitive: false));
      given ??= valueFor(RegExp(r'^given\s*names?(?:\(s\))?', caseSensitive: false));
    }
    if (surname == null && given == null) return null;
    return _titleCase([given, surname].whereType<String>().join(' '));
  }

  /// IDs without a "Name" label (Aadhaar, old PAN): the name sits just above
  /// the date of birth / gender line, or just below the issuer header.
  static String? _nameNearAnchor(List<String> lines) {
    final anchors = RegExp(r'\b(dob|d\.o\.b|date of birth|year of birth|yob|birth)\b|(?:^|\W)(male|female)\b',
        caseSensitive: false);
    for (var i = 0; i < lines.length; i++) {
      if (!anchors.hasMatch(_latin(lines[i]))) continue;
      for (var j = i - 1; j >= 0 && j >= i - 3; j--) {
        final cand = _latin(lines[j]);
        if (cand.isEmpty) continue;
        if (_relationLabel.hasMatch(cand) || _nameLabel.hasMatch(cand)) break;
        if (_nameLike(cand, minWords: 2)) {
          // On old PAN cards the father's name sits between name and DOB.
          final above = j > 0 ? _latin(lines[j - 1]) : '';
          // Bilingual cards print the name twice; take the Latin one.
          if (!_isLatin(cand) && _isLatin(above) && _nameLike(above, minWords: 2)) return _titleCase(above);
          if (_isLatin(above) && _isLatin(cand) && _nameLike(above, minWords: 2) && j - 1 >= 0) {
            final header = j > 1 ? _latin(lines[j - 2]).toLowerCase() : '';
            if (header.contains('india') || header.contains('department')) return _titleCase(above);
          }
          return _titleCase(cand);
        }
      }
    }
    for (var i = 0; i < lines.length - 1; i++) {
      final l = _latin(lines[i]).toLowerCase();
      if (RegExp(r'govt\.? of india|government of india|income tax department').hasMatch(l)) {
        final cand = _latin(lines[i + 1]);
        if (_nameLike(cand, minWords: 2)) return _titleCase(cand);
      }
    }
    return null;
  }

  // ------------------------------------------------------------- dates

  /// Month by name or abbreviation: English, Spanish, French, German,
  /// Italian, Portuguese. Longer prefixes first (juin / juil).
  static const _monthPrefixes = [
    ('janv', 1), ('juin', 6), ('juil', 7), ('jan', 1), ('ene', 1), ('gen', 1),
    ('feb', 2), ('fev', 2), ('mar', 3), ('mrz', 3), ('apr', 4), ('abr', 4), ('avr', 4),
    ('may', 5), ('mai', 5), ('mag', 5), ('jun', 6), ('giu', 6), ('jul', 7), ('lug', 7),
    ('aug', 8), ('ago', 8), ('aou', 8), ('sep', 9), ('set', 9), ('oct', 10), ('okt', 10),
    ('ott', 10), ('out', 10), ('nov', 11), ('dec', 12), ('dic', 12), ('dez', 12),
  ];

  static int? _month(String word) {
    final w = _stripAccents(word.toLowerCase());
    if (w.length > 10) return null;
    for (final (p, m) in _monthPrefixes) {
      if (w.startsWith(p)) return m;
    }
    return null;
  }

  static String _stripAccents(String s) {
    const from = 'àáâãäåèéêëìíîïòóôõöùúûüçñ';
    const to = 'aaaaaaeeeeiiiiooooouuuucn';
    final b = StringBuffer();
    for (final ch in s.split('')) {
      final i = from.indexOf(ch);
      b.write(i >= 0 ? to[i] : ch);
    }
    return b.toString();
  }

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
    // 2030-12-31, 2030/12/31, 2030.12.31, 2030年12月31日, 2030. 12. 31.
    for (final m in RegExp(r'(?<!\d)((?:19|20)\d{2})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})(?!\d)').allMatches(line)) {
      final d = _safeDate(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
      if (d != null) found.add((m[0]!, d));
    }
    // 31 Dec 2030, 31-DEC-2030, Dec 31, 2030
    for (final m in RegExp(r'(?<!\d)(\d{1,2})[\s\-/.]*(\p{L}{3,})\.?[\s\-/,.]*((?:19|20)\d{2})', unicode: true).allMatches(line)) {
      final mon = _month(m[2]!);
      final d = mon == null ? null : _safeDate(int.parse(m[3]!), mon, int.parse(m[1]!));
      if (d != null) found.add((m[0]!, d));
    }
    for (final m in RegExp(r'(?<!\p{L})(\p{L}{3,})\.?\s+(\d{1,2}),?\s+((?:19|20)\d{2})', unicode: true).allMatches(line)) {
      final mon = _month(m[1]!);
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
