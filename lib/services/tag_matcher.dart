/// Matching typed tags against the tags already used in the vault:
/// case-insensitive matches, near-typo correction and autocomplete.
class TagMatcher {
  TagMatcher._();

  /// Edit distance between [a] and [b] (insert/delete/substitute = 1).
  static int distance(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 0; i < a.length; i++) {
      final cur = List<int>.filled(b.length + 1, 0)..[0] = i + 1;
      for (var j = 0; j < b.length; j++) {
        final cost = a.codeUnitAt(i) == b.codeUnitAt(j) ? 0 : 1;
        final best = prev[j + 1] + 1 < cur[j] + 1
            ? prev[j + 1] + 1
            : cur[j] + 1;
        cur[j + 1] = best < prev[j] + cost ? best : prev[j] + cost;
      }
      prev = cur;
    }
    return prev[b.length];
  }

  /// The known tag [input] most likely means: a case-insensitive match, or
  /// the closest near-typo (distance <= 1 up to 5 chars, <= 2 beyond).
  /// Null when nothing is close enough.
  static String? closest(String input, Iterable<String> known) {
    final q = input.trim().toLowerCase();
    if (q.isEmpty) return null;
    final limit = q.length <= 5 ? 1 : 2;
    String? best;
    var bestDist = limit + 1;
    for (final t in known) {
      final d = distance(q, t.toLowerCase());
      if (d < bestDist) {
        best = t;
        bestDist = d;
        if (d == 0) break;
      }
    }
    return best;
  }

  /// [input] trimmed, snapped to a known tag's spelling when close enough;
  /// null when empty.
  static String? correct(String input, Iterable<String> known) {
    final tag = input.trim();
    if (tag.isEmpty) return null;
    return closest(tag, known) ?? tag;
  }

  /// Known tags matching [query] (case-insensitive): those starting with it
  /// first, then those containing it, each group sorted by name. Tags in
  /// [exclude] (compared case-insensitively) are left out; [limit] caps the
  /// result when given.
  static List<String> suggestions(
    String query,
    Iterable<String> known, {
    Set<String> exclude = const {},
    int? limit,
  }) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final skip = {for (final e in exclude) e.toLowerCase()};
    final prefix = <String>[];
    final contains = <String>[];
    for (final t in known) {
      final l = t.toLowerCase();
      if (skip.contains(l)) continue;
      if (l.startsWith(q)) {
        prefix.add(t);
      } else if (l.contains(q)) {
        contains.add(t);
      }
    }
    int byName(String a, String b) =>
        a.toLowerCase().compareTo(b.toLowerCase());
    prefix.sort(byName);
    contains.sort(byName);
    final out = [...prefix, ...contains];
    return limit == null || out.length <= limit ? out : out.sublist(0, limit);
  }
}
