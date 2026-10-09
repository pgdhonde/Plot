import 'package:intl/intl.dart';

/// Record fields that hold a single calendar date ("Renewal date",
/// "Valid until", "Service due"…) get a date picker, and are stored as text
/// like "15 Nov 2026" — the same format bill scanning produces.
///
/// Free-text fields such as "Date / period" or "Date / occasion" stay text.
bool isDateField(String field) {
  final f = field.toLowerCase();
  if (f.contains('/')) return false;
  return f.contains('date') ||
      f.contains('expiry') ||
      f.contains('valid until') ||
      f.contains('service due') ||
      f.contains('next appointment') ||
      f.contains('next vaccination') ||
      f.contains('last reviewed');
}

final _display = DateFormat('d MMM yyyy');

String formatFieldDate(DateTime date) => _display.format(date);

/// Parses what a date field may contain: "15 Nov 2026", "15/11/2026",
/// "15-11-2026" or "2026-11-15". Returns null for anything else.
DateTime? parseFieldDate(String value) {
  final v = value.trim();
  if (v.isEmpty) return null;
  try {
    return _display.parseStrict(v);
  } on FormatException {
    // fall through
  }
  final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(v);
  if (iso != null) {
    return _valid(int.parse(iso[1]!), int.parse(iso[2]!), int.parse(iso[3]!));
  }
  final dmy = RegExp(r'^(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{4})$').firstMatch(v);
  if (dmy != null) {
    return _valid(int.parse(dmy[3]!), int.parse(dmy[2]!), int.parse(dmy[1]!));
  }
  return null;
}

DateTime? _valid(int y, int m, int d) {
  final date = DateTime(y, m, d);
  // Reject rollovers like 31/02.
  return date.year == y && date.month == m && date.day == d ? date : null;
}
