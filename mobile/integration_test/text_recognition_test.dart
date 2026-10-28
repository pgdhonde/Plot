// Runs the real on-device OCR (Windows OCR or ML Kit) on sample bill images,
// through the same service the Scan buttons use.
//
//   flutter test integration_test -d windows \
//     --dart-define=OCR_SAMPLES=D:\path\to\folder
//
// The folder should hold bill.png (a Marathi Mahavitaran bill) and/or
// bill1.png (an English two-column electricity bill); missing ones are skipped.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tijori/core/bill_parser.dart';
import 'package:tijori/core/property_document_parser.dart';
import 'package:tijori/core/text_recognition_service.dart';

const _samples = String.fromEnvironment('OCR_SAMPLES');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final ocr = TextRecognitionService();

  String sample(String name) => '$_samples${Platform.pathSeparator}$name';
  bool missing(String name) =>
      _samples.isEmpty || !File(sample(name)).existsSync();

  testWidgets('two-column electricity bill fills the bill form',
      (tester) async {
    final text = await ocr.recognize(sample('bill1.png'));
    // ignore: avoid_print
    print('--- bill1.png ---\n$text');
    final bill = BillParser().parse(text);
    expect(bill.consumerNumber, '160010082649');
    expect(bill.amount, '₹600');
    expect(bill.dueDate, '2 Jul 2013');
  }, skip: missing('bill1.png'));

  testWidgets('Marathi electricity bill fills the property form',
      (tester) async {
    final text = await ocr.recognize(sample('bill.png'));
    // ignore: avoid_print
    print('--- bill.png ---\n$text');
    final scan = PropertyDocumentParser().parse(text);
    expect(scan.address, endsWith('410206'));
    expect(scan.use, 'Residential');
    expect(scan.subtype, 'Apartment');
  }, skip: missing('bill.png'));
}
