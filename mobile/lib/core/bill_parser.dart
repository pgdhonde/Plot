/// Extracts key details from the text of an Indian utility or society bill
/// (as produced by on-device OCR).
///
/// OCR output is messy: labels and values may be on the same line
/// ("Consumer No: 000123456789") or on consecutive lines, and amounts may
/// carry ₹ / Rs. / INR. Every extractor therefore looks for a label, then
/// takes the value from the rest of that line or, failing that, the next line.
///
/// Everything here is best-effort; the user always confirms before saving.
library;

import 'ocr_text.dart';

enum BillKind { electricity, maintenance, water, gas, propertyTax, unknown }

class BillScan {
  const BillScan({
    this.kind = BillKind.unknown,
    this.provider,
    this.consumerName,
    this.consumerNumber,
    this.amount,
    this.dueDate,
    this.billingPeriod,
    this.flatNumber,
    this.address,
  });

  final BillKind kind;
  final String? provider;
  final String? consumerName;
  final String? consumerNumber;
  final String? amount;
  final String? dueDate;
  final String? billingPeriod;
  final String? flatNumber;
  final String? address;

  bool get isEmpty =>
      provider == null &&
      consumerName == null &&
      consumerNumber == null &&
      amount == null &&
      dueDate == null &&
      address == null;

  /// "Monthly" / "Quarterly" / "Annual", guessed from the billing period.
  String? get frequency {
    final p = (billingPeriod ?? '').toLowerCase();
    if (p.contains('quarter')) return 'Quarterly';
    if (p.contains('annual') || p.contains('year')) return 'Annual';
    if (p.contains('bi-month') || p.contains('bimonth')) {
      return 'Every 2 months';
    }
    if (p.isNotEmpty || kind == BillKind.electricity) return 'Monthly';
    return null;
  }

  /// Full address including the flat. A flat number alone is not an
  /// address, so this is null unless the bill printed an address.
  String? get fullAddress {
    if (address == null) return null;
    if (flatNumber == null || address!.contains(flatNumber!)) return address;
    return 'Flat $flatNumber, $address';
  }

  /// Values for a form, matched to its field names by meaning.
  /// Only fields with a confident value are returned.
  Map<String, String> valuesFor(List<String> fieldNames) {
    final result = <String, String>{};
    for (final field in fieldNames) {
      final f = field.toLowerCase();
      String? value;
      if (f.contains('location') ||
          f.contains('responsible') ||
          f.contains('paid from')) {
        value = null; // receipt location / person / bank: only the user knows
      } else if (f.contains('name') || f.contains('holder')) {
        value = consumerName;
      } else if (f.contains('provider') ||
          f.contains('society') ||
          f.contains('authority')) {
        value = provider;
      } else if (f.contains('consumer') ||
          f.contains('member') ||
          f.contains('account') ||
          f.contains('assessment') ||
          f.contains('reference')) {
        value = consumerNumber;
      } else if (f.contains('amount')) {
        value = amount;
      } else if (f.contains('due')) {
        value = dueDate;
      } else if (f.contains('frequency')) {
        value = frequency;
      } else if (f.contains('period') || f.contains('tax year')) {
        value = billingPeriod;
      } else if (f.contains('address')) {
        value = fullAddress;
      }
      if (value != null && value.trim().isNotEmpty) {
        result[field] = value.trim();
      }
    }
    return result;
  }
}

class BillParser {
  BillScan parse(String text) {
    final lines = ocrLines(text);
    final kind = _kind(text.toLowerCase());
    return BillScan(
      kind: kind,
      provider: _provider(lines, kind),
      consumerName: _consumerName(lines),
      consumerNumber: _consumerNumber(lines),
      amount: _amount(lines),
      dueDate: _dueDate(lines),
      billingPeriod: _billingPeriod(lines),
      flatNumber: _flat(lines),
      address: _address(lines),
    );
  }

  // ---------------------------------------------------------------------------
  // Kind & provider
  // ---------------------------------------------------------------------------

  static const _electricityProviders = {
    'mahavitaran': 'MSEDCL (Mahavitaran)',
    'महावितरण': 'MSEDCL (Mahavitaran)',
    'mahadiscom': 'MSEDCL (Mahavitaran)',
    'msedcl': 'MSEDCL (Mahavitaran)',
    'maharashtra state electricity': 'MSEDCL (Mahavitaran)',
    'tata power': 'Tata Power',
    'adani electricity': 'Adani Electricity',
    'best undertaking': 'BEST',
    'brihanmumbai electric': 'BEST',
    'bescom': 'BESCOM',
    'tangedco': 'TANGEDCO',
    'tneb': 'TANGEDCO',
    'tsspdcl': 'TSSPDCL',
    'cesc': 'CESC',
    'bses rajdhani': 'BSES Rajdhani',
    'bses yamuna': 'BSES Yamuna',
    'torrent power': 'Torrent Power',
    'kseb': 'KSEB',
    'pspcl': 'PSPCL',
    'uppcl': 'UPPCL',
    'apspdcl': 'APSPDCL',
    'dhbvn': 'DHBVN',
    'jvvnl': 'JVVNL',
  };

