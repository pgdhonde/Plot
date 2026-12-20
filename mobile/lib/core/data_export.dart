import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Download my data (ADR-018 §5): one ZIP built on this device from what it
/// has already decrypted. Nothing here talks to the server.

class ExportFile {
  const ExportFile({required this.name, required this.bytes});
  final String name;
  final Uint8List bytes;
}

class ExportRecord {
  const ExportRecord({
    required this.family,
    required this.category,
    required this.title,
    required this.values,
    this.files = const [],
    this.missingFiles = 0,
    this.largeFiles = const [],
  });

  final String family;
  final String category;
  final String title;
  final Map<String, String> values;
  final List<ExportFile> files;

  /// Files that couldn't be downloaded or opened.
  final int missingFiles;

  /// Names of files too large for the ZIP ([exportFileMaxBytes]): saved from
  /// their record instead.
  final List<String> largeFiles;
}

/// The largest document put in the ZIP. The whole ZIP is built in memory
/// (the save dialog takes it in one piece), so bigger files (ADR-023 allows
/// up to 200 MB) are listed instead and saved from their record.
const exportFileMaxBytes = 50 * 1024 * 1024;

const exportFolder = 'Tijori data';

/// "tijori-data-2026-12-05.zip".
String exportFileName(DateTime at) =>
    'tijori-data-${DateFormat('yyyy-MM-dd').format(at)}.zip';

/// The ZIP: a readable PDF of every record, the same details as JSON (exact
/// text in any script), and the documents in folders by family, category
/// and record.
Future<Uint8List> buildDataZip({
  required String account,
  required DateTime at,
  required List<ExportRecord> records,
}) async {
  final archive = Archive();
  void add(String path, List<int> bytes) =>
      archive.addFile(ArchiveFile.bytes('$exportFolder/$path', bytes));

  add('Tijori records.pdf', await _pdf(account, at, records));
  add('records.json', utf8.encode(const JsonEncoder.withIndent('  ').convert({
    'account': account,
    'exported_at': at.toUtc().toIso8601String(),
    'records': [
      for (final r in records)
        {
          'family': r.family,
          'category': r.category,
          'title': r.title,
          'details': r.values,
          'documents': [for (final f in r.files) f.name],
          if (r.largeFiles.isNotEmpty) 'documents_not_included': r.largeFiles,
        },
    ],
  })));
  add('README.txt', utf8.encode(_readme(at, records)));

  final used = <String>{};
  for (final r in records) {
    final folder = [
      _safe(r.family.isEmpty ? 'Family' : r.family),
      _safe(r.category),
      _safe(r.title.isEmpty ? r.category : r.title),
    ].join('/');
    for (final f in r.files) {
      add(_unique('documents/$folder/${_safe(f.name)}', used), f.bytes);
    }
  }
  return ZipEncoder().encodeBytes(archive);
}

String _readme(DateTime at, List<ExportRecord> records) {
  final files = records.fold<int>(0, (n, r) => n + r.files.length);
  final missing = records.fold<int>(0, (n, r) => n + r.missingFiles);
  final large = [
    for (final r in records)
      for (final name in r.largeFiles) '  ${r.title.isEmpty ? r.category : r.title}: $name',
  ];
  return [
    'Your Tijori data, downloaded on '
        '${DateFormat('d MMM yyyy, h:mm a').format(at)}.',
    '',
    '- Tijori records.pdf: every record and its details, easy to read.',
    '- records.json: the same details, exactly as written (any language).',
    '- documents/: your uploaded documents ($files), by family, category '
        'and record.',
    if (missing > 0)
      '- $missing document(s) could not be downloaded and are not included.',
    if (large.isNotEmpty) ...[
      '- ${large.length} large document(s), over '
          '${exportFileMaxBytes ~/ (1024 * 1024)} MB each, are not in this '
          'ZIP. Open each one from its record in Tijori to save it:',
      ...large,
    ],
    '',
    'This file is not encrypted. Keep it somewhere safe and delete it when '
        'you no longer need it.',
  ].join('\n');
}

/// A name that is safe as one ZIP path segment.
String _safe(String name) {
  final s = name
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
      .replaceAll(RegExp(r'^\.+'), '_')
      .trim();
  if (s.isEmpty) return '_';
  return s.length > 80 ? s.substring(0, 80) : s;
}

String _unique(String path, Set<String> used) {
  if (used.add(path)) return path;
  final dot = path.lastIndexOf('.');
  final slash = path.lastIndexOf('/');
  final hasExt = dot > slash + 1;
  final stem = hasExt ? path.substring(0, dot) : path;
  final ext = hasExt ? path.substring(dot) : '';
  for (var i = 2;; i++) {
    final next = '$stem ($i)$ext';
    if (used.add(next)) return next;
  }
}

/// The PDF's built-in fonts only draw plain English letters; anything else
/// shows as "?" here and exactly as written in records.json.
String _latin(String s) => String.fromCharCodes(
    s.runes.map((c) => c == 0x0A || (c >= 0x20 && c <= 0x7E) ? c : 0x3F));

Future<Uint8List> _pdf(String account, DateTime at, List<ExportRecord> records) {
  const ink = PdfColor.fromInt(0xFF1F2340);
  const muted = PdfColor.fromInt(0xFF6B7080);
  final doc = pw.Document(
    title: 'Your Tijori data',
    theme: pw.ThemeData.withFont(
      base: pw.Font.helvetica(),
      bold: pw.Font.helveticaBold(),
    ),
  );
  final byFamily = <String, List<ExportRecord>>{};
  for (final r in records) {
    byFamily.putIfAbsent(r.family, () => []).add(r);
  }
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(36),
    build: (_) => [
      pw.Text('Your Tijori data',
          style: const pw.TextStyle(
              fontSize: 22, fontWeight: pw.FontWeight.bold, color: ink)),
      pw.SizedBox(height: 4),
      pw.Text(
          _latin('$account  -  downloaded '
              '${DateFormat('d MMM yyyy').format(at)}  -  '
              '${records.length} records'),
          style: const pw.TextStyle(color: muted, fontSize: 10)),
      if (records.isEmpty) ...[
        pw.SizedBox(height: 16),
        pw.Text('No records.'),
      ],
      for (final family in byFamily.entries) ...[
        pw.SizedBox(height: 18),
        pw.Text(_latin('${family.key} family'),
            style: const pw.TextStyle(
                fontSize: 16, fontWeight: pw.FontWeight.bold, color: ink)),
        for (final r in family.value) ...[
          pw.SizedBox(height: 10),
          pw.Text(_latin('${r.title.isEmpty ? r.category : r.title}  -  ${r.category}'),
              style: const pw.TextStyle(fontWeight: pw.FontWeight.bold, color: ink)),
          for (final v in r.values.entries)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 2, left: 10),
              child: pw.Text(_latin('${v.key}: ${v.value}'),
                  style: const pw.TextStyle(fontSize: 10)),
            ),
          if (r.files.isNotEmpty)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 2, left: 10),
              child: pw.Text(
                  _latin('Documents: ${r.files.map((f) => f.name).join(', ')}'),
                  style: const pw.TextStyle(fontSize: 10, color: muted)),
            ),
        ],
      ],
    ],
  ));
  return doc.save();
}
