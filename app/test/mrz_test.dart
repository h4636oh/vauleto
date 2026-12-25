import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/services/mrz.dart';

void main() {
  final now = DateTime(2026, 12, 22);

  // ICAO 9303 specimen data (Part 4, 5 and 6).
  const td3 = [
    'P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<',
    'L898902C36UTO7408122F1204159ZE184226B<<<<<10',
  ];
  const td1 = [
    'I<UTOD231458907<<<<<<<<<<<<<<<',
    '7408122F1204159UTO<<<<<<<<<<<6',
    'ERIKSSON<<ANNA<MARIA<<<<<<<<<<',
  ];
  const td2 = [
    'I<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<',
    'D231458907UTO7408122F1204159<<<<<<<6',
  ];

  test('check digit (7-3-1 weights)', () {
    expect(Mrz.checkDigit('L898902C3'), 6);
    expect(Mrz.checkDigit('740812'), 2);
    expect(Mrz.checkDigit('120415'), 9);
    expect(Mrz.checkDigit('D23145890'), 7);
  });

  test('TD3 passport specimen', () {
    final r = Mrz.find(['UTOPIA', 'Passport', ...td3], now: now)!;
    expect(r.format, MrzFormat.td3);
    expect(r.isValid, isTrue);
    expect(r.isPassport, isTrue);
    expect(r.documentNumber, 'L898902C3');
    expect(r.surname, 'ERIKSSON');
    expect(r.givenNames, 'ANNA MARIA');
    expect(r.fullName, 'Anna Maria Eriksson');
    expect(r.nationality, 'UTO');
    expect(r.issuingState, 'UTO');
    expect(r.birthDate, DateTime(1974, 8, 12));
    expect(r.expiryDate, DateTime(2012, 4, 15));
    expect(r.sex, 'F');
    expect(r.sourceLines, [2, 3]);
  });

  test('TD1 ID card specimen', () {
    final r = Mrz.find(td1, now: now)!;
    expect(r.format, MrzFormat.td1);
    expect(r.isValid, isTrue);
    expect(r.documentCode, 'I');
    expect(r.documentNumber, 'D23145890');
    expect(r.fullName, 'Anna Maria Eriksson');
    expect(r.birthDate, DateTime(1974, 8, 12));
    expect(r.expiryDate, DateTime(2012, 4, 15));
  });

  test('TD2 ID card specimen', () {
    final r = Mrz.find(td2, now: now)!;
    expect(r.format, MrzFormat.td2);
    expect(r.isValid, isTrue);
    expect(r.documentNumber, 'D23145890');
    expect(r.surname, 'ERIKSSON');
  });

  group('OCR noise', () {
    test('spaces, « for <<, O for 0 in dates, I for 1 in check digits', () {
      final r = Mrz.find([
        'P<UTO ERIKSSON«ANNA<MARIA <<<<<<<<<<<<<<<<<<<',
        'L898902C36UTO74O8122F12O4I59ZE184226B<<<<<1O',
      ], now: now)!;
      expect(r.isValid, isTrue);
      expect(r.birthDate, DateTime(1974, 8, 12));
      expect(r.fullName, 'Anna Maria Eriksson');
    });

    test('dropped and extra filler characters are re-aligned', () {
      final r = Mrz.find([
        'P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<',
        'L898902C36UTO7408122F1204159ZE184226B<<<<<<<10',
      ], now: now)!;
      expect(r.isValid, isTrue);
      expect(r.expiryDate, DateTime(2012, 4, 15));
    });

    test('noise inside the name filler and digits in the name', () {
      final r = Mrz.find([
        'P<UTOER1KSSON<<ANNA<MAR1A<<<<<K<<<<<<<<<<<<<',
        td3[1],
      ], now: now)!;
      expect(r.surname, 'ERIKSSON');
      expect(r.givenNames, 'ANNA MARIA');
    });

    test('document number O/0 confusion fixed by its check digit', () {
      final r = Mrz.find([
        'I<UTOD23145B907<<<<<<<<<<<<<<<',
        td1[1],
        td1[2],
      ], now: now)!;
      expect(r.documentNumber, 'D23145890');
      expect(r.documentNumberValid, isTrue);
      expect(r.isValid, isTrue);
    });

    test('two MRZ lines read as one', () {
      final r = Mrz.find([td3.join()], now: now)!;
      expect(r.isValid, isTrue);
    });
  });

  group('bad check digits', () {
    test('wrong birth date digit is flagged, the rest still read', () {
      final r = Mrz.find([td3[0], 'L898902C36UTO7408132F1204159ZE184226B<<<<<10'], now: now)!;
      expect(r.birthDateValid, isFalse);
      expect(r.compositeValid, isFalse);
      expect(r.expiryDateValid, isTrue);
      expect(r.documentNumberValid, isTrue);
      expect(r.isValid, isFalse);
    });

    test('wrong document number check digit is flagged, number kept as read', () {
      final r = Mrz.find([td3[0], 'L898902C37UTO7408122F1204159ZE184226B<<<<<10'], now: now)!;
      expect(r.documentNumberValid, isFalse);
      expect(r.documentNumber, 'L898902C3');
    });
  });

  test('ordinary text is not an MRZ', () {
    expect(Mrz.find(['REPUBLIC OF INDIA', 'Given Name(s)', 'PRIYA', 'Date of Birth 15/03/1992'], now: now), isNull);
    expect(Mrz.find(['INCOME TAX DEPARTMENT GOVT OF INDIA', 'PERMANENT ACCOUNT NUMBER CARD'], now: now), isNull);
  });
}
