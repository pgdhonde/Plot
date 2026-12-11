import '../models/models.dart';

/// Encrypted fields that hold the person's name in the people categories.
/// Read on this device only; the server never sees them.
const _personNameFields = {
  'relatives': ['Full name'],
  'friends': ['Full name'],
  'contacts': ['Full name'],
  'caution': ['Full name', 'Relevant person / organisation'],
  'emergency': ['Full name'],
};

/// The person's name from a people record's decrypted [values], if any.
String? personNameOf(Record r, Map<String, String>? values) {
  if (values == null) return null;
  final keys = [
    ...?_personNameFields[r.category],
    // The emergency contact type keeps the name under "Primary contact".
    if (r.category == 'emergency' && r.subtype == 'Emergency Contact')
      'Primary contact',
  ];
  for (final k in keys) {
    final v = values[k]?.trim() ?? '';
    if (v.isNotEmpty && !v.startsWith('••••')) return v;
  }
  return null;
}

/// What a record is called: the name typed for it (or sent by a firm);
/// else the person's name (people records, from [values]); else the type
/// picked ("Savings / Salary"); else [categoryName].
String recordTitle(Record r,
    {required String categoryName, Map<String, String>? values}) {
  final title = r.title.trim();
  if (title.isNotEmpty) return title;
  final person = personNameOf(r, values);
  if (person != null) return person;
  if (r.subtype.trim().isNotEmpty) return r.subtype.trim();
  return categoryName;
}
