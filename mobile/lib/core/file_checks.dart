import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Checks on this device before a file is encrypted (ADR-020). The server
/// only ever sees ciphertext, so this is the only place a file's content
/// can be checked.

/// Office formats Tijori accepts: extension -> (name shown, folder its
/// content must be in).
const _officeKinds = {
  'docx': ('Word', 'word/'),
  'xlsx': ('Excel', 'xl/'),
  'pptx': ('PowerPoint', 'ppt/'),
};

const _oldOffice = {'doc', 'xls', 'ppt', 'dot', 'xlt', 'pot', 'pps'};
const _macroOffice = {
  'docm', 'dotm', 'xlsm', 'xltm', 'xlsb', 'xlam', 'pptm', 'potm', 'ppsm', 'ppam',
};
const _textKinds = {'txt', 'csv'};

/// Every extension the file picker offers: the accepted ones, plus the
/// refused Office ones so the person gets an explanation, not silence.
const pickableExtensions = [
  'jpg', 'jpeg', 'png', 'webp', 'heic', 'pdf',
  'docx', 'xlsx', 'pptx', 'csv', 'txt',
  ..._oldOffice, ..._macroOffice,
];

const oldOfficeMessage =
    "Old Word, Excel and PowerPoint files (.doc, .xls, .ppt) can't be added. "
    'Open it and save it as .docx, .xlsx or .pptx, then try again.';
const macroMessage =
    "This file contains macros (small programs), so it can't be added to "
    'Tijori. Save a copy without macros (.docx, .xlsx or .pptx) and try again.';
const uncheckableMessage =
    "This file couldn't be checked. It may be password-protected or damaged. "
    'Remove the password and try again.';
const notTextMessage =
    "This file doesn't look like a text file, so it can't be added.";

String notRealMessage(String kind) =>
    "This file isn't a real $kind file. Check it's the right file and try again.";

String _extension(String fileName) {
  final dot = fileName.lastIndexOf('.');
  return dot < 0 ? '' : fileName.substring(dot + 1).toLowerCase();
}

/// Null when [fileName] may be attached as it is, otherwise the message to
/// show. Images and PDFs pass through unchanged (as before ADR-020).
String? attachmentProblem(String fileName, Uint8List bytes) {
  final ext = _extension(fileName);
  if (_oldOffice.contains(ext)) return oldOfficeMessage;
  if (_macroOffice.contains(ext)) return macroMessage;
  final office = _officeKinds[ext];
  if (office != null) return _officeProblem(bytes, office.$1, office.$2);
  if (_textKinds.contains(ext)) {
    return decodeTextFile(bytes) == null ? notTextMessage : null;
  }
  return null;
}

String? _officeProblem(Uint8List bytes, String kind, String folder) {
  // Password-protected Office files aren't zip packages at all.
  final isZip = bytes.length >= 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4B &&
      bytes[2] == 0x03 &&
      bytes[3] == 0x04;
  if (!isZip) return uncheckableMessage;
  final List<String> names;
  try {
    // Reads the list of parts only; nothing is unpacked.
    names = [
      for (final f in ZipDecoder().decodeBytes(bytes)) f.name.toLowerCase(),
    ];
  } catch (_) {
    return uncheckableMessage;
  }
  for (final n in names) {
    if (n.endsWith('vbaproject.bin') ||
        n.endsWith('vbadata.xml') ||
        n.contains('/activex/') ||
        n.contains('/macrosheets/')) {
      return macroMessage;
    }
  }
  final isPackage = names.contains('[content_types].xml');
  final hasContent = names.any((n) => n.startsWith(folder));
  if (!isPackage || !hasContent) return notRealMessage(kind);
  return null;
}

/// The text of a .txt or .csv file, or null when it isn't text. Reads UTF-8
/// (with or without a BOM) and UTF-16 with a BOM (Excel's "Unicode text").
String? decodeTextFile(Uint8List bytes) {
  String text;
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    text = _utf16(bytes.sublist(2), littleEndian: true);
  } else if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    text = _utf16(bytes.sublist(2), littleEndian: false);
  } else {
    var start = 0;
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      start = 3;
    }
    if (bytes.sublist(start).contains(0)) return null;
    text = utf8.decode(bytes.sublist(start), allowMalformed: true);
  }
  if (text.isEmpty) return text;
  // Binary data shows up as control characters and undecodable bytes.
  var odd = 0;
  for (final c in text.runes) {
    final control = c < 0x20 && c != 0x09 && c != 0x0A && c != 0x0D && c != 0x0C;
    if (control || c == 0xFFFD) odd++;
  }
  return odd * 100 > text.length ? null : text;
}

String _utf16(Uint8List bytes, {required bool littleEndian}) {
  final data = ByteData.sublistView(bytes);
  final units = <int>[
    for (var i = 0; i + 1 < bytes.length; i += 2)
      data.getUint16(i, littleEndian ? Endian.little : Endian.big),
  ];
  return String.fromCharCodes(units);
}
