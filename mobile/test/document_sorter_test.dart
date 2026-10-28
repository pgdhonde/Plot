import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/documents/document_kinds.dart';
import 'package:tijori/documents/document_sorter.dart';
import 'package:tijori/documents/text_helpers.dart';

// Text as on-device OCR returns it (one printed row per line). Names and
// numbers are made up.
const _healthPolicy = '''
Star Health and Allied Insurance Co. Ltd.
POLICY SCHEDULE - Family Health Optima Insurance Plan
Policy No: P/171113/01/2025/004521
Name of the Insured: PRASHANT DHONDE
Period of Insurance: From 15/11/2025 To 14/11/2026
Sum Insured: Rs. 5,00,000
Total Premium: Rs. 18,450.00
Nominee: POURNIMA DHONDE
Cashless hospitalisation at network hospitals. IRDAI Reg No 129
''';

const _form16 = '''
FORM NO. 16
Certificate under section 203 of the Income-tax Act, 1961 for tax deducted at source on salary
PAN of the Employee ABCPD1234K
TAN of the Deductor PNEA12345B
Assessment Year 2026-27
Total tax deducted 1,12,400
''';

const _aadhaar = '''
GOVERNMENT OF INDIA
Pournima Dhonde
DOB: 12/08/1990
FEMALE
4321 8765 2109
Aadhaar - Aam Aadmi ka Adhikar
Unique Identification Authority of India
''';

const _loan = '''
HDFC Bank
Home Loan - Sanction Letter
Loan Account No: 650012345678
Rate of Interest: 8.50 % p.a.
EMI Amount: Rs. 42,150
Principal Outstanding: 38,20,000
Next Due Date: 05/12/2026
''';

const _rc = '''
FORM 23 - CERTIFICATE OF REGISTRATION
Registration Certificate
Regn. No: MH 12 AB 1234
Date of Registration: 18-Mar-2021
Maker's Name: MARUTI SUZUKI INDIA LTD
Model Name: SWIFT VXI
Chassis No: MA3XXXXXXXXXXXX
Regn Validity: 17/03/2036
''';

const _passbook = '''
State Bank of India
SAVINGS ACCOUNT PASSBOOK
Branch: Aundh, Pune
Account No: 30012345678
IFSC: SBIN0001234
Mode of Operation: Either or Survivor
Nominee: Aarohi Dhonde
''';

