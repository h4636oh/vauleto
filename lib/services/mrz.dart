/// Reads the machine readable zone (ICAO 9303) of passports (TD3) and ID
/// cards (TD1, TD2) from OCR lines.
///
/// OCR of the OCR-B font is often slightly off: `<` comes back as `«`, `(`,
/// `K` or gets dropped, O and 0 or I and 1 swap places, spaces appear. The
/// parser fixes characters by what each position may hold, re-aligns lines
/// by stretching or shrinking their filler runs, and validates every field
/// it can with the check digits.
///
/// Pure Dart; nothing leaves the device.
library;

enum MrzFormat { td1, td2, td3 }

class MrzResult {
  final MrzFormat format;

  /// Document code, e.g. `P`, `PP`, `I`, `ID`, `AC`, `V`.
  final String documentCode;
  final String issuingState;
  final String documentNumber;
  final String surname;
  final String givenNames;
  final String nationality;
  final DateTime? birthDate;
  final DateTime? expiryDate;

  /// `M`, `F`, or null when unspecified.
  final String? sex;

  final bool documentNumberValid;
  final bool birthDateValid;
  final bool expiryDateValid;
  final bool compositeValid;

  /// The cleaned MRZ lines as parsed.
  final List<String> lines;

  /// Indexes of the input lines the MRZ was read from.
  final List<int> sourceLines;

  const MrzResult({
    required this.format,
    required this.documentCode,
    required this.issuingState,
    required this.documentNumber,
    required this.surname,
    required this.givenNames,
    required this.nationality,
    required this.birthDate,
    required this.expiryDate,
    required this.sex,
    required this.documentNumberValid,
    required this.birthDateValid,
    required this.expiryDateValid,
    required this.compositeValid,
    required this.lines,
    required this.sourceLines,
  });

  /// Every check digit passed.
  bool get isValid => documentNumberValid && birthDateValid && expiryDateValid && compositeValid;

  int get validChecks =>
      [documentNumberValid, birthDateValid, expiryDateValid, compositeValid].where((v) => v).length;

  bool get isPassport => documentCode.startsWith('P');

  /// "Given Names Surname" in title case.
  String get fullName => _titleCase([givenNames, surname].where((s) => s.isNotEmpty).join(' '));

  @override
  String toString() => '${format.name} $documentCode $issuingState $documentNumber $surname/$givenNames '
      '$nationality $birthDate $expiryDate $sex valid=$isValid';
}

class Mrz {
  static const _lengths = {MrzFormat.td1: 30, MrzFormat.td2: 36, MrzFormat.td3: 44};

  /// The best-looking MRZ in [rawLines], or null.
  static MrzResult? find(List<String> rawLines, {DateTime? now}) {
    final today = now ?? DateTime.now();
    // (cleaned text, source index) for lines that look like MRZ.
    final cands = <(String, int)>[];
    for (var i = 0; i < rawLines.length; i++) {
      for (final piece in _splitMerged(_candidate(rawLines[i]))) {
        cands.add((piece, i));
      }
    }
    if (cands.length < 2) return null;

    MrzResult? best;
    var bestScore = -1;
    void consider(MrzResult? r) {
      if (r == null) return;
      final score = r.validChecks * 10 + (r.birthDate != null ? 2 : 0) + (r.expiryDate != null ? 2 : 0);
      if (score > bestScore) {
        best = r;
        bestScore = score;
      }
    }

    for (var i = 0; i < cands.length - 1; i++) {
      final a = cands[i], b = cands[i + 1];
      final avg2 = (a.$1.length + b.$1.length) / 2;
      final src2 = [a.$2, b.$2];
      if ((avg2 - 44).abs() <= 6) consider(_td3(a.$1, b.$1, today, src2));
      if ((avg2 - 36).abs() <= 5) consider(_td2(a.$1, b.$1, today, src2));
      if (i + 2 < cands.length) {
        final c = cands[i + 2];
        final avg3 = (a.$1.length + b.$1.length + c.$1.length) / 3;
        if ((avg3 - 30).abs() <= 4) consider(_td1(a.$1, b.$1, c.$1, today, [a.$2, b.$2, c.$2]));
      }
    }
    return best;
  }

  // ------------------------------------------------------------ cleaning

