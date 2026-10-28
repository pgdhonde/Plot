/// Small, pure helpers the document readers share: finding a value next to
/// a label, and cleaning up dates, amounts and ID numbers. Everything here
/// runs on the device.
library;

import 'package:intl/intl.dart';

import '../core/date_fields.dart';

/// The document's text as trimmed, non-empty lines.
List<String> linesOf(String text) => [
      for (final l in text.split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    ];

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// The text after [labels] on the same line (after ":" or "-"), or the next
/// line when the label stands alone. Null when no label is found.
String? valueAfter(List<String> lines, List<String> labels) {
  for (var i = 0; i < lines.length; i++) {
    final lower = _norm(lines[i]);
    for (final label in labels) {
      final at = lower.indexOf(label);
      if (at < 0) continue;
      var rest = lines[i].substring(
              (at + label.length).clamp(0, lines[i].length))
          .replaceFirst(RegExp(r'^[\s:\-–.#]+'), '')
          .trim();
      if (rest.isEmpty && i + 1 < lines.length) rest = lines[i + 1].trim();
      if (rest.isNotEmpty) return rest;
    }
  }
  return null;
}

/// The first match of [pattern] on a line containing one of [labels] (or on
/// the line after it). Returns group 1 if the pattern has groups.
String? matchNear(List<String> lines, List<String> labels, RegExp pattern) {
  for (var i = 0; i < lines.length; i++) {
    final lower = _norm(lines[i]);
    if (!labels.any(lower.contains)) continue;
    for (final line in [lines[i], if (i + 1 < lines.length) lines[i + 1]]) {
      final m = pattern.firstMatch(line);
      if (m != null) return (m.groupCount > 0 ? m[1] : m[0])?.trim();
    }
  }
  return null;
}

// -----------------------------------------------------------------------------
// Dates
// -----------------------------------------------------------------------------

final _dateIn = RegExp(
  r'(\d{1,2}[\/\-.]\d{1,2}[\/\-.]\d{4})'
  r'|(\d{1,2}[\s\-]+(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*[\s\-,]+\d{4})'
  r'|(\d{4}-\d{2}-\d{2})',
  caseSensitive: false,
);

/// Turns a date found in a document into the app's "15 Nov 2026" format.
String? cleanDate(String raw) {
  final v = raw.trim().replaceAll(RegExp(r'[,\s]+'), ' ');
  final direct = parseFieldDate(v.replaceAll(' ', ''));
  if (direct != null) return formatFieldDate(direct);
  for (final f in ['d MMM yyyy', 'd MMMM yyyy', 'd-MMM-yyyy', 'd-MMMM-yyyy']) {
    try {
      final parsed = DateFormat(f).parseLoose(v.replaceAll('-', ' '));
      return formatFieldDate(parsed);
    } on FormatException {
      // try the next format
    }
  }
  return null;
}

/// Every date on [line], cleaned, in order.
List<String> datesIn(String line) => [
      for (final m in _dateIn.allMatches(line))
        if (cleanDate(m[0]!) case final d?) d,
    ];

/// The date next to [labels]. [last] picks the last date on that line (e.g.
/// the end of "Period: 01/04/2026 to 31/03/2027").
String? dateNear(List<String> lines, List<String> labels, {bool last = false}) {
  for (var i = 0; i < lines.length; i++) {
    final lower = _norm(lines[i]);
    if (!labels.any(lower.contains)) continue;
    for (final line in [lines[i], if (i + 1 < lines.length) lines[i + 1]]) {
      final found = datesIn(line);
      if (found.isNotEmpty) return last ? found.last : found.first;
    }
  }
  return null;
}

// -----------------------------------------------------------------------------
// Amounts
// -----------------------------------------------------------------------------

final _amount = RegExp(
  r'(?:₹|rs\.?|inr)?\s*([0-9]{1,3}(?:,[0-9]{2,3})+(?:\.\d{1,2})?|[0-9]{3,}(?:\.\d{1,2})?)',
  caseSensitive: false,
);

/// The amount next to [labels], as digits with Indian grouping kept
/// ("5,00,000"), without the currency sign.
String? amountNear(List<String> lines, List<String> labels) {
  for (var i = 0; i < lines.length; i++) {
    final lower = _norm(lines[i]);
    if (!labels.any(lower.contains)) continue;
    for (final line in [lines[i], if (i + 1 < lines.length) lines[i + 1]]) {
      // Skip dates and percentages so "15/11/2026" isn't read as 15.
      final cleaned = line
          .replaceAll(_dateIn, ' ')
          .replaceAll(RegExp(r'\d+(\.\d+)?\s*%'), ' ');
      final m = _amount.firstMatch(cleaned);
      if (m != null) return m[1]!.replaceFirst(RegExp(r'\.0+$'), '');
    }
  }
  return null;
}

// -----------------------------------------------------------------------------
// Identifiers
// -----------------------------------------------------------------------------

final panPattern = RegExp(r'\b([A-Z]{5}[0-9]{4}[A-Z])\b');
final aadhaarPattern = RegExp(r'(?<!\d\s*)(\d{4}\s*\d{4}\s*\d{4})(?!\s*\d)');
final ifscPattern = RegExp(r'\b([A-Z]{4}0[A-Z0-9]{6})\b');
final vehicleNumberPattern =
    RegExp(r'\b([A-Z]{2}[\s\-]?\d{1,2}[\s\-]?[A-Z]{0,3}[\s\-]?\d{4})\b');

/// Keeps only the last 4 characters: "•••• 1234". ID numbers are stored
/// masked (Aadhaar especially should not be kept in full).
String maskId(String value) {
  final v = value.replaceAll(RegExp(r'\s+'), '');
  if (v.length <= 4) return v;
  return '•••• ${v.substring(v.length - 4)}';
}

/// Lower-case letters and digits only, for comparing references.
String compactId(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// The first known name (insurer, bank…) that appears in [text].
String? knownName(String text, List<String> names) {
  final lower = _norm(text);
  for (final n in names) {
    if (lower.contains(n.toLowerCase())) return n;
  }
  return null;
}

/// A person's name after a label, cleaned of trailing noise.
String? nameAfter(List<String> lines, List<String> labels) {
  final raw = valueAfter(lines, labels);
  if (raw == null) return null;
  final name = raw
      .split(RegExp(r'\s{2,}|\||,|\(|\d'))
      .first
      .replaceAll(RegExp(r'^(mr|mrs|ms|shri|smt)\.?\s+', caseSensitive: false), '')
      .trim();
  return name.length >= 3 ? _title(name) : null;
}

String _title(String s) => s
    .toLowerCase()
    .split(' ')
    .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1))
    .join(' ');
