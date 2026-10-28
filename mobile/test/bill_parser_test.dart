import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/bill_parser.dart';

const _electricity = '''
Maharashtra State Electricity Distribution Co. Ltd.
ELECTRICITY BILL
Consumer No: 170012345678
Name: PRASAD DHONDE
Address: Flat 1203, Lodha Park Tower B
Pandurang Budhkar Marg, Worli
Mumbai 400013
Billing Period : Sep 2026
Units Consumed 245 kWh
Bill Amount Rs. 2,145.50
Due Date 18/10/2026
Net Amount Payable
₹ 2,140.00
''';

const _maintenance = '''
SHANTI NIKETAN CO-OPERATIVE HOUSING SOCIETY LTD.
(Regd. No. BOM/HSG/1234)
MAINTENANCE BILL
Member No. SN-B-1203
Flat No: B-1203
Bill Period: Oct - Dec 2026 (Quarterly)
Sinking Fund 1,200
Repair Fund 2,400
Total Amount 18,600
Pay by 15-Nov-26
''';

const _msedclScreen = '''
ELECTRICITY BILL
CONSUMER TYPE LT
CONSUMER NUMBER 160010082649
BILLING UNIT 4601
BU DESCRIPTION WADIA SUB-DN.
CONSUMPTION UNITS 128
BILL MONTH JUN 2013
BILL AMOUNT -600
DUE DATE 02 JUL 2013
Remind Me!
NOTE: WE DO NOT STORE ANY USER DATA.
''';

void main() {
  final parser = BillParser();

  test('consumer name: honorific dropped, run-on label cut', () {
    final bill = parser.parse('''
Tata Power
Consumer Name : SHRI RAMESH CARVALHO Consumer No 900012345678
Amount Payable Rs 1540
''');
    expect(bill.consumerName, 'Ramesh Carvalho');
    expect(bill.consumerNumber, '900012345678');
    expect(bill.valuesFor(const ['Consumer name', 'Consumer number']), {
      'Consumer name': 'Ramesh Carvalho',
      'Consumer number': '900012345678',
    });
  });

  test('"name" inside another label is not the consumer', () {
    final bill = parser.parse('''
Adani Electricity
BU Name: Andheri East
Account No 152012345
''');
    expect(bill.consumerName, isNull);
  });

  test('reads an MSEDCL electricity bill', () {
    final bill = parser.parse(_electricity);
    expect(bill.kind, BillKind.electricity);
    expect(bill.provider, 'MSEDCL (Mahavitaran)');
    expect(bill.consumerNumber, '170012345678');
    expect(bill.consumerName, 'Prasad Dhonde');
    expect(bill.amount, '₹2,140'); // payable wins over bill amount
    expect(bill.dueDate, '18 Oct 2026');
    expect(bill.billingPeriod, 'Sep 2026');
    expect(bill.address, contains('Lodha Park Tower B'));
    expect(bill.address, contains('400013'));
  });

  test('reads a housing society maintenance bill', () {
    final bill = parser.parse(_maintenance);
    expect(bill.kind, BillKind.maintenance);
    expect(bill.provider, 'Shanti Niketan Co-operative Housing Society Ltd.');
    expect(bill.consumerNumber, 'SN-B-1203');
    expect(bill.amount, '₹18,600');
    expect(bill.dueDate, '15 Nov 2026');
    expect(bill.flatNumber, 'B-1203');
    expect(bill.frequency, 'Quarterly');
  });

  test('maps values onto the maintenance form fields', () {
    final values = parser.parse(_maintenance).valuesFor(const [
      'Provider / society',
      'Amount',
      'Payment frequency',
      'Next due date',
      'Receipt location',
      'Person responsible',
    ]);
    expect(values, {
      'Provider / society': 'Shanti Niketan Co-operative Housing Society Ltd.',
      'Amount': '₹18,600',
      'Payment frequency': 'Quarterly',
      'Next due date': '15 Nov 2026',
    });
  });

  test('unreadable text yields an empty scan, not guesses', () {
    final bill = parser.parse('blurry photo\n###\n');
    expect(bill.isEmpty, isTrue);
    expect(bill.valuesFor(const ['Amount', 'Next due date']), isEmpty);
  });

  test('billing unit is not a flat number (real MSEDCL screen)', () {
    final bill = parser.parse(_msedclScreen);
    expect(bill.kind, BillKind.electricity);
    expect(bill.consumerNumber, '160010082649');
    expect(bill.flatNumber, isNull);
    expect(bill.fullAddress, isNull);
    expect(bill.dueDate, '2 Jul 2013');
    expect(bill.billingPeriod, 'JUN 2013');
    // A credit balance is not an amount due.
    expect(bill.amount, isNull);
  });
}