  /// Cleaned MRZ text when [raw] could be an MRZ line, else null.
  static String? _candidate(String raw) {
    final compact = raw.replaceAll(RegExp(r'\s+'), '');
    if (compact.length < 24) return null;
    // MRZ is upper case only; real text lines have lower case.
    if (RegExp(r'[a-z]').allMatches(compact).length > 2) return null;
    final up = compact
        .toUpperCase()
        .replaceAll('«', '<<')
        .replaceAll('»', '<<')
        .replaceAll(RegExp(r'[‹〈＜(\[{]'), '<');
    final ok = RegExp(r'[A-Z0-9<]').allMatches(up).length;
    if (ok < up.length * 0.9) return null;
    final cleaned = up.replaceAll(RegExp(r'[^A-Z0-9<]'), '');
    // Needs filler or a run of digits to be MRZ-ish at all.
    if (!cleaned.contains('<') && !RegExp(r'\d{6}').hasMatch(cleaned)) return null;
    return cleaned;
  }

  /// Two or three MRZ lines read as one.
  static List<String> _splitMerged(String? s) {
    if (s == null) return const [];
    for (final (len, n) in const [(44, 2), (36, 2), (30, 3), (30, 2)]) {
      if ((s.length - len * n).abs() <= 1 && s.length > 50) {
        return [for (var k = 0; k < n; k++) s.substring(k * len, k == n - 1 ? s.length : (k + 1) * len)];
      }
    }
    return [s];
  }

  /// Brings [s] to [len] by widening or narrowing its longest filler run
  /// (dropped or doubled `<` are the usual OCR slips), else at the end.
  static String _fit(String s, int len) {
    var out = s;
    while (out.length != len) {
      final runs = RegExp(r'<+').allMatches(out).toList();
      if (out.length < len) {
        if (runs.isEmpty) {
          out = out.padRight(len, '<');
        } else {
          final r = runs.reduce((a, b) => b.end - b.start >= a.end - a.start ? b : a);
          out = out.replaceRange(r.start, r.start, '<');
        }
      } else {
        final r = runs.isEmpty ? null : runs.reduce((a, b) => b.end - b.start >= a.end - a.start ? b : a);
        if (r == null || r.end - r.start < 2) {
          out = out.substring(0, len);
        } else {
          out = out.replaceRange(r.start, r.start + 1, '');
        }
      }
    }
    return out;
  }

  static const _toDigit = {
    'O': '0', 'Q': '0', 'D': '0', 'U': '0', 'I': '1', 'L': '1', 'J': '1',
    'Z': '2', 'S': '5', 'G': '6', 'T': '7', 'B': '8',
  };
  static const _toLetter = {'0': 'O', '1': 'I', '2': 'Z', '5': 'S', '6': 'G', '8': 'B', '4': 'A'};

  /// Positions that can only be digits.
  static String _digits(String s) => s.split('').map((c) => _toDigit[c] ?? c).join();

  /// Positions that can only be letters or filler.
  static String _letters(String s) => s.split('').map((c) => _toLetter[c] ?? c).join();

  // ---------------------------------------------------------- check digit

  static int _value(String c) {
    final u = c.codeUnitAt(0);
    if (u >= 48 && u <= 57) return u - 48;
    if (u >= 65 && u <= 90) return u - 55;
    return 0; // '<'
  }

  /// ICAO 9303 check digit of [data] (weights 7, 3, 1).
  static int checkDigit(String data) {
    const w = [7, 3, 1];
    var sum = 0;
    for (var i = 0; i < data.length; i++) {
      sum += _value(data[i]) * w[i % 3];
    }
    return sum % 10;
  }

  static bool _checks(String data, String check) {
    if (check == '<') return data.replaceAll('<', '').isEmpty || checkDigit(data) == 0;
    return RegExp(r'^\d$').hasMatch(check) && checkDigit(data) == int.parse(check);
  }

