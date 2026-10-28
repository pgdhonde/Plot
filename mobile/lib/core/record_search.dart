/// On-device search over records.
///
/// Field values are end-to-end encrypted, so the server cannot search them:
/// the app decrypts records locally and matches here, in memory.
library;

/// A record as it is searched: its plaintext name and labels, plus the field
/// values decrypted on this device (empty until decrypted).
class SearchEntry<T> {
  const SearchEntry({
    required this.item,
    required this.title,
    required this.category,
    required this.subtype,
    this.values = const {},
  });

  /// What a match returns (the record).
  final T item;
  final String title;
  final String category;
  final String subtype;
  final Map<String, String> values;
}

class SearchHit<T> {
  const SearchHit({required this.item, required this.score, this.matchedField});

  final T item;
  final int score;

  /// The field whose value matched, to show why this record came up; null
  /// when the name, category or type matched.
  final MapEntry<String, String>? matchedField;
}

/// Records matching every word of [query], best first.
///
/// Matching ignores case, and spaces inside field values, so "123456789012"
/// finds an account stored as "1234 5678 9012". A word may match anywhere: name, category, type, field name or
/// field value. Name matches rank above category/type, which rank above
/// matches only in field values.
List<SearchHit<T>> searchRecords<T>(
  String query,
  Iterable<SearchEntry<T>> entries,
) {
  final words = _normalize(query).split(' ').where((w) => w.isNotEmpty);
  if (words.isEmpty) return [];

  final hits = <SearchHit<T>>[];
  for (final entry in entries) {
    final title = _normalize(entry.title);
    final labels = _normalize('${entry.category} ${entry.subtype}');
    final fields = {
      for (final f in entry.values.entries)
        f: _normalize('${f.key} ${f.value}'),
    };

    var score = 0;
    MapEntry<String, String>? matchedField;
    var allMatch = true;
    for (final word in words) {
      if (title.contains(word)) {
        score += title.startsWith(word) ? 12 : 10;
      } else if (labels.contains(word)) {
        score += 5;
      } else {
        final field = fields.entries
            .where((f) => f.value.contains(word) || _compact(f.value).contains(word))
            .firstOrNull;
        if (field == null) {
          allMatch = false;
          break;
        }
        score += 3;
        matchedField ??= field.key;
      }
    }
    if (allMatch) {
      hits.add(SearchHit(
        item: entry.item,
        score: score,
        matchedField: matchedField,
      ));
    }
  }
  hits.sort((a, b) => b.score.compareTo(a.score));
  return hits;
}

String _normalize(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

/// Without spaces, so "4102 06" and "1234 5678 9012" match typed digits.
String _compact(String text) => text.replaceAll(' ', '');
