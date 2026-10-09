import '../models/models.dart';
import '../models/record_link_models.dart';

/// Information readiness: how prepared the family would be to act on a record
/// if the owner were unavailable.
///
/// Each category has weighted checks of two kinds:
///  * a detail is filled in (judged from field *names*, which are metadata —
///    values stay encrypted and are never needed), and
///  * a related record is connected (e.g. a property's papers or insurance).
///
/// Record score  = satisfied weight / total weight.
/// Category score = average of its record scores.
/// Overall score  = average of all record scores.
class ReadinessCheck {
  const ReadinessCheck.field(
    this.label,
    this.weight, {
    required this.fields,
  })  : relationships = const [],
        linkedCategories = const [],
        linkedSubtypes = const [];

  const ReadinessCheck.link(
    this.label,
    this.weight, {
    this.relationships = const [],
    this.linkedCategories = const [],
    this.linkedSubtypes = const [],
  }) : fields = const [];

  /// What the user should add, phrased as the missing item.
  final String label;
  final int weight;

  /// Field check: satisfied if any of these field names has a value.
  final List<String> fields;

  /// Link check: satisfied by a link with one of these relationships, or to
  /// a record in one of these categories (optionally of these subtypes).
  final List<String> relationships;
  final List<String> linkedCategories;
  final List<String> linkedSubtypes;

  bool get isLink => fields.isEmpty;
}

class CheckResult {
  const CheckResult(this.check, this.done);
  final ReadinessCheck check;
  final bool done;
}

class RecordReadiness {
  const RecordReadiness(this.record, this.results);

  final Record record;
  final List<CheckResult> results;

  int get score {
    final total = results.fold<int>(0, (sum, r) => sum + r.check.weight);
    if (total == 0) return 0;
    final done = results
        .where((r) => r.done)
        .fold<int>(0, (sum, r) => sum + r.check.weight);
    return (done * 100 / total).round();
  }

  /// Missing items, most important first.
  List<ReadinessCheck> get missing {
    final items = results.where((r) => !r.done).map((r) => r.check).toList()
      ..sort((a, b) => b.weight.compareTo(a.weight));
    return items;
  }
}

class CategoryReadiness {
  const CategoryReadiness(this.categoryId, this.records);

  final String categoryId;
  final List<RecordReadiness> records;

  int get score => records.isEmpty
      ? 0
      : (records.fold<int>(0, (s, r) => s + r.score) / records.length).round();

  /// The most common gap across this category's records, e.g.
  /// ("Nominee", 2) when two bank accounts have no nominee.
  (String, int)? get topGap {
    final counts = <String, int>{};
    final weights = <String, int>{};
    for (final r in records) {
      for (final m in r.missing) {
        counts[m.label] = (counts[m.label] ?? 0) + 1;
        weights[m.label] = m.weight;
      }
    }
    if (counts.isEmpty) return null;
    final label = counts.keys.reduce((a, b) {
      final byImpact =
          (counts[b]! * weights[b]!).compareTo(counts[a]! * weights[a]!);
      return byImpact > 0 ? b : a;
    });
    return (label, counts[label]!);
  }
}

class ReadinessEngine {
  ReadinessEngine({
    required this.categories,
    required this.records,
    required this.links,
  }) : _recordsById = {for (final r in records) r.id: r};

  final List<Category> categories;
  final List<Record> records;
  final List<RecordLinkModel> links;
  final Map<String, Record> _recordsById;

  RecordReadiness forRecord(Record record) {
    final filled = record.fields.map((f) => f.fieldKey.toLowerCase()).toSet();
    final connected = <({String relationship, Record? other})>[
      for (final link in links)
        if (link.fromRecord == record.id || link.toRecord == record.id)
          (
            relationship: link.relationship.toLowerCase(),
            other: _recordsById[link.otherRecordId(record.id)],
          ),
    ];

    bool satisfied(ReadinessCheck check) {
      if (!check.isLink) {
        return check.fields.any((f) => filled.contains(f.toLowerCase()));
      }
      return connected.any((c) {
        if (check.relationships.contains(c.relationship)) return true;
        final other = c.other;
        if (other == null || !check.linkedCategories.contains(other.category)) {
          return false;
        }
        return check.linkedSubtypes.isEmpty ||
            check.linkedSubtypes.contains(other.subtype);
      });
    }

    return RecordReadiness(
      record,
      [
        for (final c in checksFor(record.category)) CheckResult(c, satisfied(c))
      ],
    );
  }

  List<RecordReadiness> get all => [for (final r in records) forRecord(r)];

  /// Categories that have at least one record, weakest first.
  List<CategoryReadiness> get byCategory {
    final grouped = <String, List<RecordReadiness>>{};
    for (final r in all) {
      grouped.putIfAbsent(r.record.category, () => []).add(r);
    }
    final result = [
      for (final e in grouped.entries) CategoryReadiness(e.key, e.value),
    ]..sort((a, b) => a.score.compareTo(b.score));
    return result;
  }

  int get overallScore {
    final scores = all.map((r) => r.score).toList();
    if (scores.isEmpty) return 0;
    return (scores.reduce((a, b) => a + b) / scores.length).round();
  }

