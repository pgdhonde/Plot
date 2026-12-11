import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/record_title.dart';
import 'package:tijori/models/models.dart';

Record _r(String category, {String title = '', String subtype = ''}) => Record(
      id: 'r1',
      familyId: 'f1',
      category: category,
      subtype: subtype,
      title: title,
      ownerUserId: 'u1',
      fields: const [],
    );

void main() {
  test('a typed name wins', () {
    expect(
        recordTitle(_r('investments', title: 'Investments document',
                subtype: 'Mutual Fund'),
            categoryName: 'Investments'),
        'Investments document');
  });

  test('no name: the type picked, not the category', () {
    expect(
        recordTitle(_r('bank', subtype: 'Savings / Salary'),
            categoryName: 'Bank accounts'),
        'Savings / Salary');
  });

  test('no name and no type: the category', () {
    expect(recordTitle(_r('bank'), categoryName: 'Bank accounts'),
        'Bank accounts');
  });

  test('people records: the encrypted Full name, read on this device', () {
    final r = _r('relatives', subtype: 'Parents');
    expect(
        recordTitle(r,
            categoryName: 'Relatives', values: {'Full name': ' Asha Mehta '}),
        'Asha Mehta');
    // Before the values are opened: the type.
    expect(recordTitle(r, categoryName: 'Relatives'), 'Parents');
    // A value that couldn't be opened is never shown as a name.
    expect(
        recordTitle(r,
            categoryName: 'Relatives',
            values: {'Full name': '•••• (unable to decrypt)'}),
        'Parents');
  });

  test('caution and emergency contacts use their own name fields', () {
    expect(
        recordTitle(_r('caution', subtype: 'Dispute'),
            categoryName: 'Caution',
            values: {'Relevant person / organisation': 'Acme Builders'}),
        'Acme Builders');
    expect(
        recordTitle(_r('emergency', subtype: 'Emergency Contact'),
            categoryName: 'Emergency',
            values: {'Primary contact': 'Ravi'}),
        'Ravi');
    // "Primary contact" in a medical profile is not the record's name.
    expect(
        recordTitle(_r('emergency', subtype: 'Medical Emergency Profile'),
            categoryName: 'Emergency',
            values: {'Primary contact': 'Ravi'}),
        'Medical Emergency Profile');
  });

  test('other categories never take a name from their details', () {
    expect(
        recordTitle(_r('bank', subtype: 'Savings / Salary'),
            categoryName: 'Bank accounts', values: {'Full name': 'X'}),
        'Savings / Salary');
  });
}
