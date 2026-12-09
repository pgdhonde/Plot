// ADR-020: Office, CSV and text files are checked on the device before they
// are encrypted.
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/file_checks.dart';
import 'package:tijori/models/attachment_models.dart';

Uint8List zip(List<String> parts) {
  final a = Archive();
  for (final p in parts) {
    a.addFile(ArchiveFile.bytes(p, utf8.encode('<x/>')));
  }
  return Uint8List.fromList(ZipEncoder().encodeBytes(a));
}

void main() {
  const docx = ['[Content_Types].xml', '_rels/.rels', 'word/document.xml'];
  const xlsx = ['[Content_Types].xml', '_rels/.rels', 'xl/workbook.xml'];
  const pptx = ['[Content_Types].xml', '_rels/.rels', 'ppt/presentation.xml'];

  test('real Word, Excel and PowerPoint files pass', () {
    expect(attachmentProblem('lease.docx', zip(docx)), isNull);
    expect(attachmentProblem('Budget.XLSX', zip(xlsx)), isNull);
    expect(attachmentProblem('plan.pptx', zip(pptx)), isNull);
  });

  test('macros and ActiveX are refused, whatever the name says', () {
    expect(attachmentProblem('a.docx', zip([...docx, 'word/vbaProject.bin'])),
        macroMessage);
    expect(attachmentProblem('a.xlsx', zip([...xlsx, 'xl/macrosheets/sheet1.xml'])),
        macroMessage);
    expect(attachmentProblem('a.pptx', zip([...pptx, 'ppt/activeX/activeX1.xml'])),
        macroMessage);
  });

  test('old and macro-enabled formats are refused by name', () {
    for (final name in ['a.doc', 'a.xls', 'a.ppt']) {
      expect(attachmentProblem(name, Uint8List(4)), oldOfficeMessage, reason: name);
    }
    for (final name in ['a.docm', 'a.xlsm', 'a.pptm', 'a.xlsb']) {
      expect(attachmentProblem(name, Uint8List(4)), macroMessage, reason: name);
    }
  });

  test('a renamed or broken file is caught', () {
    expect(attachmentProblem('report.docx', zip(xlsx)), notRealMessage('Word'));
    expect(attachmentProblem('report.xlsx', zip(['word/document.xml'])),
        notRealMessage('Excel'));
    // Password-protected Office files aren't zip packages.
    final ole = Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]);
    expect(attachmentProblem('secret.docx', ole), uncheckableMessage);
  });

  test('CSV and text must be text', () {
    expect(attachmentProblem('bank.csv', utf8.encode('date,amount\n1/1,500\n')),
        isNull);
    expect(attachmentProblem('notes.txt', utf8.encode('नमस्ते, Tijori')), isNull);
    expect(attachmentProblem('empty.txt', Uint8List(0)), isNull);
    final binary = Uint8List.fromList([0x4D, 0x5A, 0x90, 0x00, 0x03, 0x00]);
    expect(attachmentProblem('setup.txt', binary), notTextMessage);
    // Excel's "Unicode text" export: UTF-16 with a BOM.
    final utf16 = Uint8List.fromList(
        [0xFF, 0xFE, for (final c in 'a,b'.codeUnits) ...[c, 0]]);
    expect(decodeTextFile(utf16), 'a,b');
  });

  test('photos and PDFs are unchanged', () {
    expect(attachmentProblem('bill.jpg', Uint8List(10)), isNull);
    expect(attachmentProblem('deed.pdf', Uint8List(10)), isNull);
  });

  test('types and labels', () {
    expect(attachmentMimeType('a.docx'), wordMime);
    expect(attachmentMimeType('a.xlsx'), excelMime);
    expect(attachmentMimeType('a.pptx'), powerPointMime);
    expect(attachmentMimeType('a.csv'), 'text/csv');
    expect(attachmentMimeType('a.txt'), 'text/plain');
    expect(attachmentMimeType('a.doc'), isNull);
    expect(isOfficeMime(excelMime), isTrue);
    expect(isOfficeMime('application/pdf'), isFalse);
    expect(isTextMime('text/csv'), isTrue);
    expect(officeKind(powerPointMime), 'PowerPoint');
    expect(pickableExtensions, containsAll(['docx', 'doc', 'docm', 'csv']));
  });
}