  List<ReadinessCheck> checksFor(String categoryId) {
    final curated = _rules[categoryId];
    if (curated != null) return curated;

    // Default: every standard field of the category counts; nominee-type
    // fields count triple because they decide who can act.
    Category? category;
    for (final c in categories) {
      if (c.id == categoryId) category = c;
    }
    if (category == null) return const [];
    return [
      for (final field in category.fields)
        ReadinessCheck.field(
          field,
          field.toLowerCase().contains('nominee') ? 30 : 10,
          fields: [field],
        ),
    ];
  }

  static const _papers = ReadinessCheck.link(
    'Property papers',
    25,
    relationships: ['papers'],
    linkedCategories: ['legal'],
    linkedSubtypes: ['Property documents'],
  );

  static const Map<String, List<ReadinessCheck>> _rules = {
    'property': [
      _papers,
      ReadinessCheck.field('Address / location', 15,
          fields: ['Address / location']),
      ReadinessCheck.field('Ownership status', 10,
          fields: ['Ownership status']),
      ReadinessCheck.link(
        'Home insurance',
        15,
        relationships: ['cover', 'insured_by'],
        linkedCategories: ['insurance'],
      ),
      ReadinessCheck.link(
        'Nominee or heir',
        15,
        relationships: ['nominee', 'heir', 'nominee_is'],
        linkedCategories: ['wills'],
      ),
      ReadinessCheck.link(
        'Property tax receipts',
        10,
        relationships: ['tax'],
        linkedCategories: ['legal'],
        linkedSubtypes: ['Tax record'],
      ),
      ReadinessCheck.link(
        'Keys & emergency contact',
        10,
        relationships: ['emergency'],
        linkedCategories: ['contacts'],
      ),
    ],
    'bank': [
      ReadinessCheck.field('Nominee', 30, fields: ['Nominee']),
      ReadinessCheck.field('Bank name', 15, fields: ['Bank name']),
      ReadinessCheck.field('Account number (masked)', 15,
          fields: ['Masked account number']),
      ReadinessCheck.field('IFSC', 10, fields: ['IFSC']),
      ReadinessCheck.field('Branch', 5, fields: ['Branch']),
      ReadinessCheck.field('Operating mode', 10, fields: ['Operating mode']),
      ReadinessCheck.link('Succession plan', 15, linkedCategories: ['wills']),
    ],
    'insurance': [
      ReadinessCheck.field('Nominee', 25, fields: ['Nominee']),
      ReadinessCheck.field('Insurer', 15, fields: ['Insurer']),
      ReadinessCheck.field('Policy reference', 15,
          fields: ['Policy reference']),
      ReadinessCheck.field('Renewal date', 15, fields: ['Renewal date']),
      ReadinessCheck.field('Sum insured', 10, fields: ['Sum insured']),
      ReadinessCheck.field('Insured person', 10, fields: ['Insured person']),
      ReadinessCheck.link('Agent or adviser', 10,
          linkedCategories: ['providers']),
    ],
    'vehicles': [
      ReadinessCheck.link(
        'Vehicle insurance',
        30,
        relationships: ['insured_by'],
        linkedCategories: ['insurance'],
      ),
      ReadinessCheck.field('Registration reference', 20,
          fields: ['Registration reference']),
      ReadinessCheck.field('Registration expiry', 15,
          fields: ['Registration expiry']),
      ReadinessCheck.link('Registration papers (RC)', 15,
          linkedCategories: ['legal']),
      ReadinessCheck.field('Make and model', 10, fields: ['Make and model']),
      ReadinessCheck.field('Service due', 10, fields: ['Service due']),
    ],
    'investments': [
      ReadinessCheck.field('Nominee', 30, fields: ['Nominee']),
      ReadinessCheck.field('Folio / account reference', 20,
          fields: ['Folio / account reference']),
      ReadinessCheck.field('Institution / platform', 15,
          fields: ['Institution / platform']),
      ReadinessCheck.link('Succession plan', 15, linkedCategories: ['wills']),
      ReadinessCheck.field('Current value', 10, fields: ['Current value']),
      ReadinessCheck.field('Review date', 10, fields: ['Review date']),
    ],
    'savings': [
      ReadinessCheck.field('Nominee', 35, fields: ['Nominee']),
      ReadinessCheck.field('Deposit reference', 20,
          fields: ['Deposit reference']),
      ReadinessCheck.field('Institution', 15, fields: ['Institution']),
      ReadinessCheck.field('Maturity date', 15, fields: ['Maturity date']),
      ReadinessCheck.field('Principal amount', 15,
          fields: ['Principal amount']),
    ],
    'loans': [
      ReadinessCheck.field('Lender', 15, fields: ['Lender']),
      ReadinessCheck.field('Loan reference', 15, fields: ['Loan reference']),
      ReadinessCheck.field('Outstanding amount', 15,
          fields: ['Outstanding amount']),
      ReadinessCheck.field('Next due date', 15, fields: ['Next due date']),
      ReadinessCheck.link(
        'EMI bank account',
        20,
        relationships: ['emi_paid_from'],
        linkedCategories: ['bank'],
      ),
      ReadinessCheck.link('Loan protection cover', 20,
          linkedCategories: ['insurance']),
    ],
    'wills': [
      ReadinessCheck.field('Executor / coordinator', 25,
          fields: ['Executor / coordinator']),
      ReadinessCheck.field('Original location', 25,
          fields: ['Original location']),
      ReadinessCheck.field('Document reference', 20,
          fields: ['Document reference']),
      ReadinessCheck.field('Date signed', 15, fields: ['Date signed']),
      ReadinessCheck.field('Review date', 15, fields: ['Review date']),
    ],
  };
}
