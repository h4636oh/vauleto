import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/services/tag_matcher.dart';

void main() {
  const known = ['Work', 'Personal', 'Finance', 'Travel', 'ID', 'Insurance'];

  group('distance', () {
    test('basic edits', () {
      expect(TagMatcher.distance('', ''), 0);
      expect(TagMatcher.distance('abc', 'abc'), 0);
      expect(TagMatcher.distance('', 'abc'), 3);
      expect(TagMatcher.distance('abc', ''), 3);
      expect(TagMatcher.distance('kitten', 'sitting'), 3);
      expect(TagMatcher.distance('work', 'wrk'), 1);
      expect(TagMatcher.distance('work', 'wokr'), 2);
    });
  });

  group('closest / correct', () {
    test('case-insensitive exact match wins and keeps known spelling', () {
      expect(TagMatcher.closest('work', known), 'Work');
      expect(TagMatcher.closest('  FINANCE ', known), 'Finance');
      expect(TagMatcher.correct('id', known), 'ID');
    });

    test('exact match preferred over an earlier near match', () {
      expect(TagMatcher.closest('cart', ['card', 'cart']), 'cart');
    });

    test('short tags (<=5 chars) allow one edit', () {
      expect(TagMatcher.correct('wrk', known), 'Work');
      expect(TagMatcher.correct('travl', known), 'Travel');
      // Two edits on a short tag is not corrected.
      expect(TagMatcher.closest('wkr', known), isNull);
      expect(TagMatcher.correct('wkr', known), 'wkr');
    });

    test('longer tags allow two edits but not three', () {
      expect(TagMatcher.correct('Persnal', known), 'Personal');
      expect(TagMatcher.correct('prsnal', known), 'Personal');
      expect(TagMatcher.correct('Insurence', known), 'Insurance');
      expect(TagMatcher.closest('psnl', known), isNull);
      expect(TagMatcher.closest('finxxxe', known), isNull);
    });

    test('unrelated words are not corrected', () {
      expect(TagMatcher.closest('recipes', known), isNull);
      expect(TagMatcher.correct('recipes', known), 'recipes');
      expect(TagMatcher.correct('  Car ', known), 'Car');
    });

    test('empty input', () {
      expect(TagMatcher.closest('   ', known), isNull);
      expect(TagMatcher.correct('   ', known), isNull);
      expect(TagMatcher.correct('new', const []), 'new');
    });
  });

  group('suggestions', () {
    const tags = ['Banking', 'bank cards', 'Food', 'Online banking', 'Abank'];

    test('prefix matches first, then contains, each sorted', () {
      expect(TagMatcher.suggestions('bank', tags), [
        'bank cards',
        'Banking',
        'Abank',
        'Online banking',
      ]);
    });

    test('case-insensitive and trimmed query', () {
      expect(TagMatcher.suggestions('  FOO ', tags), ['Food']);
    });

    test('empty query gives nothing', () {
      expect(TagMatcher.suggestions('', tags), isEmpty);
      expect(TagMatcher.suggestions('  ', tags), isEmpty);
    });

    test('exclude is case-insensitive', () {
      expect(TagMatcher.suggestions('bank', tags, exclude: {'BANKING'}), [
        'bank cards',
        'Abank',
        'Online banking',
      ]);
    });

    test('limit caps the result', () {
      expect(TagMatcher.suggestions('bank', tags, limit: 2), [
        'bank cards',
        'Banking',
      ]);
      expect(TagMatcher.suggestions('bank', tags, limit: 10).length, 4);
    });

    test('no match', () {
      expect(TagMatcher.suggestions('zzz', tags), isEmpty);
    });
  });
}
