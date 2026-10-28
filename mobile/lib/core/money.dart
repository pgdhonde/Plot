/// Rupee amounts as people type them into record fields: "38,20,000",
/// "₹ 85 lakh", "1.2 Cr", "30000". Used by the category pages' calculators;
/// values never leave the device unencrypted.
library;

final _number = RegExp(r'[0-9][0-9,]*(?:\.[0-9]+)?');

/// The amount in rupees, or null if [text] holds no number.
double? parseRupees(String? text) {
  if (text == null) return null;
  final lower = text.toLowerCase();
  final m = _number.firstMatch(lower);
  if (m == null) return null;
  final value = double.tryParse(m[0]!.replaceAll(',', ''));
  if (value == null) return null;
  final unit = lower.substring(m.end).trim();
  if (RegExp(r'^(cr|crore)').hasMatch(unit)) return value * 1e7;
  if (RegExp(r'^(l\b|lac|lakh|lk)').hasMatch(unit)) return value * 1e5;
  if (RegExp(r'^k\b').hasMatch(unit)) return value * 1e3;
  return value;
}

/// Short Indian form: "₹85.0L", "₹1.25Cr", "₹30,000".
String formatRupeesShort(double rupees) {
  final sign = rupees < 0 ? '-' : '';
  final v = rupees.abs();
  if (v >= 1e7) return '$sign₹${_trim(v / 1e7)}Cr';
  if (v >= 1e5) return '$sign₹${_trim(v / 1e5)}L';
  return '$sign₹${groupIndian(v.round())}';
}

String _trim(double v) => v >= 100
    ? v.toStringAsFixed(0)
    // 85.00 → 85, 2.50 → 2.5, 12.75 stays.
    : v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

/// 3820000 → "38,20,000".
String groupIndian(int value) {
  final digits = value.abs().toString();
  if (digits.length <= 3) return '${value < 0 ? '-' : ''}$digits';
  final last3 = digits.substring(digits.length - 3);
  var rest = digits.substring(0, digits.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '${value < 0 ? '-' : ''}${parts.join(',')},$last3';
}
