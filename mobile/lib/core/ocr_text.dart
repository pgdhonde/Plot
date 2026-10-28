/// Helpers shared by the parsers that read on-device OCR output
/// ([BillParser], [PropertyDocumentParser]).
library;

final _devanagari = RegExp(r'[ऀ-ॿ]');

/// True if [text] contains Devanagari (Hindi, Marathi) script.
bool hasDevanagari(String text) => _devanagari.hasMatch(text);

/// Devanagari digits (०१२३४५६७८९) as 0-9, so amounts, dates and numbers on
/// Hindi and Marathi documents are read like any other.
String normalizeDigits(String text) => text.replaceAllMapped(
      RegExp(r'[०-९]'),
      (m) => '${m[0]!.codeUnitAt(0) - 0x0966}',
    );

/// The Latin reader's lines, plus the Devanagari reader's lines that
/// actually contain Devanagari (its Latin is less accurate).
List<OcrLine> mergeScripts(List<OcrLine> latin, List<OcrLine> devanagari) => [
      ...latin,
      for (final l in devanagari)
        if (hasDevanagari(l.text)) l,
    ];

/// Drops repeated lines (two engines reading the same printed line).
List<OcrLine> dedupeLines(List<OcrLine> lines) {
  final out = <OcrLine>[];
  for (final l in lines) {
    final dup = out.any((o) =>
        o.text.trim() == l.text.trim() &&
        (o.top - l.top).abs() <= (l.height <= 0 ? 4 : l.height));
    if (!dup) out.add(l);
  }
  return out;
}

/// Non-empty lines of OCR text, with runs of whitespace collapsed.
List<String> ocrLines(String text) => text
    .split(RegExp(r'\r?\n'))
    .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim())
    .where((l) => l.isNotEmpty)
    .toList();

/// Finds [value] after any of [labels] on the same line, else the next line.
String? valueAfter(List<String> lines, List<String> labels, RegExp value) {
  for (var i = 0; i < lines.length; i++) {
    final lower = lines[i].toLowerCase();
    for (final label in labels) {
      final at = lower.indexOf(label);
      if (at < 0) continue;
      final rest = lines[i]
          .substring(at + label.length)
          .replaceFirst(RegExp(r'^[\s:.#\-–=]+'), '');
      final same = value.firstMatch(rest);
      if (same != null) return same.group(1) ?? same.group(0);
      if (i + 1 < lines.length) {
        final next = value.firstMatch(lines[i + 1]);
        if (next != null && next.start <= 2) {
          return next.group(1) ?? next.group(0);
        }
      }
    }
  }
  return null;
}

/// A rupee amount, with or without ₹ / Rs. / INR; the number is group 1.
///
/// The grouped form needs at least one comma, so "1540" is read whole
/// rather than as "154" followed by a stray "0".
final moneyPattern = RegExp(
  r'(?:₹|rs\.?|inr)?\s*([0-9]{1,3}(?:,[0-9]{2,3})+(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)',
  caseSensitive: false,
);

const _datePattern =
    r'(\d{1,2})\s*[/\-.\s]\s*(\d{1,2}|[A-Za-z]{3,9})\s*[/\-.,\s]\s*(\d{2,4})';
final _date = RegExp(_datePattern);

/// A date such as 18/10/2026 or 15-Nov-26; the whole date is group 1.
final datePattern = RegExp('($_datePattern)');

const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6, //
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

/// "18/10/2026" → "18 Oct 2026". Null if [raw] is not a valid date.
String? normalizeDate(String raw) {
  final m = _date.firstMatch(raw);
  if (m == null) return null;
  final day = int.parse(m.group(1)!);
  final monthText = m.group(2)!;
  final month = int.tryParse(monthText) ??
      _months[monthText.substring(0, 3).toLowerCase()];
  var year = int.parse(m.group(3)!);
  if (year < 100) year += 2000;
  if (month == null || month < 1 || month > 12 || day < 1 || day > 31) {
    return null;
  }
  const names = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '$day ${names[month - 1]} $year';
}

/// True if [line] carries a six-digit Indian PIN code.
bool hasPinCode(String line) => RegExp(r'\b[1-9][0-9]{5}\b').hasMatch(line);

/// 1250000.5 → "12,50,000.50" (Indian digit grouping).
String formatIndian(double value) {
  final whole = value.truncate();
  final paise = ((value - whole) * 100).round();
  final digits = whole.toString();
  String grouped;
  if (digits.length <= 3) {
    grouped = digits;
  } else {
    final last3 = digits.substring(digits.length - 3);
    var rest = digits.substring(0, digits.length - 3);
    final parts = <String>[];
    while (rest.length > 2) {
      parts.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) parts.insert(0, rest);
    grouped = '${parts.join(',')},$last3';
  }
  return paise == 0 ? grouped : '$grouped.${paise.toString().padLeft(2, '0')}';
}

/// One line of OCR output and where it sits on the page, in pixels.
class OcrLine {
  const OcrLine(this.text,
      {required this.left, required this.top, required this.height});

  final String text;
  final double left;
  final double top;
  final double height;

  double get centerY => top + height / 2;
}

/// Rebuilds the page's visual rows from OCR lines.
///
/// OCR engines read multi-column layouts a column at a time, so a form like
/// "CONSUMER NUMBER    160010082649" comes back as all the labels, then all
/// the values. Lines whose vertical centres are within half a line height of
/// each other are joined left to right, giving one row per printed line.
String joinOcrRows(List<OcrLine> lines) {
  final sorted = [...lines.where((l) => l.text.trim().isNotEmpty)]
    ..sort((a, b) => a.centerY.compareTo(b.centerY));
  final rows = <List<OcrLine>>[];
  for (final line in sorted) {
    final row = rows.isEmpty ? null : rows.last;
    if (row != null) {
      final first = row.first;
      final tolerance =
          (first.height < line.height ? first.height : line.height) / 2;
      if ((line.centerY - first.centerY).abs() <= tolerance) {
        row.add(line);
        continue;
      }
    }
    rows.add([line]);
  }
  return rows.map((row) {
    row.sort((a, b) => a.left.compareTo(b.left));
    return row.map((l) => l.text.trim()).join(' ');
  }).join('\n');
}
