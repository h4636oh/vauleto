import 'dart:convert';
import 'dart:io' show gzip;

import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/services/document_type_detector.dart';
import 'package:vauleto/services/field_detector.dart';
import 'package:vauleto/services/scan_barcodes.dart';

DetectedField? _first(DetectionResult r, FieldKind k) => r.fields.where((f) => f.kind == k).firstOrNull;
List<DetectedField> _all(DetectionResult r, FieldKind k) => r.fields.where((f) => f.kind == k).toList();

const _td3 = [
  'P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<',
  'L898902C36UTO7408122F1204159ZE184226B<<<<<10',
];

/// Builds an Aadhaar secure QR payload the way UIDAI does: 0xFF-separated
/// fields, gzip, then the bytes read as one big decimal number.
String _secureQr(List<String> fields) {
  final bytes = <int>[];
  for (final f in fields) {
    bytes
      ..addAll(latin1.encode(f))
      ..add(255);
  }
  bytes.addAll(List.filled(64, 7)); // stands in for photo + signature
  final packed = gzip.encode(bytes);
  var n = BigInt.zero;
  for (final b in packed) {
    n = (n << 8) | BigInt.from(b);
  }
  return n.toString();
}

void main() {
  final now = DateTime(2026, 12, 22);

  group('Document type', () {
    DocumentTypeGuess? guess(List<String> lines) =>
        DocumentTypeDetector.detect(lines.map(FieldDetector.normalizeLine).toList());

    test('passport from a valid MRZ: high confidence, surname in the title', () {
      final r = FieldDetector.detect(['UTOPIA', 'PASSPORT', ..._td3], now: now);
      expect(r.documentKind, DocumentKind.passport);
      expect(r.confidence, greaterThanOrEqualTo(0.9));
      expect(r.suggestedTitle, 'Passport · Eriksson');
      expect(r.documentType, 'passport');
    });

    test('passport by its words only: plain title', () {
      final r = FieldDetector.detect(['REPUBLIC OF INDIA', 'PASSPORT', 'Surname', 'SHARMA', 'Given Name(s)', 'PRIYA'],
          now: now);
      expect(r.documentKind, DocumentKind.passport);
      expect(r.confidence, lessThan(0.9));
      expect(r.suggestedTitle, 'Passport');
    });

    test('ID card from a TD1 MRZ', () {
      final r = FieldDetector.detect([
        'I<UTOD231458907<<<<<<<<<<<<<<<',
        '7408122F1204159UTO<<<<<<<<<<<6',
        'ERIKSSON<<ANNA<MARIA<<<<<<<<<<',
      ], now: now);
      expect(r.documentKind, DocumentKind.idCard);
      expect(r.suggestedTitle, 'ID card · Eriksson');
      expect(_first(r, FieldKind.idNumber)?.value, 'D23145890');
    });

    test('Aadhaar, PAN, voter ID', () {
      expect(guess(['Government of India', 'Rahul Kumar', '2341 2341 2346', 'आधार - आम आदमी का अधिकार'])?.kind,
          DocumentKind.aadhaar);
      expect(guess(['INCOME TAX DEPARTMENT', 'Permanent Account Number Card', 'ABCPE1234F'])?.kind, DocumentKind.pan);
      expect(guess(['ELECTION COMMISSION OF INDIA', 'IDENTITY CARD', "Elector's Name : Sunita Devi", 'ABC1234567'])
          ?.kind, DocumentKind.voterId);
    });

    test('driving licence', () {
      final g = guess(['Union of India', 'Driving Licence', 'DL No MH12 20110012345', 'Valid Till 12-03-2031']);
      expect(g?.kind, DocumentKind.drivingLicence);
      expect(g?.title, 'Driving licence');
    });

    test('credit card', () {
      final g = guess(['HDFC BANK', 'PLATINUM CREDIT CARD', '4111 1111 1111 1111', 'VALID THRU 08/29', 'VISA']);
      expect(g?.kind, DocumentKind.bankCard);
      expect(g?.title, 'Credit card');
      expect(g!.confidence, greaterThan(0.8));
    });

    test('insurance card vs policy', () {
      expect(guess(['Star Health Insurance', 'Member ID: SH123456', 'E-Card', 'TPA: XYZ'])?.kind,
          DocumentKind.insuranceCard);
      expect(guess(['Life Insurance Corporation', 'Policy No 123456789', 'Sum assured'])?.kind,
          DocumentKind.insurancePolicy);
    });

    test('generic ID card', () {
      expect(guess(['ACME CORP', 'EMPLOYEE ID', 'Name: Jane Doe'])?.kind, DocumentKind.idCard);
    });

    test('plain text is not a document type', () {
      expect(guess(['Dear customer', 'thank you for your visit']), isNull);
    });
  });

  group('Expiry pickup', () {
    DateTime? expiry(List<String> lines) => FieldDetector.detect(lines, now: now).expiry;

    test('labels and formats', () {
      expect(expiry(['Date of Expiry: 12-Mar-2031']), DateTime(2031, 3, 12));
      expect(expiry(['Valid upto 12/03/2031']), DateTime(2031, 3, 12));
      expect(expiry(['Valid Till (NT): 12.03.2031']), DateTime(2031, 3, 12));
      expect(expiry(['Expiry', '12 MAR 2031']), DateTime(2031, 3, 12));
      expect(expiry(['Valid till: 12/03/31']), DateTime(2031, 3, 12));
      expect(expiry(['Expires 12/31/2030']), DateTime(2030, 12, 31));
      expect(expiry(['GOOD THRU 03/30']), DateTime(2030, 3, 31));
    });

    test('card: valid from and valid thru on one line', () {
      final r = FieldDetector.detect(['VALID FROM 01/24 VALID THRU 08/29'], now: now);
      expect(r.expiry, DateTime(2029, 8, 31));
      expect(_first(r, FieldKind.issued)?.date, DateTime(2024, 1, 31));
    });

    test('birth date and expiry on the same line keep their own labels', () {
      final r = FieldDetector.detect(['DOB: 15/08/1990 Expiry: 12/03/2031'], now: now);
      expect(_first(r, FieldKind.dob)?.date, DateTime(1990, 8, 15));
      expect(r.expiry, DateTime(2031, 3, 12));
    });

    test('a two-digit birth year is in the past', () {
      final r = FieldDetector.detect(['DOB: 15/08/90'], now: now);
      expect(_first(r, FieldKind.dob)?.date, DateTime(1990, 8, 15));
    });

    test('unlabelled short dates are not guessed', () {
      expect(FieldDetector.detect(['Ref 12/03/31'], now: now).fields.where((f) => f.date != null), isEmpty);
    });
  });

  group('Merge priority', () {
    test('valid MRZ beats OCR-read values of the same kind', () {
      final r = FieldDetector.detect([
        'PASSPORT',
        'Surname: ERIKSON',
        'Date of Birth: 13/08/1974',
        'Date of Expiry: 15/04/2013',
        ..._td3,
      ], now: now);
      expect(_all(r, FieldKind.dob).map((f) => f.date), [DateTime(1974, 8, 12)]);
      expect(r.expiry, DateTime(2012, 4, 15));
      expect(_all(r, FieldKind.expiry), hasLength(1));
      expect(_first(r, FieldKind.passport)?.value, 'L898902C3');
    });

    test('MRZ values with failing check digits lose to OCR', () {
      final r = FieldDetector.detect([
        'PASSPORT',
        'Date of Birth: 12/08/1974',
        _td3[0],
        'L898902C36UTO7408132F1204159ZE184226B<<<<<10', // birth date misread
      ], now: now);
      expect(_all(r, FieldKind.dob).map((f) => f.date), [DateTime(1974, 8, 12)]);
      // The expiry still checks out and is used.
      expect(r.expiry, DateTime(2012, 4, 15));
    });

    test('mergeFields: first source wins single-valued kinds, others combine', () {
      final merged = FieldDetector.mergeFields([
        [const DetectedField(FieldKind.name, 'Name', 'Anna Eriksson')],
        [
          const DetectedField(FieldKind.name, 'Name', 'Anna Erikson'),
          const DetectedField(FieldKind.phone, 'Phone', '9876543210'),
          const DetectedField(FieldKind.labeled, 'Holder', 'Anna Eriksson'),
        ],
      ]);
      expect(merged.map((f) => f.toString()), ['Name: Anna Eriksson', 'Phone: 9876543210']);
    });

    test('barcode beats OCR', () {
      const xml = '<?xml version="1.0" encoding="UTF-8"?><PrintLetterBarcodeData uid="234123412346" '
          'name="Rahul Kumar" gender="M" yob="1990" co="S/O Suresh Kumar" house="12" street="Main Road" '
          'lm="" loc="Sector 5" vtc="Rohini" po="Rohini" dist="North West Delhi" subdist="" state="Delhi" '
          'pc="110085" dob="15/08/1990"/>';
      final r = FieldDetector.detect(
        ['Government of India', 'Name: Rahul Kumor', 'DOB: 16/08/1990'],
        now: now,
        barcodes: [const ScanBarcode(format: 'qrCode', text: xml)],
      );
      expect(r.documentKind, DocumentKind.aadhaar);
      expect(_all(r, FieldKind.name).map((f) => f.value), ['Rahul Kumar']);
      expect(_all(r, FieldKind.dob).map((f) => f.date), [DateTime(1990, 8, 15)]);
      expect(_first(r, FieldKind.aadhaar)?.value, '2341 2341 2346');
    });
  });

  group('Barcodes', () {
    test('Aadhaar secure QR (V2)', () {
      final qr = _secureQr([
        'V2', '3', '234620190101120000000', 'Rahul Kumar', '15-08-1990', 'M', 'S/O: Suresh Kumar',
        'North West Delhi', 'Near Park', 'House No 12', 'Sector 5', '110085', 'Rohini', 'Delhi',
        'Main Road', 'Saraswati Vihar', 'Rohini', '1234',
      ]);
      final r = BarcodeFields.read(ScanBarcode(format: 'qrCode', text: qr))!;
      expect(r.kind, DocumentKind.aadhaar);
      String? v(FieldKind k) => r.fields.where((f) => f.kind == k).firstOrNull?.value;
      expect(v(FieldKind.name), 'Rahul Kumar');
      expect(r.fields.firstWhere((f) => f.kind == FieldKind.dob).date, DateTime(1990, 8, 15));
      expect(v(FieldKind.gender), 'Male');
      expect(r.fields.firstWhere((f) => f.kind == FieldKind.guardian).label, "Father's name");
      expect(v(FieldKind.address), contains('110085'));
      expect(v(FieldKind.address), startsWith('House No 12, Main Road'));
    });

    test('Aadhaar secure QR (V1, no version field)', () {
      final qr = _secureQr([
        '1', '234620190101120000000', 'Priya Sharma', '01-02-1985', 'F', 'W/O: Amit Sharma', 'Pune', '',
        'Flat 4', 'Kothrud', '411038', 'Kothrud', 'Maharashtra', 'Paud Road', 'Haveli', 'Pune',
      ]);
      final r = BarcodeFields.read(ScanBarcode(format: 'qrCode', text: qr))!;
      expect(r.fields.firstWhere((f) => f.kind == FieldKind.gender).value, 'Female');
      expect(r.fields.firstWhere((f) => f.kind == FieldKind.guardian).label, "Spouse's name");
    });

    test('AAMVA PDF417 driving licence', () {
      const data = '@\n\x1e\rANSI 636014040002DL00410278ZV03190008DLDAQD1234562\nDCSSMITH\nDACJOHN\n'
          'DADQUINCY\nDBD01152020\nDBB04191988\nDBA04192030\nDBC1\nDAG123 MAIN ST\nDAISACRAMENTO\nDAJCA\n'
          'DAK958230000  \nDCGUSA\n\rZVZVAJUNK\r';
      final r = FieldDetector.detect(['CALIFORNIA', 'DRIVER LICENSE'], now: now,
          barcodes: [const ScanBarcode(format: 'pdf417', text: data)]);
      expect(r.documentKind, DocumentKind.drivingLicence);
      expect(r.suggestedTitle, 'Driving licence · Smith');
      expect(_first(r, FieldKind.licence)?.value, 'D1234562');
      expect(_first(r, FieldKind.name)?.value, 'John Quincy Smith');
      expect(_first(r, FieldKind.dob)?.date, DateTime(1988, 4, 19));
      expect(r.expiry, DateTime(2030, 4, 19));
      expect(_first(r, FieldKind.issued)?.date, DateTime(2020, 1, 15));
      expect(_first(r, FieldKind.gender)?.value, 'Male');
      expect(_first(r, FieldKind.address)?.value, '123 MAIN ST, SACRAMENTO, CA 95823');
    });

    test('unknown barcodes never become fields', () {
      final r = FieldDetector.detect(['Hello'], now: now, barcodes: [
        const ScanBarcode(format: 'qrCode', text: 'https://example.com/verify?id=abc'),
        const ScanBarcode(format: 'qrCode', text: '12345678901234567890'),
        const ScanBarcode(format: 'pdf417', text: '@garbage'),
      ]);
      expect(r.fields, isEmpty);
      expect(BarcodeFields.read(ScanBarcode(format: 'qrCode', text: '9' * 300)), isNull);
    });
  });
}
