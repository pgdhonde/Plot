import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/ocr_text.dart';
import 'package:tijori/core/pdf_text_reader.dart';
import 'package:tijori/core/property_document_parser.dart';
import 'package:tijori/documents/document_sorter.dart';

// Hindi and Marathi documents, as on-device OCR returns them (ADR-002).

const _marathiBill = '''
महाराष्ट्र राज्य विद्युत वितरण कंपनी मर्यादित (महावितरण)
वीज देयक
ग्राहक क्रमांक : १७००१२३४५६७८
ग्राहकाचे नाव : श्री प्रसाद धोंडे
देय रक्कम रु. १,८९०.००
देय दिनांक १५-१०-२०२६
''';

const _hindiBill = '''
बिजली बिल
जयपुर विद्युत वितरण निगम लिमिटेड JVVNL
उपभोक्ता संख्या : 210012345678
देय राशि 2,450
देय तिथि 20/10/2026
''';

const _hindiAadhaar = '''
भारत सरकार
GOVERNMENT OF INDIA
पूर्णिमा धोंडे
Pournima Dhonde
जन्म तिथि / DOB: 12/08/1990
महिला / FEMALE
4321 8765 2109
मेरा आधार, मेरी पहचान
''';

const _satbara = '''
गाव नमुना सात (अधिकार अभिलेख पत्रक)
गाव : वाघोली तालुका : हवेली जिल्हा : पुणे
भूमापन क्रमांक : ४५/२
एकूण क्षेत्र : १.२० हे.आर
शेतजमीन
''';

void main() {
  final sorter = DocumentSorter();

  test('Devanagari digits become 0-9', () {
    expect(
        normalizeDigits('१,८९०.०० रु. १५-१०-२०२६'), '1,890.00 रु. 15-10-2026');
    expect(normalizeDigits('No digits here'), 'No digits here');
    expect(hasDevanagari('ग्राहक'), isTrue);
    expect(hasDevanagari('Consumer'), isFalse);
  });

  test('the Devanagari reader only adds Devanagari lines', () {
    const latin = [
      OcrLine('Consumer No 1234', left: 0, top: 10, height: 10),
    ];
    const deva = [
      OcrLine('Consumer N0 1234', left: 0, top: 10, height: 10), // worse Latin
      OcrLine('ग्राहक क्रमांक', left: 0, top: 30, height: 10),
    ];
    final merged = mergeScripts(latin, deva);
    expect(merged.map((l) => l.text), ['Consumer No 1234', 'ग्राहक क्रमांक']);
  });

  test('a line read twice is kept once', () {
    const lines = [
      OcrLine('पत्ता', left: 0, top: 10, height: 10),
      OcrLine('पत्ता', left: 2, top: 12, height: 10),
      OcrLine('पत्ता', left: 0, top: 200, height: 10), // printed again lower
    ];
    expect(dedupeLines(lines), hasLength(2));
  });

  test('Marathi MSEDCL bill with Devanagari digits', () {
    final r = sorter.sort(_marathiBill);
    expect(r.kind?.id, 'utility_bill');
    expect(r.subtype, 'Electricity');
    expect(r.values['Provider'], 'MSEDCL (Mahavitaran)');
    expect(r.values['Consumer number'], '170012345678');
    expect(r.values['Consumer name'], 'प्रसाद धोंडे');
    expect(r.values['Amount'], '₹1,890');
    expect(r.values['Due date'], '15 Oct 2026');
  });

  test('Hindi electricity bill', () {
    final r = sorter.sort(_hindiBill);
    expect(r.kind?.id, 'utility_bill');
    expect(r.values['Provider'], 'JVVNL');
    expect(r.values['Consumer number'], '210012345678');
    expect(r.values['Amount'], '₹2,450');
    expect(r.values['Due date'], '20 Oct 2026');
  });

  test('bilingual Aadhaar: recognised, number still masked', () {
    final r = sorter.sort(_hindiAadhaar);
    expect(r.kind?.id, 'aadhaar');
    expect(r.values['Document number (masked)'], '•••• 2109');
    expect(r.values.values.join(), isNot(contains('4321')));
  });

  test('Marathi 7/12 extract is land, with its area', () {
    final r = sorter.sort(_satbara);
    expect(r.kind?.id, 'property_document');
    final scan = PropertyDocumentParser().parse(normalizeDigits(_satbara));
    expect(scan.area, contains('1.20'));
    expect(scan.area, contains('hectares'));
  });

  test('a PDF with a text layer is read directly; a scan is not', () {
    expect(
        hasReadableText('Consumer No 170012345678 Bill Amount 1,890 '
            'Due Date 15-10-2026'),
        isTrue);
    expect(hasReadableText('  \n\f  Page 1  '), isFalse);
    expect(
        hasReadableText(
            'ग्राहक क्रमांक १७००१२३४५६७८ देय रक्कम १८९० देय दिनांक १५-१०-२०२६'),
        isTrue);
  });
}
