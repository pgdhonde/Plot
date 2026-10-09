import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/readiness.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/models/record_link_models.dart';

Record _record(String id, String category, List<String> fields,
    {String subtype = ''}) {
  return Record(
    id: id,
    familyId: 'f',
    category: category,
    subtype: subtype,
    title: id,
    ownerUserId: 'u',
    fields: [
      for (final f in fields)
        EncryptedField(
          fieldKey: f,
          ciphertext: 'x',
          nonce: 'x',
          wrappedDek: 'x',
          keyVersion: 1,
        ),
    ],
  );
}

final _bank = Category(
  id: 'bank',
  name: 'Bank accounts',
  icon: 'bank',
  pillar: 'Wealth & assets',
  types: const ['Savings account'],
  fields: const [
    'Bank name',
    'Branch',
    'Masked account number',
    'IFSC',
    'Operating mode',
    'Nominee'
  ],
  actions: const [],
  related: const ['wills'],
);

final _pets = Category(
  id: 'pets',
  name: 'Pets & care',
  icon: 'paw',
  pillar: 'Health & care',
  types: const ['Dog'],
  fields: const ['Pet name', 'Veterinarian'],
  actions: const [],
  related: const [],
);

ReadinessEngine _engine(List<Record> records,
        [List<RecordLinkModel> links = const []]) =>
    ReadinessEngine(categories: [_bank, _pets], records: records, links: links);

void main() {
  test('bank account without nominee loses the nominee weight', () {
    final all = [
      'Bank name',
      'Branch',
      'Masked account number',
      'IFSC',
      'Operating mode'
    ];
    final noNominee = _record('a', 'bank', all);
    final withNominee = _record('b', 'bank', [...all, 'Nominee']);
    final engine = _engine([noNominee, withNominee]);

    // 100 total; nominee 30, succession link 15.
    expect(engine.forRecord(noNominee).score, 55);
    expect(engine.forRecord(withNominee).score, 85);
    expect(engine.forRecord(noNominee).missing.first.label, 'Nominee');
  });

  test('property papers count only once connected', () {
    final property =
        _record('p', 'property', ['Address / location', 'Ownership status']);
    final deed =
        _record('d', 'legal', ['Document type'], subtype: 'Property documents');
    final before = _engine([property, deed]).forRecord(property).score;
    final after = _engine([
      property,
      deed
    ], [
      const RecordLinkModel(
          id: 'l', fromRecord: 'p', toRecord: 'd', relationship: 'papers'),
    ]).forRecord(property).score;
    expect(after - before, 25);
  });

  test('categories without curated rules score on their own fields', () {
    final pet = _record('x', 'pets', ['Pet name']);
    expect(_engine([pet]).forRecord(pet).score, 50);
  });

  test('category score averages records and reports the top gap', () {
    final engine = _engine([
      _record('a', 'bank', ['Bank name']),
      _record('b', 'bank', ['Bank name', 'Nominee']),
    ]);
    final bank = engine.byCategory.single;
    expect(bank.score, ((15 + 45) / 2).round());
    expect(bank.topGap, ('Nominee', 1));
  });
}
