import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// The Emergency Kit (ADR-006): one printable page with the user's backup
/// codes. Built entirely on this device with the PDF standard fonts — no
/// font download, nothing sent anywhere.
///
/// The standard fonts cover Latin-1 only, so the text here stays plain.
Future<Uint8List> buildEmergencyKitPdf({
  required List<String> codes,
  required String email,
  required DateTime createdOn,
}) {
  final doc = pw.Document(
    title: 'Tijori Emergency Kit',
    author: 'Tijori',
    theme: pw.ThemeData.withFont(
      base: pw.Font.helvetica(),
      bold: pw.Font.helveticaBold(),
    ),
  );
  final mono = pw.Font.courierBold();
  const ink = PdfColor.fromInt(0xFF142441);
  const muted = PdfColor.fromInt(0xFF65748A);

  pw.Widget code(int i, String value) => pw.Container(
        padding: const pw.EdgeInsets.symmetric(vertical: 9, horizontal: 10),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: PdfColors.grey400),
          borderRadius: pw.BorderRadius.circular(6),
        ),
        child: pw.Row(children: [
          pw.Container(
            width: 11,
            height: 11,
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey600),
            ),
          ),
          pw.SizedBox(width: 8),
          pw.Text('${i + 1}.',
              style: const pw.TextStyle(fontSize: 11, color: muted)),
          pw.SizedBox(width: 6),
          pw.Text(value,
              style: pw.TextStyle(font: mono, fontSize: 14, color: ink)),
        ]),
      );

  doc.addPage(pw.Page(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(40),
    build: (_) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text('Tijori Emergency Kit',
            style: const pw.TextStyle(
                fontSize: 24, fontWeight: pw.FontWeight.bold, color: ink)),
        pw.SizedBox(height: 4),
        pw.Text('Account: $email',
            style: const pw.TextStyle(fontSize: 12, color: ink)),
        pw.Text('Made on ${DateFormat('d MMMM yyyy').format(createdOn)}',
            style: const pw.TextStyle(fontSize: 11, color: muted)),
        pw.SizedBox(height: 18),
        pw.Text(
          'These backup codes open your Tijori account on a new phone or '
          'computer if you lose your device. Each code works once. Tick it '
          'off when you use it.',
          style: const pw.TextStyle(fontSize: 11.5, lineSpacing: 2),
        ),
        pw.SizedBox(height: 16),
        pw.GridView(
          crossAxisCount: 2,
          childAspectRatio: 0.16,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          children: [
            for (final (i, c) in codes.indexed) code(i, c),
          ],
        ),
        pw.SizedBox(height: 22),
        pw.Text('Lost your phone?',
            style: const pw.TextStyle(
                fontSize: 13, fontWeight: pw.FontWeight.bold, color: ink)),
        pw.SizedBox(height: 6),
        for (final step in const [
          '1. Install Tijori on the new device and sign in with your email '
              'and password.',
          '2. Choose "Use a backup code".',
          '3. Enter the codes sent to your email and mobile, then any one '
              'unused code from this page.',
          '4. Make new codes afterwards: More > Recovery.',
        ])
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 3),
            child: pw.Text(step, style: const pw.TextStyle(fontSize: 11)),
          ),
        pw.SizedBox(height: 18),
        pw.Container(
          padding: const pw.EdgeInsets.all(12),
          decoration: pw.BoxDecoration(
            color: const PdfColor.fromInt(0xFFFFF4E5),
            borderRadius: pw.BorderRadius.circular(6),
          ),
          child: pw.Text(
            'Keep this page private and safe - for example in a bank locker '
            'or with your will. Do not photograph it or store it in your '
            'phone\'s photos. Tijori never asks for these codes by phone, '
            'email or message.',
            style: const pw.TextStyle(fontSize: 10.5, color: ink),
          ),
        ),
      ],
    ),
  ));
  return doc.save();
}
