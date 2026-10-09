import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/bill_parser.dart';
import 'package:tijori/core/ocr_text.dart';

OcrLine _line(String text, double left, double top) =>
    OcrLine(text, left: left, top: top, height: 17);

void main() {
  // Windows OCR output for a two-column bill, in the order it came back:
  // the whole label column first, then the whole value column.
  final columns = [
    _line('ELECTRICITY BILL', 136, 21),
    _line('CONSUMER TYPE', 115, 102),
    _line('CONSUMER NUMBER', 115, 140),
    _line('BILLING UNIT', 116, 177),
    _line('BU DESCRIPTION', 116, 214),
    _line('CONSUMPTION UNITS', 115, 252),
    _line('BILL MONTH', 116, 289),
    _line('BILL AMOUNT', 116, 326),
    _line('DUE DATE', 116, 364),
    _line('LT', 310, 102),
    _line('160010082649', 310, 139),
    _line('4601', 309, 177),
    _line('WADIA SUB-DN.', 309, 214),
    _line('128', 310, 251),
    _line('JUN 2013', 309, 289),
    _line('-600', 310, 326),
    _line('02 JUL 2013', 309, 364),
    _line('Remind Me!', 216, 469),
  ];

  test('rejoins labels and values printed on the same row', () {
    expect(joinOcrRows(columns).split('\n'), [
      'ELECTRICITY BILL',
      'CONSUMER TYPE LT',
      'CONSUMER NUMBER 160010082649',
      'BILLING UNIT 4601',
      'BU DESCRIPTION WADIA SUB-DN.',
      'CONSUMPTION UNITS 128',
      'BILL MONTH JUN 2013',
      'BILL AMOUNT -600',
      'DUE DATE 02 JUL 2013',
      'Remind Me!',
    ]);
  });

  test('keeps separate rows apart', () {
    final text = joinOcrRows([
      _line('Address:', 10, 100),
      _line('Mumbai 400013', 10, 125),
    ]);
    expect(text, 'Address:\nMumbai 400013');
  });

  test('a two-column bill parses once rows are rejoined', () {
    final bill = BillParser().parse(joinOcrRows(columns));
    expect(bill.kind, BillKind.electricity);
    expect(bill.consumerNumber, '160010082649');
    // "-600" is a credit balance: nothing is due.
    expect(bill.amount, isNull);
    // "BILLING UNIT 4601" is MSEDCL's billing-unit code, not a flat.
    expect(bill.flatNumber, isNull);
    expect(bill.dueDate, '2 Jul 2013');
    expect(bill.billingPeriod, 'JUN 2013');
  });
}
