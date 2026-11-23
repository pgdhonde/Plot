/// Tags people put on records ("Monetise", "Renew"), to find them again
/// across categories.
///
/// Stored inside the record as one detail, encrypted like every other
/// detail, so the server never sees them. Kept as readable text
/// ("Monetise, Sell") so that wherever the detail shows up as a plain row
/// (for example on a shared copy) it still reads naturally.
library;

/// The detail that holds a record's tags.
const tagsField = 'Tags';

const maxTagsPerRecord = 10;
const maxTagLength = 30;

/// Offered when adding a tag, alongside tags already used in the family.
const tagSuggestions = [
  'Monetise',
  'Sell',
  'Renew',
  'Review',
  'Urgent',
  'Keep safe',
];

/// Tags compare without regard to capitals or extra spaces.
String tagKey(String tag) => tag.trim().toLowerCase();

/// [input] made into a tag: spaces tidied, commas dropped (they separate
/// tags), cut to [maxTagLength]. Null when nothing is left.
String? cleanTag(String input) {
  final t = input.replaceAll(',', ' ').trim().replaceAll(RegExp(r'\s+'), ' ');
  if (t.isEmpty) return null;
  return t.length <= maxTagLength ? t : t.substring(0, maxTagLength).trim();
}

/// A record's tags from the saved detail: cleaned, without repeats.
List<String> parseTags(String? raw) {
  final seen = <String>{};
  return [
    for (final part in (raw ?? '').split(','))
      if (cleanTag(part) case final t? when seen.add(tagKey(t))) t,
  ];
}

/// The detail to save for [tags] ('' removes it).
String joinTags(Iterable<String> tags) => parseTags(tags.join(',')).join(', ');

/// Every tag in [perRecord], once each, alphabetically; the first spelling
/// seen wins.
List<String> allTags(Iterable<List<String>> perRecord) {
  final byKey = <String, String>{};
  for (final tags in perRecord) {
    for (final t in tags) {
      byKey.putIfAbsent(tagKey(t), () => t);
    }
  }
  return byKey.values.toList()
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
}

/// The details to show as rows: everything except the tags, which have
/// their own place.
Map<String, String> withoutTags(Map<String, String> values) =>
    {for (final e in values.entries) if (e.key != tagsField) e.key: e.value};
