// Per-type record forms (ADR-014, category schema v2), as GET /categories
// serves them in each category's `type_specs`.

/// The three levels of a type's form, in the order they open.
enum FieldTier { essential, helpful, additional }

/// One field of a type's form. [key] is the stored field name: it is part of
/// each value's encryption, so it never changes; [label] is what people see.
class FieldSpec {
  const FieldSpec({
    required this.key,
    required this.label,
    this.kind = 'text',
    this.options = const [],
    this.linkTo = const [],
  });

  final String key;
  final String label;

  /// text (the input follows the name: dates, amounts, phone numbers,
  /// lookups), date, amount, number, select, masked, person, long or link.
  final String kind;

  /// The choices of a `select` field.
  final List<String> options;

  /// For a `link` field: the categories of the records it can point to. A
  /// link field stores no value; it creates a record link named [linkName].
  final List<String> linkTo;

  bool get isLink => kind == 'link';

  /// The link's relationship name (the server stores it lower-cased).
  String get linkName => key.toLowerCase();

  factory FieldSpec.fromJson(Map<String, dynamic> j) => FieldSpec(
        key: j['key'] as String,
        label: (j['label'] ?? j['key']) as String,
        kind: (j['kind'] ?? 'text') as String,
        options: List<String>.from((j['options'] ?? const []) as List),
        linkTo: List<String>.from((j['link_to'] ?? const []) as List),
      );
}

/// A record type with its fields in three levels and a document prompt for
/// each level.
class TypeSpec {
  const TypeSpec({
    required this.id,
    required this.label,
    this.aliases = const [],
    this.hidden = false,
    this.tiers = const {},
    this.documents = const {},
  });

  final String id;

  /// What the type picker shows, and what new records store as their type.
  final String label;

  /// Older type names that open this form (e.g. "Apartment").
  final List<String> aliases;

  /// Kept only so records made before ADR-014 still open; not offered for
  /// new records.
  final bool hidden;
  final Map<FieldTier, List<FieldSpec>> tiers;
  final Map<FieldTier, String> documents;

  List<FieldSpec> fieldsIn(FieldTier tier) => tiers[tier] ?? const [];

  String documentFor(FieldTier tier) => documents[tier] ?? '';

  List<FieldSpec> get allFields => [
        for (final tier in FieldTier.values) ...fieldsIn(tier),
      ];

  /// Fields that hold a value (everything but links).
  List<FieldSpec> get valueFields => [
        for (final f in allFields)
          if (!f.isLink) f,
      ];

  FieldSpec? field(String key) {
    for (final f in allFields) {
      if (f.key == key) return f;
    }
    return null;
  }

  /// True for this type's own label or one of its older names.
  bool matches(String subtype) {
    final s = subtype.trim().toLowerCase();
    if (s.isEmpty) return false;
    return label.toLowerCase() == s ||
        aliases.any((a) => a.toLowerCase() == s);
  }

  factory TypeSpec.fromJson(Map<String, dynamic> j) {
    final tiers = (j['tiers'] ?? const {}) as Map<String, dynamic>;
    final docs = (j['documents'] ?? const {}) as Map<String, dynamic>;
    return TypeSpec(
      id: j['id'] as String,
      label: j['label'] as String,
      aliases: List<String>.from((j['aliases'] ?? const []) as List),
      hidden: (j['hidden'] ?? false) as bool,
      tiers: {
        for (final tier in FieldTier.values)
          tier: [
            for (final f in (tiers[tier.name] ?? const []) as List)
              FieldSpec.fromJson(f as Map<String, dynamic>),
          ],
      },
      documents: {
        for (final tier in FieldTier.values)
          tier: (docs[tier.name] ?? '') as String,
      },
    );
  }
}

/// The type a record of [subtype] opens in: its own type or the one that
/// took over its older name; otherwise the category's "Other…" type, or
/// the hidden one kept for older records. Null when there is none.
TypeSpec? typeSpecFor(List<TypeSpec> specs, String subtype) {
  for (final t in specs) {
    if (t.matches(subtype)) return t;
  }
  if (subtype.trim().isEmpty) return null;
  for (final t in specs) {
    if (t.hidden) return t;
  }
  for (final t in specs.reversed) {
    if (t.label.toLowerCase().startsWith('other')) return t;
  }
  return null;
}
