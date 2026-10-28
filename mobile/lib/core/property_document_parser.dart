import 'bill_parser.dart';
import 'ocr_text.dart';

/// Extracts property details from the text of a property document — a
/// property tax bill, sale deed, agreement for sale or Index II — as
/// produced by on-device OCR.
///
/// Everything here is best-effort; the user always confirms before saving.
class PropertyScan {
  const PropertyScan({
    this.address,
    this.area,
    this.value,
    this.acquisitionDate,
    this.ownership,
    this.use,
    this.subtype,
  });

  final String? address;
  final String? area;
  final String? value;
  final String? acquisitionDate;
  final String? ownership;
  final String? use;

  /// Best guess among the property category's types ("Apartment", "Land"…).
  final String? subtype;

  bool get isEmpty =>
      address == null &&
      area == null &&
      value == null &&
      acquisitionDate == null &&
      ownership == null &&
      use == null;

  /// Values for a form, matched to its field names by meaning.
  /// Only fields with a confident value are returned.
  Map<String, String> valuesFor(List<String> fieldNames) {
    final result = <String, String>{};
    for (final field in fieldNames) {
      final f = field.toLowerCase();
      String? value;
      if (f.contains('address') || f.contains('location')) {
        value = address;
      } else if (f.contains('area')) {
        value = area;
      } else if (f.contains('value')) {
        value = this.value;
      } else if (f.contains('ownership')) {
        value = ownership;
      } else if (f.contains('acquisition') || f.contains('purchase date')) {
        value = acquisitionDate;
      } else if (f.endsWith(' use') || f == 'use') {
        value = use;
      }
      if (value != null && value.trim().isNotEmpty) {
        result[field] = value.trim();
      }
    }
    return result;
  }
}

class PropertyDocumentParser {
  PropertyScan parse(String text) {
    final lines = ocrLines(text);
    final lower = text.toLowerCase();
    return PropertyScan(
      address: _address(lines) ??
          BillParser().parse(text).fullAddress ??
          _unlabelledAddress(lines),
      area: _area(lines),
      value: _value(lines),
      acquisitionDate: _acquisitionDate(lines),
      ownership: _ownership(lower),
      use: _use(lines, lower),
      subtype: _subtype(lower),
    );
  }

  /// Labels that introduce the property itself, not a party's residence.
  static const _addressLabels = [
    'property address',
    'address of the property',
    'address of property',
    'situated at',
    'situate at',
    'lying and being at',
    'premises at',
    // Marathi / Hindi
    'मिळकतीचा पत्ता',
    'मालमत्तेचा पत्ता',
    'संपत्ति का पता',
    'पत्ता',
    'पता',
  ];

  String? _address(List<String> lines) {
    for (var i = 0; i < lines.length; i++) {
      final lower = lines[i].toLowerCase();
      final label = _addressLabels.where(lower.contains).firstOrNull;
      if (label == null) continue;
      final parts = <String>[];
      final rest = lines[i]
          .substring(lower.indexOf(label) + label.length)
          .replaceFirst(RegExp(r'^[\s:.\-–]+'), '');
      if (rest.isNotEmpty) parts.add(rest);
      // Continue onto following lines until another label or a PIN code.
      if (!hasPinCode(rest)) {
        for (var j = i + 1; j < lines.length && parts.length < 4; j++) {
          if (lines[j].contains(':') && !hasPinCode(lines[j])) break;
          parts.add(lines[j]);
          if (hasPinCode(lines[j])) break;
        }
      }
      final address = parts
          .join(', ')
          .replaceAll(RegExp(r',\s*,'), ',')
          .replaceFirst(RegExp(r'[\s,.;]+$'), '');
      if (address.length >= 8) return address;
    }
    return null;
  }

  /// Bills in regional languages (e.g. a Marathi Mahavitaran bill) often
  /// print the address in English with no label the OCR can read: take the
  /// first line near the top that ends in a PIN code and reads like an
  /// address rather than a registration number.
  String? _unlabelledAddress(List<String> lines) {
    final notAddress = RegExp(
      r'gstin|\bcin\b|\bpan\b|bill|invoice|mobile|phone|email|qr',
      caseSensitive: false,
    );
    for (final line in lines.take(15)) {
      if (!hasPinCode(line) || notAddress.hasMatch(line)) continue;
      final letters = RegExp('[A-Za-z]').allMatches(line).length;
      if (letters < 8) continue;
      // An address ends at its PIN; anything after it on the row belongs to
      // another column (e.g. the bill amount).
      final pin = RegExp(r'\b[1-9][0-9]{5}\b').firstMatch(line)!;
      return line.substring(0, pin.end);
    }
    return null;
  }

  static final _areaValue = RegExp(
    r'([0-9][0-9,]*(?:\.[0-9]+)?)\s*'
    r'(sq\.?\s*(?:ft|feet|foot|mtrs?|meters?|metres?|m|yds?|yards?)\b\.?|'
    r'square\s+(?:feet|foot|meters?|metres?|yards?)|'
    r'acres?|hectares?|gunthas?|cents?|'
    // Marathi / Hindi units (no \b: Devanagari isn't a "word" character).
    r'हे\.?\s*आर|हेक्टर|हे\.|आर|गुंठे|एकर|चौ\.?\s*फू(?:ट)?\.?|चौ\.?\s*मी\.?)',
    caseSensitive: false,
  );

