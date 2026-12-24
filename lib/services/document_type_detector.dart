/// Guesses what kind of document a scan is from its text, its MRZ and its
/// barcodes, with a confidence. Pure Dart; nothing leaves the device.
library;

import 'field_detector.dart';
import 'mrz.dart';
import 'scan_barcodes.dart';

/// Ordered by precedence when two kinds score the same.
enum DocumentKind {
  passport,
  aadhaar,
  pan,
  voterId,
  drivingLicence,
  idCard,
  bankCard,
  insuranceCard,
  insurancePolicy,
  vehicleRc,
  bankAccount,
  receipt,
}

extension DocumentKindInfo on DocumentKind {
  /// Suggested document name.
  String get title => switch (this) {
        DocumentKind.passport => 'Passport',
        DocumentKind.aadhaar => 'Aadhaar card',
        DocumentKind.pan => 'PAN card',
        DocumentKind.voterId => 'Voter ID',
        DocumentKind.drivingLicence => 'Driving licence',
        DocumentKind.idCard => 'ID card',
        DocumentKind.bankCard => 'Bank card',
        DocumentKind.insuranceCard => 'Insurance card',
        DocumentKind.insurancePolicy => 'Insurance policy',
        DocumentKind.vehicleRc => 'Vehicle RC',
        DocumentKind.bankAccount => 'Bank account',
        DocumentKind.receipt => 'Bill',
      };

  /// Short type id used for the entry icon.
  String get typeId => switch (this) {
        DocumentKind.passport => 'passport',
        DocumentKind.aadhaar || DocumentKind.voterId || DocumentKind.idCard => 'id',
        DocumentKind.pan => 'tax',
        DocumentKind.drivingLicence => 'licence',
        DocumentKind.bankCard => 'card',
        DocumentKind.insuranceCard || DocumentKind.insurancePolicy => 'insurance',
        DocumentKind.vehicleRc => 'vehicle',
        DocumentKind.bankAccount => 'bank',
        DocumentKind.receipt => 'receipt',
      };
}

class DocumentTypeGuess {
  final DocumentKind kind;

  /// 0–1. Above 0.9 means a checked structure (valid MRZ, a known barcode)
  /// or several independent signs agree.
  final double confidence;

  /// Name for the document, e.g. "Credit card" where the text says so.
  final String title;

  const DocumentTypeGuess(this.kind, this.confidence, this.title);

  @override
  String toString() => '${kind.name} (${confidence.toStringAsFixed(2)})';
}

class DocumentTypeDetector {
  /// Below this nothing is suggested.
  static const minConfidence = 0.4;