  /// [raw] as read, or a variant with one O/0-style swap that passes
  /// [check] and that [confirm] (the composite check) also accepts. A
  /// random wrong number passes one check digit one time in ten, so only
  /// swaps that make the number more regular are tried. When
  /// several variants pass, the one that mixes letters and digits least
  /// wins; a tie keeps the number as read.
  static (String, bool) _fixAlnum(String raw, String check, bool Function(String) confirm) {
    if (_checks(raw, check)) return (raw, true);
    const swap = {'O': '0', '0': 'O', 'Q': '0', 'D': '0', 'I': '1', '1': 'I', 'L': '1', 'S': '5', '5': 'S',
      'B': '8', '8': 'B', 'Z': '2', '2': 'Z', 'G': '6', '6': 'G'};
    final passing = <String>[];
    for (var i = 0; i < raw.length; i++) {
      final to = swap[raw[i]];
      if (to == null) continue;
      final v = raw.replaceRange(i, i + 1, to);
      if (_checks(v, check) && confirm(v)) passing.add(v);
    }
    if (passing.isEmpty) return (raw, false);
    int mixes(String s) {
      var n = 0;
      for (var i = 1; i < s.length; i++) {
        if (s[i] == '<' || s[i - 1] == '<') continue;
        if (RegExp(r'\d').hasMatch(s[i]) != RegExp(r'\d').hasMatch(s[i - 1])) n++;
      }
      return n;
    }

    // Only swaps that make the number more regular (a letter inside a run
    // of digits or the reverse) look like misreads.
    passing.removeWhere((v) => mixes(v) >= mixes(raw));
    if (passing.isEmpty) return (raw, false);
    passing.sort((a, b) => mixes(a).compareTo(mixes(b)));
    if (passing.length > 1 && mixes(passing[0]) == mixes(passing[1])) return (raw, false);
    return (passing.first, true);
  }


  // ---------------------------------------------------------------- dates

  static DateTime? _date(String yymmdd, DateTime today, {required bool birth}) {
    if (!RegExp(r'^\d{6}$').hasMatch(yymmdd)) return null;
    final yy = int.parse(yymmdd.substring(0, 2));
    final mm = int.parse(yymmdd.substring(2, 4));
    final dd = int.parse(yymmdd.substring(4, 6));
    int year;
    if (birth) {
      year = (yy > today.year % 100 ? 1900 : 2000) + yy;
    } else {
      year = 2000 + yy;
      if (year > today.year + 50) year -= 100;
    }
    if (mm < 1 || mm > 12 || dd < 1 || dd > 31) return null;
    final d = DateTime(year, mm, dd);
    return d.month == mm ? d : null;
  }

  // ---------------------------------------------------------------- names

