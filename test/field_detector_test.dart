import 'package:flutter_test/flutter_test.dart';
import 'package:keyvault/services/field_detector.dart';

DetectedField? _first(DetectionResult r, FieldKind k) => r.fields.where((f) => f.kind == k).firstOrNull;

void main() {
  final now = DateTime(2026, 12, 22);

  test('Aadhaar: valid Verhoeff number, DOB, name, type', () {
    // 2341 2341 2346 passes Verhoeff.
    final r = FieldDetector.detect([
      'Government of India',
      'Name',
      'RAHUL KUMAR',
      'DOB: 15/08/1990',
      'Male',
      '2341 2341 2346',
      'आधार - आम आदमी का अधिकार',
    ], now: now);
    expect(r.documentType, 'id');
    expect(r.suggestedTitle, 'Aadhaar card');
    expect(_first(r, FieldKind.aadhaar)?.value, '2341 2341 2346');
    expect(_first(r, FieldKind.dob)?.date, DateTime(1990, 8, 15));
    expect(_first(r, FieldKind.name)?.value, 'Rahul Kumar');
  });

  test('Aadhaar-like number that fails Verhoeff is ignored', () {
    final r = FieldDetector.detect(['2341 2341 2345'], now: now);
    expect(_first(r, FieldKind.aadhaar), isNull);
  });

  test('PAN card', () {
    final r = FieldDetector.detect([
      'INCOME TAX DEPARTMENT',
      'Permanent Account Number Card',
      'ABCPE1234F',
      'Date of Birth',
      '01/02/1985',
    ], now: now);
    expect(r.documentType, 'tax');
    expect(_first(r, FieldKind.pan)?.value, 'ABCPE1234F');
    expect(_first(r, FieldKind.dob)?.date, DateTime(1985, 2, 1));
  });

  test('Passport MRZ gives number, name, nationality, DOB and expiry', () {
    final r = FieldDetector.detect([
      'REPUBLIC OF INDIA',
      'P<INDSHARMA<<PRIYA<<<<<<<<<<<<<<<<<<<<<<<<<<',
      'Z1234567<8IND9203154F3107096<<<<<<<<<<<<<<<0',
    ], now: now);
    expect(r.documentType, 'passport');
    expect(_first(r, FieldKind.passport)?.value, 'Z1234567');
    expect(_first(r, FieldKind.name)?.value, 'Priya Sharma');
    expect(_first(r, FieldKind.nationality)?.value, 'IND');
    expect(_first(r, FieldKind.dob)?.date, DateTime(1992, 3, 15));
    expect(r.expiry, DateTime(2031, 7, 9));
  });

  test('Bank passbook: account number and IFSC', () {
    final r = FieldDetector.detect([
      'STATE BANK OF INDIA',
      'A/C No: 30123456789',
      'IFSC: SBIN0001234',
    ], now: now);
    expect(r.documentType, 'bank');
    expect(_first(r, FieldKind.account)?.value, '30123456789');
    expect(_first(r, FieldKind.ifsc)?.value, 'SBIN0001234');
  });

  test('Card number needs a valid Luhn checksum; expiry from MM/YY', () {
    final r = FieldDetector.detect([
      '4111 1111 1111 1111',
      'VALID THRU 08/29',
    ], now: now);
    expect(_first(r, FieldKind.card)?.value, '4111 1111 1111 1111');
    expect(r.expiry, DateTime(2029, 8, 31));
    expect(FieldDetector.detect(['4111 1111 1111 1112'], now: now).fields.where((f) => f.kind == FieldKind.card), isEmpty);
  });

  test('Expiry label on the line above the date', () {
    final r = FieldDetector.detect(['Valid Till', '12-03-2031'], now: now);
    expect(r.expiry, DateTime(2031, 3, 12));
  });

  test('Bill: amount, date, phone, email', () {
    final r = FieldDetector.detect([
      'TAX INVOICE',
      'Date: 05 Nov 2026',
      'Call 98765 43210 or help@shop.in',
      'Grand Total ₹ 2,499.00',
    ], now: now);
    expect(r.documentType, 'receipt');
    expect(_first(r, FieldKind.amount)?.value, '₹ 2,499.00');
    expect(_first(r, FieldKind.phone)?.value, '9876543210');
    expect(_first(r, FieldKind.email)?.value, 'help@shop.in');
    expect(_first(r, FieldKind.date)?.date, DateTime(2026, 11, 5));
  });

  test('Vehicle registration and licence number', () {
    final r = FieldDetector.detect([
      'Registration Certificate',
      'Regn No: MH 12 AB 1234',
      'DL No MH12 20110012345',
    ], now: now);
    expect(_first(r, FieldKind.vehicle)?.value, 'MH 12 AB 1234');
    expect(_first(r, FieldKind.licence)?.value, 'MH12 20110012345');
  });

  test('Generic "Label: value" lines become fields', () {
    final r = FieldDetector.detect(['Member ID: XYZ-889', 'Plan: Gold'], now: now);
    expect(r.fields.map((f) => f.toString()), containsAll(['Member Id: XYZ-889', 'Plan: Gold']));
  });

  test('Plain prose yields nothing', () {
    final r = FieldDetector.detect(['Thank you for visiting', 'Have a nice day'], now: now);
    expect(r.isEmpty, isTrue);
  });
}