  /// [lines] are normalised OCR lines (see [FieldDetector.normalizeLine]).
  static DocumentTypeGuess? detect(
    List<String> lines, {
    MrzResult? mrz,
    List<BarcodeReading> barcodes = const [],
  }) {
    final text = lines.join('\n');
    final lower = text.toLowerCase();
    final score = <DocumentKind, double>{};
    void add(DocumentKind k, double v) => score[k] = (score[k] ?? 0) + v;
    bool has(String pattern) => RegExp(pattern, caseSensitive: false).hasMatch(lower);

    // --- Checked structures ---------------------------------------------
    for (final b in barcodes) {
      add(b.kind, 0.98);
    }
    if (mrz != null) {
      final checked = mrz.validChecks >= 3;
      if (mrz.isPassport) {
        add(DocumentKind.passport, checked ? 0.99 : 0.8);
      } else if (mrz.documentCode.startsWith('V')) {
        // Visas: not one of ours; keep it a generic ID document.
        add(DocumentKind.idCard, 0.5);
      } else if (mrz.documentCode.startsWith('D') && mrz.format == MrzFormat.td1) {
        add(DocumentKind.drivingLicence, checked ? 0.95 : 0.75);
      } else {
        add(DocumentKind.idCard, checked ? 0.95 : 0.75);
      }
    }

    // --- Passport -------------------------------------------------------
    if (has(r'passport|passeport|reisepass|pasaporte|passaporto|passaporte|पासपोर्ट')) {
      add(DocumentKind.passport, 0.55);
      if (has(r'surname') && has(r'given\s*names?')) add(DocumentKind.passport, 0.15);
      if (has(r'place of (birth|issue)')) add(DocumentKind.passport, 0.1);
    }

    // --- Aadhaar --------------------------------------------------------
    if (has(r'aadhaar|aadhar|uidai|unique identification authority|आधार')) add(DocumentKind.aadhaar, 0.55);
    for (final m in RegExp(r'(?<![\dA-Z])([2-9]\d{3})\s?(\d{4})\s?(\d{4})(?![\dA-Z])').allMatches(text)) {
      if (FieldDetector.verhoeffValid('${m[1]}${m[2]}${m[3]}')) {
        add(DocumentKind.aadhaar, 0.35);
        break;
      }
    }
    if (has(r'\bvid\b') || has(r'enrol?ment no')) add(DocumentKind.aadhaar, 0.1);

    // --- PAN ------------------------------------------------------------
    if (has(r'income tax department')) add(DocumentKind.pan, 0.45);
    if (has(r'permanent account number')) add(DocumentKind.pan, 0.45);
    final pan = RegExp(r'\b[A-Z]{3}([PCHFATBLJG])[A-Z]\d{4}[A-Z]\b').firstMatch(text);
    if (pan != null) add(DocumentKind.pan, pan[1] == 'P' ? 0.3 : 0.2);

    // --- Voter ID -------------------------------------------------------
    var voter = 0.0;
    if (has(r'election commission')) voter += 0.55;
    if (has(r'\belector')) voter += 0.25;
    if (has(r'\bvoter\b|\bepic\b')) voter += 0.25;
    if (voter > 0 && RegExp(r'\b[A-Z]{3}\d{7}\b').hasMatch(text)) voter += 0.2;
    if (voter > 0) add(DocumentKind.voterId, voter);

    // --- Driving licence -----------------------------------------------
    if (has(r"driving\s*licen[cs]e|driver'?s?\s*licen[cs]e|permis de conduire|f(ü|u)hrerschein|"
        r'licencia de conduc|patente di guida|carteira de habilita')) {
      add(DocumentKind.drivingLicence, 0.6);
    }
    if (has(r'\bdl\s*no\b|\bd\.l\.\s*no')) add(DocumentKind.drivingLicence, 0.35);
    if (RegExp(r'\b[A-Z]{2}[ -]?\d{2}[ -]?(19|20)\d{2}[ -]?\d{7}\b').hasMatch(text)) {
      add(DocumentKind.drivingLicence, 0.25);
    }
    if (has(r'class of vehicle|\bcov\b|endorsements?|restrictions?')) add(DocumentKind.drivingLicence, 0.15);

    // --- Generic ID card -----------------------------------------------
    if (has(r'identity card|national id|\bid card|identification card|carte (nationale )?d.identit|'
        r'personalausweis|documento (nacional )?de identidad|carta d.identit|resident card|residence permit|'
        r'employee id|student id')) {
      add(DocumentKind.idCard, 0.5);
    }

    // --- Bank card ------------------------------------------------------
    var card = 0.0;
    for (final m in RegExp(r'(?<!\d)(?:\d[ -]?){12,18}\d(?!\d)').allMatches(text)) {
      final digits = m[0]!.replaceAll(RegExp(r'[ -]'), '');
      if (digits.length >= 13 && digits.length <= 19 && RegExp(r'^[2-6]').hasMatch(digits) &&
          FieldDetector.luhnValid(digits)) {
        card += 0.45;
        break;
      }
    }
    if (has(r'valid\s*thru|good\s*thru|valid\s*from|expires\s*end|month\s*/\s*year|\bmm\s*/\s*yy\b')) card += 0.2;
    if (has(r'\b(visa|mastercard|master card|rupay|maestro|american express|amex|discover|diners|jcb|unionpay)\b')) {
      card += 0.2;
    }
    if (has(r'\b(debit|credit)\b|platinum|\bcvv\b')) card += 0.1;
    if (card > 0.2) add(DocumentKind.bankCard, card);

    // --- Insurance -----------------------------------------------------
    if (has(r'insur|assurance|mediclaim')) {
      var ins = 0.35;
      if (has(r'\bpolicy\b')) ins += 0.2;
      final cardSigns = RegExp(
        r'\bcard\b|member\s*(id|no)|\btpa\b|e-?card|health card|rx\s*bin|rx\s*grp|subscriber|group\s*(no|number|#)|payer|copay|ayushman',
        caseSensitive: false,
      ).allMatches(lower).length;
      ins += (cardSigns * 0.15).clamp(0, 0.3);
      add(cardSigns > 0 ? DocumentKind.insuranceCard : DocumentKind.insurancePolicy, ins);
    }

    // --- Vehicle, bank account, bills ----------------------------------
    if (has(r'registration certificate|chassis|engine no')) add(DocumentKind.vehicleRc, 0.6);
    if (has(r'\b(ifsc|account no|a/c no|passbook)\b')) {
      add(DocumentKind.bankAccount, 0.45);
      if (RegExp(r'\b[A-Z]{4}0[A-Z0-9]{6}\b').hasMatch(text)) add(DocumentKind.bankAccount, 0.2);
    }
    if (has(r'\b(invoice|receipt|bill no|tax invoice|grand total)\b')) {
      add(DocumentKind.receipt, 0.5);
      if (has(r'\btotal\b')) add(DocumentKind.receipt, 0.1);
    }

    if (score.isEmpty) return null;
    DocumentKind? best;
    var top = 0.0;
    for (final k in DocumentKind.values) {
      final s = score[k] ?? 0;
      if (s > top) {
        best = k;
        top = s;
      }
    }
    if (best == null || top < minConfidence) return null;
    return DocumentTypeGuess(best, top.clamp(0.0, 0.99), _title(best, lower));
  }

  static String _title(DocumentKind kind, String lower) {
    if (kind == DocumentKind.bankCard) {
      if (RegExp(r'\bcredit\b').hasMatch(lower)) return 'Credit card';
      if (RegExp(r'\bdebit\b').hasMatch(lower)) return 'Debit card';
    }
    return kind.title;
  }
}