  static const _gasProviders = {
    'mahanagar gas': 'Mahanagar Gas',
    'indraprastha gas': 'Indraprastha Gas',
    'gujarat gas': 'Gujarat Gas',
  };

  BillKind _kind(String lower) {
    bool any(List<String> words) => words.any(lower.contains);
    if (any(['property tax', 'assessment year', 'municipal corporation'])) {
      return BillKind.propertyTax;
    }
    if (any([
      'maintenance',
      'housing society',
      'co-operative housing',
      'co-op. housing',
      'chs ltd',
      'sinking fund',
      'apartment owners',
    ])) {
      return BillKind.maintenance;
    }
    if (any([
          'kwh',
          'units consumed',
          'electricity',
          'sanctioned load',
          'वीज',
          'विद्युत',
          'बिजली'
        ]) ||
        _electricityProviders.keys.any(lower.contains)) {
      return BillKind.electricity;
    }
    if (any(['piped natural gas', ' png ', 'scm']) ||
        _gasProviders.keys.any(lower.contains)) {
      return BillKind.gas;
    }
    if (any([
      'water charges',
      'water bill',
      'water supply',
      'पाणीपट्टी',
      'पानी का बिल'
    ])) {
      return BillKind.water;
    }
    return BillKind.unknown;
  }