void main() {
  final sorter = DocumentSorter();

  test('a health insurance policy is recognised and read', () {
    final r = sorter.sort(_healthPolicy);
    expect(r.kind!.id, 'health_insurance');
    expect(r.subtype, 'Health');
    expect(r.confidence, SortConfidence.high);
    expect(r.values, {
      'Insurer': 'Star Health',
      'Policy reference': 'P/171113/01/2025/004521',
      'Sum insured': '5,00,000',
      'Annual premium': '18,450',
      'Renewal date': '14 Nov 2026',
      'Insured person': 'Prashant Dhonde',
      'Nominee': 'Pournima Dhonde',
    });
  });

  test('Form 16: PAN is stored masked', () {
    final r = sorter.sort(_form16);
    expect(r.kind!.id, 'form16');
    expect(r.values['Assessment year'], '2026-27');
    expect(r.values['PAN (masked)'], '•••• 234K');
    expect(r.values.values.join(), isNot(contains('ABCPD1234K')));
  });

  test('Aadhaar: only the last 4 digits are kept', () {
    final r = sorter.sort(_aadhaar);
    expect(r.kind!.id, 'aadhaar');
    expect(r.values['Document number (masked)'], '•••• 2109');
    expect(r.values['Name as on document'], 'Pournima Dhonde');
    expect(r.values.values.join(), isNot(contains('4321')));
  });

  test('a loan letter gives the kind of loan and its numbers', () {
    final r = sorter.sort(_loan);
    expect(r.kind!.id, 'loan');
    expect(r.subtype, 'Home loan');
    expect(r.values['Lender'], 'HDFC Bank');
    expect(r.values['Loan reference'], '650012345678');
    expect(r.values['Monthly instalment'], '42,150');
    expect(r.values['Outstanding amount'], '38,20,000');
    expect(r.values['Interest rate'], '8.50 %');
    expect(r.values['Next due date'], '5 Dec 2026');
  });

  test('a registration certificate becomes a vehicle', () {
    final r = sorter.sort(_rc);
    expect(r.kind!.id, 'vehicle_rc');
    expect(r.subtype, 'Car');
    expect(r.values['Registration reference'], 'MH 12 AB 1234');
    expect(r.values['Purchase date'], '18 Mar 2021');
    expect(r.values['Registration expiry'], '17 Mar 2036');
  });

  test('a passbook gives a masked account number and IFSC', () {
    final r = sorter.sort(_passbook);
    expect(r.kind!.id, 'bank_account');
    expect(r.subtype, 'Savings account');
    expect(r.values['Bank name'], 'State Bank of India');
    expect(r.values['Masked account number'], '•••• 5678');
    expect(r.values['IFSC'], 'SBIN0001234');
    expect(r.values['Operating mode'], 'Either or survivor');
  });

  test('unrelated text is not recognised', () {
    final r = sorter.sort('Dear Pournima, happy birthday! See you on Sunday.');
    expect(r.recognised, isFalse);
    expect(r.values, isEmpty);
  });

  test('the user can override the kind', () {
    final r = sorter.readAs(
        documentKinds.firstWhere((k) => k.id == 'life_insurance'),
        _healthPolicy);
    expect(r.kind!.id, 'life_insurance');
    expect(r.subtype, 'Life');
    expect(r.values['Policy reference'], 'P/171113/01/2025/004521');
  });

  test('helpers: dates, amounts and masks', () {
    expect(cleanDate('15/11/2026'), '15 Nov 2026');
    expect(cleanDate('18-Mar-2021'), '18 Mar 2021');
    expect(amountNear(['Premium: Rs. 1,25,000.00'], ['premium']), '1,25,000');
    expect(amountNear(['Premium due 15/11/2026: 4500'], ['premium']), '4500');
    expect(maskId('4321 8765 2109'), '•••• 2109');
  });

  // Readers fill fields by name, so a renamed field would silently stop
  // being filled. Check every target against the backend's catalogue.
  test("every field a reader fills exists in its category", () {
    final source =
        File('../backend/app/services/categories.py').readAsStringSync();
    final fieldsOf = <String, Set<String>>{};
    for (final m
        in RegExp(r'\{"id": "(\w+)".*?"fields": \[(.*?)\]', dotAll: true)
            .allMatches(source)) {
      fieldsOf[m[1]!] = {
        for (final f in RegExp(r'"([^"]+)"').allMatches(m[2]!)) f[1]!,
      };
    }
    final samples = [_healthPolicy, _form16, _aadhaar, _loan, _rc, _passbook];
    for (final kind in documentKinds) {
      final fields = fieldsOf[kind.categoryId];
      expect(fields, isNotNull, reason: kind.categoryId);
      if (kind.matchField != null) {
        expect(fields, contains(kind.matchField), reason: kind.id);
      }
      for (final text in samples) {
        for (final key in sorter.readAs(kind, text).values.keys) {
          expect(fields, contains(key), reason: '${kind.id}: $key');
        }
      }
    }
  });

  // The app sorts on a background isolate; this exercises that real path
  // (only plain data may cross between isolates).
  test('background sorting returns the same result', () async {
    final r = await sortInBackground(_healthPolicy);
    expect(r.kind!.id, 'health_insurance');
    expect(identical(r.kind, documentKinds.first), isTrue);
    expect(r.confidence, SortConfidence.high);
    expect(r.values['Policy reference'], 'P/171113/01/2025/004521');
    expect(r.subtype, 'Health');
  });

  // The usual front side: Hindi heading (unreadable to English OCR), no
  // English "Aadhaar" anywhere.
  test('an Aadhaar front side without the word "Aadhaar"', () {
    const front = '''
Government of India
Pournima Dhonde
DOB: 12/08/1990
FEMALE
4321  8765  2109
''';
    final r = sorter.sort(front);
    expect(r.kind!.id, 'aadhaar');
    expect(r.values['Document number (masked)'], '•••• 2109');
    expect(r.values['Name as on document'], 'Pournima Dhonde');
  });

  test('the file name is a hint, never a source of details', () {
    final r = sorter.sort('', fileName: "Founder's AADHAR.jpeg");
    expect(r.kind!.id, 'aadhaar');
    expect(r.values['Document number (masked)'], isNull);
    expect(sorter.sort('', fileName: 'IMG_2041.jpg').recognised, isFalse);
  });

  test('a 16-digit VID is not taken for the Aadhaar number', () {
    expect(aadhaarPattern.firstMatch('VID: 9123 4567 8901 2345'), isNull);
  });

  electricityBills();
}

// Electricity bills from different boards, as OCR returns them.
const _bills = {
  'msedcl': '''
MAHARASHTRA STATE ELECTRICITY DISTRIBUTION CO. LTD.
LT ELECTRICITY BILL
Consumer No. : 170012345678
Bill Amount Rs. 1,890.00
Due Date 15-10-2026
''',
  'adani': '''
Adani Electricity Mumbai Limited
Account No 152012345
Total Units 312
Net Payable 3,240
Pay By 18 Oct 2026
''',
  'tata': '''
Tata Power
CA Number : 900012345678
Billed Units (kWh) 180
Amount Payable Rs 1540
Due Date 20/10/2026
''',
  'bescom': '''
BESCOM
RR No. EP12345
Units Consumed 145
Net Amount 1,120
Due Date 12/10/2026
''',
};

const _expected = {
  'msedcl': ('MSEDCL (Mahavitaran)', '170012345678', '₹1,890', '15 Oct 2026'),
  'adani': ('Adani Electricity', '152012345', '₹3,240', '18 Oct 2026'),
  'tata': ('Tata Power', '900012345678', '₹1,540', '20 Oct 2026'),
  'bescom': ('BESCOM', 'EP12345', '₹1,120', '12 Oct 2026'),
};

void electricityBills() {
  for (final e in _bills.entries) {
    test('electricity bill: ${e.key}', () {
      final r = DocumentSorter().sort(e.value);
      final (provider, consumer, amount, due) = _expected[e.key]!;
      expect(r.kind?.id, 'utility_bill');
      expect(r.subtype, 'Electricity');
      expect(r.confidence, SortConfidence.high);
      expect(r.values['Provider'], provider);
      expect(r.values['Consumer number'], consumer);
      expect(r.values['Amount'], amount);
      expect(r.values['Due date'], due);
    });
  }
}
