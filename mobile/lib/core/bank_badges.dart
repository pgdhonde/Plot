/// Tijori's own badges for banks: the bank's short name on a tile in a
/// colour close to its own. Our design, not the banks' logos (no logo
/// files, no trademark use).
///
/// Worked out on the phone from the record's opened fields only: the IFSC
/// code first (its first 4 letters name the bank), then the "Bank name"
/// text. Nothing is looked up online.
library;

import 'package:flutter/material.dart';

import '../theme.dart';

class BankBadgeStyle {
  const BankBadgeStyle(this.short, this.background, this.foreground,
      {this.name = ''});

  /// What the tile says, e.g. "SBI".
  final String short;
  final Color background;
  final Color foreground;

  /// The bank's full name, for screen readers; empty for an unknown bank.
  final String name;
}

class _Bank {
  const _Bank(this.ifsc, this.short, this.color, this.name, this.aliases);

  final String ifsc; // the first 4 letters of its IFSC codes
  final String short;
  final Color color;
  final String name;
  final List<String> aliases; // normalised, see [_normalise]
}

/// The 20 main banks. Every colour keeps white text readable (contrast at
/// least 4.5:1; checked by a test).
const _banks = [
  _Bank('SBIN', 'SBI', Color(0xFF1A5EA8), 'State Bank of India',
      ['state bank of india', 'sbi', 'state bank']),
  _Bank('HDFC', 'HDFC', Color(0xFF173B7A), 'HDFC Bank',
      ['hdfc bank', 'hdfc']),
  _Bank('ICIC', 'ICICI', Color(0xFFA8461F), 'ICICI Bank',
      ['icici bank', 'icici']),
  _Bank('UTIB', 'AXIS', Color(0xFF8A1F45), 'Axis Bank',
      ['axis bank', 'axis', 'uti bank']),
  _Bank('KKBK', 'KMB', Color(0xFFC3202F), 'Kotak Mahindra Bank',
      ['kotak mahindra bank', 'kotak bank', 'kotak']),
  _Bank('PUNB', 'PNB', Color(0xFF9E1B32), 'Punjab National Bank',
      ['punjab national bank', 'pnb']),
  _Bank('BARB', 'BOB', Color(0xFFB4460F), 'Bank of Baroda',
      ['bank of baroda', 'bob']),
  _Bank('CNRB', 'CAN', Color(0xFF00579C), 'Canara Bank',
      ['canara bank', 'canara']),
  _Bank('UBIN', 'UBI', Color(0xFFB71C25), 'Union Bank of India',
      ['union bank of india', 'union bank', 'ubi']),
  _Bank('BKID', 'BOI', Color(0xFFA94C14), 'Bank of India',
      ['bank of india', 'boi']),
  _Bank('IDIB', 'IB', Color(0xFF1D4E9E), 'Indian Bank', ['indian bank']),
  _Bank('CBIN', 'CBI', Color(0xFFB71C2B), 'Central Bank of India',
      ['central bank of india', 'central bank', 'cbi']),
  _Bank('IDFB', 'IDFC', Color(0xFF9C1D26), 'IDFC First Bank',
      ['idfc first bank', 'idfc first', 'idfc bank', 'idfc']),
  _Bank('INDB', 'INDUS', Color(0xFF7B2436), 'IndusInd Bank',
      ['indusind bank', 'indusind']),
  _Bank('YESB', 'YES', Color(0xFF0B4C8C), 'Yes Bank', ['yes bank']),
  _Bank('FDRL', 'FED', Color(0xFF0F3D7A), 'Federal Bank',
      ['federal bank']),
  _Bank('MAHB', 'BOM', Color(0xFFB3202A), 'Bank of Maharashtra',
      ['bank of maharashtra', 'mahabank', 'bom']),
  _Bank('IOBA', 'IOB', Color(0xFF1B4F9C), 'Indian Overseas Bank',
      ['indian overseas bank', 'iob']),
  _Bank('UCBA', 'UCO', Color(0xFF1658A5), 'UCO Bank', ['uco bank', 'uco']),
  _Bank('IBKL', 'IDBI', Color(0xFF00715A), 'IDBI Bank',
      ['idbi bank', 'idbi']),
];

/// The colours of every known bank's badge, for the contrast test.
@visibleForTesting
List<Color> get knownBankColors => [for (final b in _banks) b.color];

final _ifsc = RegExp(r'^([A-Z]{4})0[A-Z0-9]{6}$');
const _dropWords = {'ltd', 'limited', 'the', 'pvt', 'private'};

/// Lower case, letters and digits only, single spaces, without "Ltd" and
/// the like: "The HDFC Bank Ltd." → "hdfc bank".
String _normalise(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
    .split(' ')
    .where((w) => w.isNotEmpty && !_dropWords.contains(w))
    .join(' ');

/// Longest names first, so "indian overseas bank" is tried before
/// "indian bank".
final List<(String, _Bank)> _byAlias = [
  for (final b in _banks)
    for (final a in b.aliases) (a, b),
]..sort((x, y) => y.$1.length.compareTo(x.$1.length));

_Bank? _fromIfsc(String? ifsc) {
  final m = _ifsc.firstMatch((ifsc ?? '').trim().toUpperCase());
  if (m == null) return null;
  for (final b in _banks) {
    if (b.ifsc == m[1]) return b;
  }
  return null;
}

_Bank? _fromName(String name) {
  for (final (alias, bank) in _byAlias) {
    if (name == alias || name.startsWith('$alias ')) return bank;
  }
  return null;
}

/// Up to 3 first letters of a bank's name ("Sahakari Co-op Bank" → "SC"),
/// leaving out common words.
String _initials(String name) {
  const skip = {
    'bank', 'of', 'co', 'op', 'operative', 'cooperative', 'and',
  };
  final words = name.split(' ').where((w) => !skip.contains(w)).toList();
  final pick = words.isEmpty ? name.split(' ') : words;
  return pick.take(3).map((w) => w[0].toUpperCase()).join();
}

/// The badge for a bank record from its opened fields, or null when there
/// is nothing to go on (the usual bank icon is shown then).
BankBadgeStyle? bankBadgeFor(Map<String, String>? values) {
  if (values == null) return null;
  final known = _fromIfsc(values['IFSC']) ??
      _fromName(_normalise(values['Bank name'] ?? ''));
  if (known != null) {
    return BankBadgeStyle(known.short, known.color, Colors.white,
        name: known.name);
  }
  final name = _normalise(values['Bank name'] ?? '');
  if (name.isEmpty) return null;
  return BankBadgeStyle(
      _initials(name), TijoriTheme.softAccent, TijoriTheme.accentInk);
}

/// The badge: a rounded tile with the short name.
class BankBadge extends StatelessWidget {
  const BankBadge(this.style, {super.key, this.size = 44, this.border});

  final BankBadgeStyle style;
  final double size;

  /// An outline, for a badge on a dark background.
  final Color? border;

  @override
  Widget build(BuildContext context) {
    final long = style.short.length > 3;
    return Semantics(
      label: style.name.isEmpty ? null : style.name,
      excludeSemantics: true,
      child: Container(
        key: const ValueKey('bank-badge'),
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: style.background,
          borderRadius: BorderRadius.circular(size * 0.27),
          border: border == null ? null : Border.all(color: border!),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              style.short,
              maxLines: 1,
              style: TextStyle(
                color: style.foreground,
                fontSize: size * (long ? 0.25 : 0.3),
                fontWeight: FontWeight.w800,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