  String? _area(List<String> lines) {
    // Carpet area is what Indian buyers quote; fall back to any area.
    for (final labels in const [
      ['carpet area'],
      ['built-up area', 'built up area', 'builtup area'],
      ['super built-up', 'saleable area', 'plot area', 'land area'],
      ['area', 'एकूण क्षेत्र', 'क्षेत्रफळ', 'क्षेत्रफल', 'क्षेत्र'],
    ]) {
      final raw = valueAfter(lines, labels, RegExp('(${_areaValue.pattern})',
          caseSensitive: false));
      if (raw == null) continue;
      final m = _areaValue.firstMatch(raw)!;
      final number = m.group(1)!.replaceAll(',', '');
      final unit = _unit(m.group(2)!.toLowerCase());
      if (double.tryParse(number) == null) continue;
      final kind = labels.first == 'carpet area'
          ? ' (carpet)'
          : labels.first.startsWith('built')
              ? ' (built-up)'
              : '';
      return '$number $unit$kind';
    }
    return null;
  }

  String _unit(String raw) {
    if (raw.contains('एकर')) return 'acres';
    if (raw.contains('हे')) return 'hectares';
    if (raw.contains('गुंठे')) return 'guntha';
    if (raw.contains('आर')) return 'ares';
    if (raw.contains('चौ')) return raw.contains('फू') ? 'sq ft' : 'sq m';
    if (raw.contains('acre')) return 'acres';
    if (raw.contains('hectare')) return 'hectares';
    if (raw.contains('guntha')) return 'guntha';
    if (raw.contains('cent')) return 'cents';
    if (raw.contains('y')) return 'sq yd';
    if (raw.contains('f')) return 'sq ft';
    return 'sq m';
  }

  String? _value(List<String> lines) {
    // Market value first: it is what the property is worth today.
    for (final labels in const [
      ['market value', 'valuation', 'estimated value', 'बाजारमूल्य',
       'बाजार मूल्य'],
      [
        'total consideration',
        'consideration',
        'agreement value',
        'sale price',
        'purchase price',
        'मोबदला',
        'प्रतिफल',
      ],
    ]) {
      final raw = valueAfter(lines, labels, moneyPattern);
      if (raw == null) continue;
      final value = double.tryParse(raw.replaceAll(',', ''));
      // Below ₹1,000 is a stray number (a year, a clause), not a price.
      if (value == null || value < 1000) continue;
      return '₹${formatIndian(value)}';
    }
    return null;
  }

  String? _acquisitionDate(List<String> lines) {
    final raw = valueAfter(
      lines,
      const [
        'date of registration',
        'registration date',
        'date of execution',
        'date of purchase',
        'purchase date',
        'date of agreement',
        'executed on',
        'registered on',
        'dated',
        'नोंदणी दिनांक',
        'दस्त दिनांक',
        'पंजीकरण तिथि',
      ],
      datePattern,
    );
    return raw == null ? null : normalizeDate(raw);
  }

  String? _ownership(String lower) {
    final parts = <String>[
      if (lower.contains('freehold'))
        'Freehold'
      else if (lower.contains('leasehold') || lower.contains('lease deed'))
        'Leasehold',
      if (lower.contains('jointly') || lower.contains('joint owner'))
        'Joint ownership',
    ];
    return parts.isEmpty ? null : parts.join(', ');
  }

  static const _uses = {
    'residential': 'Residential',
    'commercial': 'Commercial',
    'industrial': 'Industrial',
    'agricultural': 'Agricultural',
  };

  String? _use(List<String> lines, String lower) {
    final labelled = valueAfter(
      lines,
      const ['type of use', 'nature of use', 'usage', 'use of property'],
      RegExp('(${_uses.keys.join('|')})', caseSensitive: false),
    );
    if (labelled != null) return _uses[labelled.toLowerCase()];
    // Electricity tariff codes: "LT I Res 1-Phase", "LT II Comm".
    final tariff = RegExp(r'\b[lh]t\b[^\n]*?\b(res|comm|ind|agr)')
        .firstMatch(lower);
    if (tariff != null) {
      return const {
        'res': 'Residential',
        'comm': 'Commercial',
        'ind': 'Industrial',
        'agr': 'Agricultural',
      }[tariff.group(1)];
    }
    // Unlabelled: only when the document names a single kind of use.
    // "Non-agricultural" land is not agricultural.
    final text = lower.replaceAll(RegExp(r'non[\s-]?agricultural'), '');
    final found = _uses.keys.where(text.contains).toList();
    return found.length == 1 ? _uses[found.single] : null;
  }

  String? _subtype(String lower) {
    bool any(List<String> words) => words.any(lower.contains);
    if (any(['flat no', 'flat number', 'apartment', 'residential flat']) ||
        RegExp(r'\bchs\b|housing society|block ?no|\bwing\b')
            .hasMatch(lower)) {
      return 'Apartment';
    }
    if (any(['सदनिका', 'फ्लॅट'])) return 'Apartment';
    if (any(['shop no', 'shop number', 'shop premises', 'दुकान'])) {
      return 'Shop';
    }
    if (any(['office no', 'office premises', 'office unit'])) return 'Office';
    if (any(['godown', 'warehouse'])) return 'Warehouse';
    if (any(['factory', 'industrial shed', 'industrial unit'])) {
      return 'Factory';
    }
    if (any(['शेतजमीन', 'शेती', 'कृषि भूमि', 'सातबारा', 'गाव नमुना'])) {
      return 'Farm land';
    }
    if (any(['bungalow', 'row house', 'house no', 'independent house',
        'बंगला'])) {
      return 'House';
    }
    // "Non-agricultural" land is not farm land.
    final farming = lower.replaceAll(RegExp(r'non[\s-]?agricultural'), '');
    if (['agricultural land', 'farm land', 'farmland'].any(farming.contains)) {
      return 'Farm land';
    }
    if (any(['plot no', 'survey no', 'gat no', 'open land', 'agricultural land'])) {
      return 'Land';
    }
    return null;
  }
}