  String? _provider(List<String> lines, BillKind kind) {
    final lower = lines.join('\n').toLowerCase();
    for (final e in {..._electricityProviders, ..._gasProviders}.entries) {
      if (lower.contains(e.key)) return e.value;
    }
    // Societies: the line carrying the society's registered name.
    final society = RegExp(
      r'(co-?op(erative|\.)?\s+housing\s+society|\bchs\b|housing society|'
      r'apartment owners|owners.? association|welfare association|'
      r'municipal corporation)',
      caseSensitive: false,
    );
    for (final line in lines.take(15)) {
      if (society.hasMatch(line) && line.length <= 80) {
        return _titleCase(line
            .replaceAll(RegExp(r'\(regd\.?\)', caseSensitive: false), '')
            .trim());
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Labelled values
  // ---------------------------------------------------------------------------

  String? _consumerNumber(List<String> lines) => valueAfter(
        lines,
        const [
          'consumer number',
          'consumer no',
          'ग्राहक क्रमांक',
          'ग्राहक क्र',
          'उपभोक्ता संख्या',
          'उपभोक्ता क्रमांक',
          'consumer id',
          'ca number',
          'ca no',
          'contract account',
          'k no',
          'service no',
          'bp no',
          'rr no',
          'ivrs',
          'service connection no',
          'account id',
          'customer id',
          'member no',
          'membership no',
          'property id',
          'property no',
          'assessment no',
          'account no',
        ],
        RegExp(r'([A-Z0-9][A-Z0-9/\-]{4,19})', caseSensitive: false),
      );

  /// Letters (Latin or Devanagari), spaces, dots, apostrophes. Stops at
  /// digits or a colon, so "Name: P DHONDE  Consumer No: 1234" is cut short.
  static final _nameValue =
      RegExp(r"([A-Za-zऀ-ॿ][A-Za-zऀ-ॿ .']{2,60})");

  /// "Name: …" at the start of a line. "Name" elsewhere ("Provider name",
  /// "BU name") is not the consumer.
  static final _startsWithName =
      RegExp(r'^(name|नाव|नांव|नाम)\s*[:.\-]', caseSensitive: false);

  /// The bill-payer's name as printed ("Consumer Name: SHRI P K DHONDE").
  String? _consumerName(List<String> lines) {
    final labelled = valueAfter(
      lines,
      const [
        'consumer name',
        'name of consumer',
        'name of the consumer',
        'customer name',
        'name of customer',
        'member name',
        'name of member',
        'owner name',
        'name of owner',
        'ग्राहकाचे नाव',
        'ग्राहकाचे नांव',
        'ग्राहकाचे नावं',
        'ग्राहकाचे',
        'उपभोक्ता का नाम',
        'उपभोक्ता नाम',
        'ग्राहक का नाम',
      ],
      _nameValue,
    );
    final raw = labelled ??
        valueAfter(
          [for (final l in lines) if (_startsWithName.hasMatch(l)) l],
          const ['name', 'नाव', 'नांव', 'नाम'],
          _nameValue,
        );
    if (raw == null) return null;
    var name = raw
        .replaceFirst(
          RegExp(r'^(shri|smt|mr|mrs|ms|m/s|dr|kum)\.?\s+',
              caseSensitive: false),
          '',
        )
        .replaceFirst(RegExp(r'^(श्रीमती|श्री|सौ|कु)\.?\s+'), '')
        .trim();
    // Labels that run on after the name ("P DHONDE Consumer").
    name = name
        .replaceFirst(
          RegExp(r'\s+(consumer|customer|address|bill|account|mobile|'
              r'category|tariff|ca|bu|pc)\b.*$', caseSensitive: false),
          '',
        )
        .trim();
    if (name.length < 3 || !RegExp(r'[A-Za-zऀ-ॿ]{2}').hasMatch(name)) {
      return null;
    }
    return _titleCase(name);
  }

  String? _amount(List<String> lines) {
    // Most specific first: what is actually payable now.
    for (final labels in const [
      [
        'net amount payable',
        'amount payable',
        'देय रक्कम',
        'निव्वळ देय',
        'देय राशि',
        'कुल देय',
        'total amount payable',
        'payable amount',
      ],
      [
        'total amount due',
        'amount due',
        'total due',
        'net payable',
        'net amount',
      ],
      [
        'bill amount',
        'total amount',
        'grand total',
        'total',
        'बिलाची रक्कम',
        'एकूण रक्कम',
        'कुल राशि'
      ],
    ]) {
      final raw = valueAfter(lines, labels, moneyPattern);
      if (raw == null) continue;
      // "-600" or "600 Cr" is a credit balance: nothing is due, and a
      // less specific label further down must not be read as the amount.
      if (_isCredit(lines, labels, raw)) return null;
      final value = double.tryParse(raw.replaceAll(',', ''));
      if (value == null || value <= 0) continue;
      return '₹${formatIndian(value)}';
    }
    return null;
  }

  bool _isCredit(List<String> lines, List<String> labels, String raw) {
    final amount = RegExp.escape(raw);
    final credit = RegExp(
      '[-–]\\s*(?:₹|rs\\.?|inr)?\\s*$amount\\b|$amount\\s*(?:cr\\b|\\(cr\\))',
      caseSensitive: false,
    );
    return lines.any(
      (l) => labels.any(l.toLowerCase().contains) && credit.hasMatch(l),
    );
  }

  String? _dueDate(List<String> lines) {
    final raw = valueAfter(
      lines,
      const [
        'due date',
        'pay by',
        'last date',
        'payment due',
        'due on',
        'देय दिनांक',
        'अंतिम दिनांक',
        'देय तिथि',
        'अंतिम तिथि',
      ],
      datePattern,
    );
    return raw == null ? null : normalizeDate(raw);
  }

  String? _billingPeriod(List<String> lines) => valueAfter(
        lines,
        const [
          'billing period',
          'bill period',
          'bill month',
          'for the month of',
          'for the quarter',
          'period',
        ],
        RegExp(r'([A-Za-z0-9][A-Za-z0-9 ,/()\-–]{2,40})'),
      )?.trim();

  /// Electricity-bill phrases that contain "unit" or "flat" but are not a
  /// flat: MSEDCL's "Billing Unit 4601" is the board's billing-unit code.
  static final _notAFlat = RegExp(
    r'billing\s+unit|\bbu\b|units?\s+consumed|consumption\s+units?|'
    r'unit\s+rate|per\s+unit|flat\s+rate|flat\s+charges?',
    caseSensitive: false,
  );

  String? _flat(List<String> lines) => valueAfter(
        [for (final l in lines) l.replaceAll(_notAFlat, ' ')],
        const ['flat no', 'flat number', 'unit no', 'flat'],
        RegExp(r'([A-Z]?-?\s?[0-9]{1,5}[A-Z]?)\b', caseSensitive: false),
      )?.replaceAll(' ', '');

  String? _address(List<String> lines) {
    const labels = [
      'supply address',
      'premises address',
      'service address',
      'property address',
      'address',
      'पत्ता',
      'पता',
    ];
    for (var i = 0; i < lines.length; i++) {
      final lower = lines[i].toLowerCase();
      final label = labels.where(lower.contains).firstOrNull;
      if (label == null) continue;
      final parts = <String>[];
      final rest = lines[i]
          .substring(lower.indexOf(label) + label.length)
          .replaceFirst(RegExp(r'^[\s:.\-–]+'), '');
      if (rest.isNotEmpty) parts.add(rest);
      // Continue onto following lines until another label or a PIN code.
      for (var j = i + 1; j < lines.length && parts.length < 4; j++) {
        if (RegExp(r':').hasMatch(lines[j]) && !hasPinCode(lines[j])) break;
        parts.add(lines[j]);
        if (hasPinCode(lines[j])) break;
      }
      if (parts.isEmpty) continue;
      final address = parts.join(', ').replaceAll(RegExp(r',\s*,'), ',');
      if (address.length >= 8) return address;
    }
    return null;
  }

  String _titleCase(String value) {
    if (value != value.toUpperCase()) return value;
    return value
        .toLowerCase()
        .split(' ')
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ')
        .replaceAllMapped(
          RegExp(r'\b(Chs|Ltd)\b'),
          (m) => m[0] == 'Chs' ? 'CHS' : 'Ltd',
        );
  }
}
