import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/property_document_parser.dart';

const _taxBill = '''
BRIHANMUMBAI MUNICIPAL CORPORATION
PROPERTY TAX BILL 2026-27
Property Account No: GS0123456789
Owner Name: PRASAD DHONDE
Property Address: Flat No. B-1203, Lodha Park Tower B
Pandurang Budhkar Marg, Worli
Mumbai 400013
Type of Use: Residential
Carpet Area: 1,050 sq. ft.
Total Amount Payable Rs. 18,450
Due Date 30/11/2026
''';

const _saleDeed = '''
AGREEMENT FOR SALE
This agreement is made at Pune on this day
Date of Execution: 12-Mar-2021
BETWEEN Mr. A Sharma residing at 14 MG Road, Pune 411001
AND Mr. Prasad Dhonde and Mrs. Asha Dhonde who shall hold the property jointly
All that piece of land being Plot No. 42, Survey No. 118/2
situated at Village Baner, Taluka Haveli
District Pune 411045
admeasuring Plot Area 2,400 sq. ft. non-agricultural
Freehold
for a total consideration of Rs. 1,25,00,000/- (Rupees One Crore Twenty Five Lakh)
Stamp duty Rs. 7,50,000
''';

const _fields = [
  'Address / location',
  'Area and unit',
  'Estimated value',
  'Ownership status',
  'Acquisition date',
  'Property use',
];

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
  final parser = PropertyDocumentParser();

  test('reads a municipal property tax bill', () {
    final scan = parser.parse(_taxBill);
    expect(scan.address,
        'Flat No. B-1203, Lodha Park Tower B, Pandurang Budhkar Marg, Worli, Mumbai 400013');
    expect(scan.area, '1050 sq ft (carpet)');
    expect(scan.use, 'Residential');
    expect(scan.subtype, 'Apartment');
    // A tax bill's amount payable is not the property's value.
    expect(scan.value, isNull);
  });

  test('reads an agreement for sale', () {
    final scan = parser.parse(_saleDeed);
    expect(scan.address,
        'Village Baner, Taluka Haveli, District Pune 411045');
    expect(scan.area, '2400 sq ft');
    expect(scan.value, '₹1,25,00,000');
    expect(scan.acquisitionDate, '12 Mar 2021');
    expect(scan.ownership, 'Freehold, Joint ownership');
    expect(scan.subtype, 'Land');
    // "non-agricultural" must not read as agricultural use.
    expect(scan.use, isNull);
  });

  test('maps values onto the property form fields', () {
    final values = parser.parse(_saleDeed).valuesFor(_fields);
    expect(values['Address / location'], contains('Village Baner'));
    expect(values['Area and unit'], '2400 sq ft');
    expect(values['Estimated value'], '₹1,25,00,000');
    expect(values['Ownership status'], 'Freehold, Joint ownership');
    expect(values['Acquisition date'], '12 Mar 2021');
    expect(values.containsKey('Property use'), isFalse);
  });

  test('reads Windows OCR output with the label on its own line', () {
    // Verbatim Windows.Media.Ocr output for a rendered tax bill.
    const text = '''
BRIHANMUMBAI MUNICIPAL CORPORATION
PROPERTY TAX BILL 2026-27
Property Address:
Flat No. 8-1203, Lodha Park Tower B
Pandurang Budhkar Marg, Worli
Mumbai 400013
Type of Use: Residential
Carpet Area: 1,050 sq. ft.
''';
    final scan = parser.parse(text);
    expect(scan.address,
        'Flat No. 8-1203, Lodha Park Tower B, Pandurang Budhkar Marg, Worli, Mumbai 400013');
    expect(scan.area, '1050 sq ft (carpet)');
    expect(scan.use, 'Residential');
  });

  test('reads what it can from a Marathi electricity bill', () {
    // Windows OCR output for a Mahavitaran bill (name and address changed):
    // the Devanagari labels come out as noise, the English parts survive.
    const text = '''
CINU0109MH2005SGC1536as
BILL 0000034g5958420
BILL OF SUPPLY FOR THE MONTH OF
:93xxxxxx79
MR ANIL KUMAR SHARMA
SAPTASHRUNGI CHS SEC-7 BLOCKNO.B-12 KHARGHAR 410210 190.00
•i 2 410210
fa-#l
: 0311,'PANVEL SIDWPANVEL URBAN
: 90/LT I Res I-Phase
: 20-04-1992
Meter Status: Normal
GSTlN:27AAECM2933KIZB
13-09-2026
190.00
www.mahadiscom.in > ConsumerPortaI
''';
    final scan = parser.parse(text);
    expect(scan.address, 'SAPTASHRUNGI CHS SEC-7 BLOCKNO.B-12 KHARGHAR 410210');
    expect(scan.use, 'Residential');
    expect(scan.subtype, 'Apartment');
    // An electricity bill says nothing about these.
    expect(scan.area, isNull);
    expect(scan.value, isNull);
    expect(scan.acquisitionDate, isNull);
  });

  test('unreadable text yields an empty scan, not guesses', () {
    final scan = parser.parse('hello world\n12345');
    expect(scan.isEmpty, isTrue);
    expect(scan.valuesFor(_fields), isEmpty);
  });

  test('an electricity bill without an address fills no property address', () {
    final scan = PropertyDocumentParser().parse(_msedclScreen);
    expect(scan.address, isNull);
    expect(
      scan.valuesFor(const ['Address / location']),
      isEmpty,
    );
  });
}
