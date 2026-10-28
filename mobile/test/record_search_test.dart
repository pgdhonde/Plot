import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/record_search.dart';

const _entries = [
  SearchEntry(
    item: 'flat',
    title: 'Navbharat CHS, Panvel',
    category: 'Properties',
    subtype: 'Apartment',
    values: {
      'Address / location': 'NAVBHARAT CHS SEC-2 BLOCKNO.C-03 PANVEL 410206',
      'Property use': 'Residential',
    },
  ),
  SearchEntry(
    item: 'hdfc',
    title: 'Salary account',
    category: 'Bank accounts',
    subtype: 'Savings account',
    values: {
      'Bank name': 'HDFC Bank',
      'Masked account number': 'XXXX XXXX 4321',
      'Nominee': 'Asha Dhonde',
    },
  ),
  SearchEntry(
    item: 'policy',
    title: 'Family floater',
    category: 'Insurance',
    subtype: 'Health',
    values: {'Insurer': 'Star Health', 'Nominee': 'Prasad'},
  ),
];

List<String> _search(String query) =>
    [for (final hit in searchRecords(query, _entries)) hit.item];

void main() {
  test('finds a record by a decrypted field value', () {
    final hits = searchRecords('410206', _entries);
    expect(hits.map((h) => h.item), ['flat']);
    expect(hits.single.matchedField!.key, 'Address / location');
  });

  test('ignores case', () => expect(_search('hdfc'), ['hdfc']));

  test('matches numbers stored with spaces', () {
    expect(_search('XXXXXXXX4321'), ['hdfc']);
  });

  test('every word must match, anywhere in the record', () {
    expect(_search('nominee asha'), ['hdfc']);
    expect(_search('health prasad'), ['policy']);
    expect(_search('health hdfc'), isEmpty);
  });

  test('matches categories and types', () {
    expect(_search('apartment'), ['flat']);
    expect(_search('insurance'), ['policy']);
  });

  test('name matches rank above field matches', () {
    // "Health" is the policy's type; nothing else is named or typed health,
    // but "Family" appears in the policy's name only.
    expect(_search('family'), ['policy']);
    // "nominee" is a field on two records; neither ranks by name.
    expect(_search('nominee').toSet(), {'hdfc', 'policy'});
  });

  test('a blank query finds nothing', () => expect(_search('   '), isEmpty));
}