  static (String, String) _names(String field) {
    final f = _letters(field);
    final sep = f.indexOf('<<');
    final surnamePart = sep < 0 ? f : f.substring(0, sep);
    var given = sep < 0 ? '' : f.substring(sep + 2);
    // Given names are joined by single '<'; '<<' starts the filler, and
    // anything after it is OCR noise in the filler.
    final end = given.indexOf('<<');
    if (end >= 0) given = given.substring(0, end);
    String clean(String s) => s.replaceAll('<', ' ').replaceAll(RegExp(r'[^A-Z ]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
    return (clean(surnamePart), clean(given));
  }

  static String? _sex(String c) => switch (c) {
        'M' => 'M',
        'F' => 'F',
        _ => null,
      };

  static String _code(String s) => s.replaceAll('<', '');

  // -------------------------------------------------------------- layouts

  static MrzResult? _td3(String a, String b, DateTime today, List<int> src) {
    final l1 = _letters(_fit(a, 44));
    if (!RegExp(r'^[PV][A-Z<][A-Z<]{3}').hasMatch(l1)) return null;
    final r = _fit(b, 44);
    return _twoLine(MrzFormat.td3, l1, r, today, src, optEnd: 42);
  }

  static MrzResult? _td2(String a, String b, DateTime today, List<int> src) {
    final l1 = _letters(_fit(a, 36));
    if (!RegExp(r'^[ACIPV][A-Z<][A-Z<]{3}').hasMatch(l1)) return null;
    final r = _fit(b, 36);
    return _twoLine(MrzFormat.td2, l1, r, today, src, optEnd: 35);
  }

  /// TD2 and TD3 share the second line's layout up to the optional data.
  static MrzResult? _twoLine(MrzFormat format, String l1, String raw2, DateTime today, List<int> src,
      {required int optEnd}) {
    final len = _lengths[format]!;
    final numCheck = _digits(raw2[9]);
    final rawNumber = raw2.substring(0, 9);
    final nat = _letters(raw2.substring(10, 13));
    final dob = _digits(raw2.substring(13, 19));
    final dobCheck = _digits(raw2[19]);
    final sex = _letters(raw2[20]).replaceAll('K', '<');
    final exp = _digits(raw2.substring(21, 27));
    final expCheck = _digits(raw2[27]);
    final optional = raw2.substring(28, optEnd);
    // TD3 has a check digit for the personal number at 42.
    final optCheck = format == MrzFormat.td3 ? _digits(raw2[42]) : '';
    final composite = _digits(raw2[len - 1]);
    String line2(String number) => '$number$numCheck$nat$dob$dobCheck$sex$exp$expCheck$optional$optCheck$composite';
    String compositeOf(String l2) => l2.substring(0, 10) + l2.substring(13, 20) + l2.substring(21, len - 1);
    final birth = _date(dob, today, birth: true);
    final expiry = _date(exp, today, birth: false);
    if (birth == null && expiry == null) return null;
    // A corrected document number must keep the composite check passing
    // (so it can't hide another misread elsewhere in the line).
    final (number, numberOk) =
        _fixAlnum(rawNumber, numCheck, (v) => _checks(compositeOf(line2(v)), composite));
    final l2 = line2(number);
    final compositeData = compositeOf(l2);
    final (surname, given) = _names(l1.substring(5));
    return MrzResult(
      format: format,
      documentCode: _code(l1.substring(0, 2)),
      issuingState: _code(l1.substring(2, 5)),
      documentNumber: number.replaceAll('<', ''),
      surname: surname,
      givenNames: given,
      nationality: _code(nat),
      birthDate: birth,
      expiryDate: expiry,
      sex: _sex(sex),
      documentNumberValid: numberOk,
      birthDateValid: _checks(dob, dobCheck),
      expiryDateValid: _checks(exp, expCheck),
      compositeValid: _checks(compositeData, composite),
      lines: [l1, l2],
      sourceLines: src,
    );
  }

  static MrzResult? _td1(String a, String b, String c, DateTime today, List<int> src) {
    var l1 = _fit(a, 30);
    final code = _letters(l1.substring(0, 5));
    if (!RegExp(r'^[ACI][A-Z<][A-Z<]{3}$').hasMatch(code)) return null;
    final raw2 = _fit(b, 30);
    final l3 = _letters(_fit(c, 30));

    // Document number: 9 characters, or longer with the rest in the
    // optional data when its check digit position holds '<'.
    var numberRaw = l1.substring(5, 14);
    var numCheck = _digits(l1[14]);
    var optional1 = l1.substring(15, 30);
    if (l1[14] == '<' && RegExp(r'^[A-Z0-9]+<').hasMatch(optional1)) {
      final ext = optional1.substring(0, optional1.indexOf('<'));
      numberRaw = numberRaw + ext.substring(0, ext.length - 1);
      numCheck = _digits(ext[ext.length - 1]);
    }
    final rawL1 = code + l1.substring(5);

    final dob = _digits(raw2.substring(0, 6));
    final dobCheck = _digits(raw2[6]);
    final sex = _letters(raw2[7]).replaceAll('K', '<');
    final exp = _digits(raw2.substring(8, 14));
    final expCheck = _digits(raw2[14]);
    final nat = _letters(raw2.substring(15, 18));
    final optional2 = raw2.substring(18, 29);
    final composite = _digits(raw2[29]);
    final l2 = '$dob$dobCheck$sex$exp$expCheck$nat$optional2$composite';
    final birth = _date(dob, today, birth: true);
    final expiry = _date(exp, today, birth: false);
    if (birth == null && expiry == null) return null;
    String compositeOf(String line1) =>
        line1.substring(5, 30) + l2.substring(0, 7) + l2.substring(8, 15) + l2.substring(18, 29);
    // Only the plain 9-character number is corrected.
    String line1(String n) => l1[14] != '<' ? code + n + numCheck + optional1 : rawL1;
    final (number, numberOk) = l1[14] != '<'
        ? _fixAlnum(numberRaw, numCheck, (v) => _checks(compositeOf(line1(v)), composite))
        : (numberRaw, _checks(numberRaw, numCheck));
    l1 = line1(number);
    final compositeData = compositeOf(l1);
    final (surname, given) = _names(l3);
    return MrzResult(
      format: MrzFormat.td1,
      documentCode: _code(l1.substring(0, 2)),
      issuingState: _code(l1.substring(2, 5)),
      documentNumber: number.replaceAll('<', ''),
      surname: surname,
      givenNames: given,
      nationality: _code(nat),
      birthDate: birth,
      expiryDate: expiry,
      sex: _sex(sex),
      documentNumberValid: numberOk,
      birthDateValid: _checks(dob, dobCheck),
      expiryDateValid: _checks(exp, expCheck),
      compositeValid: _checks(compositeData, composite),
      lines: [l1, l2, l3],
      sourceLines: src,
    );
  }
}

String _titleCase(String s) => s
    .toLowerCase()
    .split(RegExp(r'\s+'))
    .where((w) => w.isNotEmpty)
    .map((w) => w[0].toUpperCase() + w.substring(1))
    .join(' ');
