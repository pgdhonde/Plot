/// The kinds of document Tijori recognises, the clues that identify each,
/// and how its details are read. Every field a reader fills must be one of
/// its category's fields (test/document_sorter_test.dart checks this
/// against the backend's category list).
library;

import '../core/bill_parser.dart';
import '../core/property_document_parser.dart';
import 'text_helpers.dart';

/// A clue that a document is of some kind: a phrase or a pattern, with how
/// strongly it points there.
class Signal {
  const Signal(this.phrase, this.weight) : pattern = null;
  Signal.pattern(String source, this.weight)
      : phrase = null,
        pattern = RegExp(source);

  final String? phrase;
  final RegExp? pattern;
  final int weight;

  bool matches(String lower, String original) =>
      phrase != null ? lower.contains(phrase!) : pattern!.hasMatch(original);
}

/// What a reader found: values for the category's fields, and possibly a
/// more specific kind (e.g. "Home loan").
class Extracted {
  const Extracted(this.values, {this.subtype});

  final Map<String, String> values;
  final String? subtype;
}

class DocumentKind {
  const DocumentKind({
    required this.id,
    required this.label,
    required this.categoryId,
    required this.signals,
    required this.read,
    this.subtype,
    this.matchField,
    this.attachmentKind = 'document',
  });

  final String id;

  /// "Health insurance policy".
  final String label;
  final String categoryId;

  /// Default kind within the category (a reader may refine it).
  final String? subtype;
  final List<Signal> signals;
  final Extracted Function(String text) read;

  /// The field that identifies the same thing again (policy number, loan
  /// reference…), used to spot a record that already exists.
  final String? matchField;

  /// How the attachment is labelled ("bill" or "document").
  final String attachmentKind;

  int score(String text) {
    final lower = text.toLowerCase();
    var total = 0;
    for (final s in signals) {
      if (s.matches(lower, text)) total += s.weight;
    }
    return total;
  }
}

Map<String, String> _only(Map<String, String?> values) => {
      for (final e in values.entries)
        if (e.value != null && e.value!.trim().isNotEmpty)
          e.key: e.value!.trim(),
    };

// =============================================================================
// Known names
// =============================================================================

const _insurers = [
  'Star Health', 'HDFC ERGO', 'ICICI Lombard', 'Niva Bupa', 'Care Health',
  'Bajaj Allianz', 'Tata AIG', 'New India Assurance', 'United India',
  'Oriental Insurance', 'National Insurance', 'SBI General', 'Aditya Birla',
  'ManipalCigna', 'Reliance General', 'Go Digit', 'Acko', 'Kotak General',
  'Future Generali', 'Royal Sundaram', 'IFFCO Tokio', 'Cholamandalam',
  'Life Insurance Corporation', 'LIC', 'HDFC Life', 'ICICI Prudential',
  'SBI Life', 'Max Life', 'Axis Max Life', 'Tata AIA', 'Kotak Life',
  'Bajaj Allianz Life', 'PNB MetLife', 'Canara HSBC',
];

const _banks = [
  'State Bank of India', 'SBI', 'HDFC Bank', 'ICICI Bank', 'Axis Bank',
  'Kotak Mahindra Bank', 'Punjab National Bank', 'Bank of Baroda',
  'Canara Bank', 'Union Bank of India', 'Bank of India', 'Indian Bank',
  'Central Bank of India', 'IDFC First Bank', 'IndusInd Bank', 'Yes Bank',
  'Federal Bank', 'Bank of Maharashtra', 'Indian Overseas Bank', 'UCO Bank',
];

const _lenders = [
  ..._banks, 'LIC Housing Finance', 'Bajaj Finance', 'Bajaj Housing Finance',
  'PNB Housing', 'Tata Capital', 'Muthoot Finance', 'Manappuram',
  'Aditya Birla Capital', 'Mahindra Finance', 'Shriram Finance',
];

const _fundHouses = [
  'SBI Mutual Fund', 'HDFC Mutual Fund', 'ICICI Prudential Mutual Fund',
  'Nippon India', 'Axis Mutual Fund', 'Kotak Mahindra Mutual Fund',
  'Aditya Birla Sun Life', 'UTI Mutual Fund', 'Mirae Asset', 'DSP',
  'Parag Parikh', 'Tata Mutual Fund', 'CAMS', 'KFintech',
];

// =============================================================================
// Readers
// =============================================================================

Extracted _insurance(String text) {
  final lines = linesOf(text);
  return Extracted(_only({
    'Insurer': knownName(text, _insurers),
    'Policy reference': matchNear(lines, ['policy no', 'policy number'],
        RegExp(r'([A-Z0-9][A-Z0-9/\-]{5,})')),
    'Sum insured': amountNear(lines, ['sum insured', 'sum assured', 'idv']),
    'Annual premium':
        amountNear(lines, ['total premium', 'premium amount', 'premium']),
    'Renewal date': dateNear(lines, [
          'policy end', 'expiry date', 'valid till', 'valid upto',
          'renewal date', 'period of insurance', 'policy period',
        ], last: true),
    'Insured person': nameAfter(lines,
        ['name of the insured', 'insured name', 'name of insured', 'proposer name']),
    'Nominee': nameAfter(lines, ['nominee name', 'nominee']),
  }));
}

Extracted _incomeTax(String text) {
  final lines = linesOf(text);
  final pan = panPattern.firstMatch(text)?[1];
  return Extracted(_only({
    'Assessment year': matchNear(lines, ['assessment year', 'a.y'],
        RegExp(r'(20\d{2}\s*-\s*\d{2,4})')),
    'PAN (masked)': pan == null ? null : maskId(pan),
    'Acknowledgement number': matchNear(lines,
        ['acknowledgement number', 'acknowledgement no'], RegExp(r'(\d{12,18})')),
    'Filed on': dateNear(lines, ['date of filing', 'filed on', 'e-filed']),
    'Tax paid / refund amount': amountNear(lines,
        ['refund', 'tax payable', 'total tax paid', 'tax deducted', 'net tax']),
  }));
}

Extracted _pan(String text) {
  final pan = panPattern.firstMatch(text)?[1];
  final lines = linesOf(text);
  return Extracted(_only({
    'Document number (masked)': pan == null ? null : maskId(pan),
    'Name as on document': nameAfter(lines, ['name']),
    'Issued by': 'Income Tax Department',
  }));
}

Extracted _aadhaar(String text) {
  final number = aadhaarPattern.firstMatch(text)?[1];
  final lines = linesOf(text);
  String? name;
  // The name is printed on the line just above the date of birth.
  for (var i = 1; i < lines.length; i++) {
    if (RegExp(r'dob|date of birth|year of birth', caseSensitive: false)
        .hasMatch(lines[i])) {
      final candidate = lines[i - 1];
      if (RegExp(r'^[A-Za-z .]{3,}$').hasMatch(candidate)) name = candidate;
      break;
    }
  }
  return Extracted(_only({
    // Only the last 4 digits are ever kept.
    'Document number (masked)': number == null ? null : maskId(number),
    'Name as on document': name,
    'Issued by': 'UIDAI',
  }));
}

Extracted _drivingLicence(String text) {
  final lines = linesOf(text);
  final number = matchNear(lines, ['dl no', 'licence no', 'license no', 'dl number'],
      RegExp(r'([A-Z]{2}[\s\-]?\d{2}[\s\-]?\d{4,11})'));
  return Extracted(_only({
    'Document number (masked)': number == null ? null : maskId(number),
    'Name as on document': nameAfter(lines, ['name']),
    'Issue date': dateNear(lines, ['date of issue', 'issue date', 'doi']),
    'Expiry date': dateNear(lines,
        ['valid till', 'validity', 'valid upto', 'expiry'], last: true),
    'Issued by': 'Transport Department',
  }));
}

Extracted _passport(String text) {
  final lines = linesOf(text);
  final number = RegExp(r'\b([A-Z][0-9]{7})\b').firstMatch(text)?[1];
  return Extracted(_only({
    'Document number (masked)': number == null ? null : maskId(number),
    'Issue date': dateNear(lines, ['date of issue']),
    'Expiry date': dateNear(lines, ['date of expiry']),
    'Issued by': 'Government of India',
  }));
}

Extracted _vehicleRc(String text) {
  final lines = linesOf(text);
  final lower = text.toLowerCase();
  final number = matchNear(lines, ['regn', 'registration no', 'reg no'],
          vehicleNumberPattern) ??
      vehicleNumberPattern.firstMatch(text)?[1];
  final maker = valueAfter(lines, ["maker's name", 'maker', 'make']);
  final model = valueAfter(lines, ['model name', 'model']);
  return Extracted(
    _only({
      'Registration reference': number,
      'Make and model': [maker, model]
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .join(' '),
      'Purchase date':
          dateNear(lines, ['date of registration', 'regn date', 'reg date']),
      'Registration expiry': dateNear(lines,
          ['regn validity', 'valid upto', 'registration valid', 'fitness upto'],
          last: true),
    }),
    subtype: RegExp(r'motor ?cycle|scooter|two[\s-]?wheeler|m-cycle')
            .hasMatch(lower)
        ? 'Two-wheeler'
        : RegExp(r'battery|electric').hasMatch(lower)
            ? 'Electric vehicle'
            : RegExp(r'goods|transport|commercial').hasMatch(lower)
                ? 'Commercial vehicle'
                : 'Car',
  );
}

Extracted _loan(String text) {
  final lines = linesOf(text);
  final lower = text.toLowerCase();
  String? subtype;
  for (final (words, kind) in [
    (['home loan', 'housing loan'], 'Home loan'),
    (['loan against property'], 'Loan against property'),
    (['car loan', 'vehicle loan', 'auto loan', 'two wheeler loan'], 'Vehicle loan'),
    (['gold loan'], 'Gold loan'),
    (['education loan'], 'Education loan'),
    (['business loan'], 'Business loan'),
    (['personal loan'], 'Personal loan'),
  ]) {
    if (words.any(lower.contains)) {
      subtype = kind;
      break;
    }
  }
  return Extracted(
    _only({
      'Lender': knownName(text, _lenders),
      'Loan reference': matchNear(
          lines,
          ['loan account no', 'loan a/c', 'loan account number', 'loan no'],
          RegExp(r'([A-Z0-9]{6,})')),
      'Outstanding amount': amountNear(
          lines, ['principal outstanding', 'outstanding amount', 'outstanding']),
      'Monthly instalment': amountNear(lines, ['emi amount', 'emi', 'instalment']),
      'Next due date': dateNear(lines, ['next due date', 'emi due date', 'due date']),
      'Interest rate': matchNear(lines, ['rate of interest', 'interest rate', 'roi'],
          RegExp(r'(\d{1,2}(?:\.\d{1,2})?\s*%)')),
      'Maturity date':
          dateNear(lines, ['maturity date', 'loan end date', 'last emi date']),
    }),
    subtype: subtype,
  );
}

Extracted _bank(String text) {
  final lines = linesOf(text);
  final lower = text.toLowerCase();
  final account = matchNear(
      lines,
      ['a/c no', 'account no', 'account number', 'a/c number'],
      RegExp(r'(\d{9,18})'));
  String? mode;
  if (lower.contains('either or survivor')) {
    mode = 'Either or survivor';
  } else if (lower.contains('jointly')) {
    mode = 'Jointly';
  } else if (lower.contains('mode of operation') && lower.contains('single')) {
    mode = 'Single';
  }
  return Extracted(
    _only({
      'Bank name': knownName(text, _banks),
      'Branch': valueAfter(lines, ['branch name', 'branch']),
      'Masked account number': account == null ? null : maskId(account),
      'IFSC': ifscPattern.firstMatch(text)?[1],
      'Operating mode': mode,
      'Nominee': nameAfter(lines, ['nominee name', 'nominee']),
    }),
    subtype: lower.contains('current account')
        ? 'Current account'
        : lower.contains('nre') || lower.contains('nro')
            ? 'NRE / NRO account'
            : lower.contains('joint')
                ? 'Joint account'
                : 'Savings account',
  );
}

const _utilityFields = [
  'Provider', 'Consumer name', 'Consumer number', 'Connection address',
  'Amount', 'Due date',
];

Extracted _utility(String text) {
  final scan = BillParser().parse(text);
  final values = scan.valuesFor(_utilityFields);
  // BillParser gives the flat address for "address" fields.
  if (scan.fullAddress != null) values['Connection address'] = scan.fullAddress!;
  return Extracted(
    values,
    subtype: switch (scan.kind) {
      BillKind.electricity => 'Electricity',
      BillKind.water => 'Water',
      BillKind.gas => 'Gas',
      BillKind.maintenance => 'Society maintenance',
      _ => null,
    },
  );
}

const _propertyFields = [
  'Address / location', 'Area and unit', 'Estimated value',
  'Ownership status', 'Acquisition date', 'Property use',
];

Extracted _property(String text) {
  final scan = PropertyDocumentParser().parse(text);
  return Extracted(scan.valuesFor(_propertyFields), subtype: scan.subtype);
}

Extracted _mutualFund(String text) {
  final lines = linesOf(text);
  return Extracted(_only({
    'Institution / platform': knownName(text, _fundHouses),
    'Folio / account reference':
        matchNear(lines, ['folio no', 'folio number', 'folio'],
            RegExp(r'([0-9][0-9/ ]{5,})')),
    'Current value': amountNear(
        lines, ['market value', 'current value', 'total valuation', 'valuation']),
    'Invested amount': amountNear(lines, ['cost value', 'invested', 'amount invested']),
    'Nominee': nameAfter(lines, ['nominee']),
  }));
}

// =============================================================================
// The catalogue
// =============================================================================

final documentKinds = <DocumentKind>[
  const DocumentKind(
    id: 'health_insurance',
    label: 'Health insurance policy',
    categoryId: 'insurance',
    subtype: 'Health',
    matchField: 'Policy reference',
    read: _insurance,
    signals: [
      // Hindi / Marathi (ADR-002).
      Signal('स्वास्थ्य बीमा', 6),
      Signal('आरोग्य विमा', 6),
      Signal('मेडिक्लेम', 5),
      Signal('विमा', 2),
      Signal('बीमा', 2),
      Signal('पॉलिसी', 2),
      Signal('health insurance', 6), Signal('mediclaim', 6),
      Signal('hospitalisation', 3), Signal('hospitalization', 3),
      Signal('cashless', 2), Signal('tpa', 2), Signal('policy schedule', 2),
      Signal('irdai', 2), Signal('sum insured', 2), Signal('insured person', 1),
      Signal('pre-existing', 2),
    ],
  ),
  const DocumentKind(
    id: 'life_insurance',
    label: 'Life insurance policy',
    categoryId: 'insurance',
    subtype: 'Life',
    matchField: 'Policy reference',
    read: _insurance,
    signals: [
      // Hindi / Marathi (ADR-002).
      Signal('जीवन बीमा', 6),
      Signal('जीवन विमा', 6),
      Signal('आयुर्विमा', 6),
      Signal('भारतीय जीवन बीमा निगम', 7),
      Signal('पॉलिसी', 2),
      Signal('life insurance', 6), Signal('term plan', 4),
      Signal('death benefit', 4), Signal('sum assured', 4),
      Signal('maturity benefit', 3), Signal('life assured', 4),
      Signal('policy schedule', 2), Signal('irdai', 2),
    ],
  ),
  const DocumentKind(
    id: 'vehicle_insurance',
    label: 'Vehicle insurance policy',
    categoryId: 'insurance',
    subtype: 'Vehicle (car / bike)',
    matchField: 'Policy reference',
    read: _insurance,
    signals: [
      // Hindi / Marathi (ADR-002).
      Signal('वाहन बीमा', 6),
      Signal('वाहन विमा', 6),
      Signal('मोटार विमा', 6),
      Signal('मोटर बीमा', 6),
      Signal('motor insurance', 6), Signal('private car', 4),
      Signal('two wheeler package', 5), Signal('own damage', 4),
      Signal('third party', 2), Signal('idv', 4), Signal('policy schedule', 2),
      Signal('irdai', 2), Signal('engine no', 1), Signal('chassis no', 1),
    ],
  ),
  DocumentKind(
    id: 'form16',
    label: 'Form 16 (salary TDS certificate)',
    categoryId: 'tax',
    subtype: 'Form 16 / 26AS',
    read: _incomeTax,
    signals: [
      // Hindi / Marathi (ADR-002).
      const Signal('फॉर्म 16', 6),
      const Signal('फॉर्म नं. 16', 6),
      const Signal('स्रोत पर कर कटौती', 4),
      const Signal('form no. 16', 8), const Signal('form 16', 6),
      const Signal('tds', 2), const Signal('tan of', 3),
      const Signal('assessment year', 3), const Signal('employer', 1),
      Signal.pattern(r'[A-Z]{5}[0-9]{4}[A-Z]', 1),
    ],
  ),
  DocumentKind(
    id: 'itr',
    label: 'Income tax return acknowledgement',
    categoryId: 'tax',
    subtype: 'ITR filing',
    matchField: 'Acknowledgement number',
    read: _incomeTax,
    signals: [
      // Hindi / Marathi (ADR-002).
      const Signal('आयकर विवरणी', 6),
      const Signal('आयकर रिटर्न', 6),
      const Signal('निर्धारण वर्ष', 3),
      const Signal('आकलन वर्ष', 3),
      const Signal('पावती', 2),
      const Signal('itr-v', 8), const Signal('indian income tax return', 6),
      const Signal('acknowledgement', 3), const Signal('assessment year', 3),
      const Signal('e-filing', 2), const Signal('income tax department', 2),
      Signal.pattern(r'[A-Z]{5}[0-9]{4}[A-Z]', 1),
    ],
  ),
  DocumentKind(
    id: 'pan',
    label: 'PAN card',
    categoryId: 'ids',
    subtype: 'PAN',
    matchField: 'Document number (masked)',
    read: _pan,
    signals: [
      // Hindi / Marathi (ADR-002).
      const Signal('आयकर विभाग', 6),
      const Signal('स्थायी लेखा संख्या', 7),
      const Signal('permanent account number', 8),
      const Signal('income tax department', 3),
      const Signal('govt. of india', 1),
      Signal.pattern(r'\b[A-Z]{5}[0-9]{4}[A-Z]\b', 3),
    ],
  ),
  DocumentKind(
    id: 'aadhaar',
    label: 'Aadhaar card',
    categoryId: 'ids',
    subtype: 'Aadhaar',
    matchField: 'Document number (masked)',
    read: _aadhaar,
    signals: [
      // Hindi / Marathi (ADR-002).
      const Signal('आधार', 4),
      const Signal('मेरा आधार', 6),
      const Signal('भारत सरकार', 2),
      const Signal('भारतीय विशिष्ट पहचान प्राधिकरण', 6),
      const Signal('जन्म तिथि', 1),
      const Signal('जन्म तारीख', 1),
      const Signal('पुरुष', 1),
      const Signal('महिला', 1),
      const Signal('स्त्री', 1),
      // The front of the card often has no English "Aadhaar" at all —
      // just "Government of India", name, date of birth, gender and the
      // number in groups of four.
      const Signal('aadhaar', 7), const Signal('aadhar', 7),
      const Signal('uidai', 6),
      const Signal('unique identification authority', 6),
      const Signal('government of india', 2), const Signal('enrolment no', 2),
      const Signal('dob', 1), const Signal('year of birth', 1),
      Signal.pattern(r'\b(MALE|FEMALE|Male|Female)\b', 1),
      Signal.pattern(r'(?<!\d\s*)\d{4}\s+\d{4}\s+\d{4}(?!\s*\d)', 5),
    ],
  ),
  const DocumentKind(
    id: 'driving_licence',
    label: 'Driving licence',
    categoryId: 'ids',
    subtype: 'Driving licence',
    matchField: 'Document number (masked)',
    read: _drivingLicence,
    signals: [
      // Hindi / Marathi (ADR-002).
      Signal('अनुज्ञप्ति', 4),
      Signal('वाहन चालक', 4),
      Signal('चालक परवाना', 6),
      Signal('ड्रायव्हिंग लायसन्स', 6),
      Signal('driving licence', 8), Signal('driving license', 8),
      Signal('dl no', 4), Signal('transport department', 3),
      Signal('cov', 1),
    ],
  ),
  DocumentKind(
    id: 'passport',
    label: 'Passport',
    categoryId: 'ids',
    subtype: 'Passport',
    matchField: 'Document number (masked)',
    read: _passport,
    signals: [
      // Hindi / Marathi (ADR-002).
      const Signal('पासपोर्ट', 6),
      const Signal('भारत गणराज्य', 3),
      const Signal('passport', 6), const Signal('republic of india', 4),
      const Signal('nationality', 2), const Signal('place of issue', 2),
      Signal.pattern(r'P<IND', 6),
    ],
  ),
  const DocumentKind(
    id: 'vehicle_rc',
    label: 'Vehicle registration certificate (RC)',
    categoryId: 'vehicles',
    matchField: 'Registration reference',
    read: _vehicleRc,
    signals: [
      // Hindi / Marathi (ADR-002).
      Signal('नोंदणी प्रमाणपत्र', 6),
      Signal('पंजीकरण प्रमाणपत्र', 6),
      Signal('वाहन क्रमांक', 3),
      Signal('registration certificate', 7), Signal('chassis', 4),
      Signal('engine no', 3), Signal('regn', 2), Signal("maker's name", 3),
      Signal('fuel', 1), Signal('rto', 2), Signal('seating capacity', 2),
    ],
  ),
  const DocumentKind(
    id: 'loan',
    label: 'Loan letter or statement',
    categoryId: 'loans',
    matchField: 'Loan reference',
    read: _loan,
    signals: [
      // Hindi / Marathi (ADR-002).
      Signal('गृह कर्ज', 6),
      Signal('गृह ऋण', 6),
      Signal('कर्ज', 3),
      Signal('ऋण', 3),
      Signal('ईएमआय', 3),
      Signal('हप्ता', 3),
      Signal('किस्त', 3),
      Signal('loan account', 5), Signal('sanction letter', 6),
      Signal('equated monthly', 4), Signal('emi', 3),
      Signal('principal outstanding', 4), Signal('rate of interest', 2),
      Signal('tenure', 2), Signal('repayment schedule', 4),
    ],
  ),
  DocumentKind(
    id: 'bank_account',
    label: 'Bank passbook or cheque',
    categoryId: 'bank',
    matchField: 'Masked account number',
    read: _bank,
    signals: [
      // Hindi / Marathi (ADR-002).
      const Signal('बचत खाते', 5),
      const Signal('बचत खाता', 5),
      const Signal('खाते क्रमांक', 3),
      const Signal('खाता संख्या', 3),
      const Signal('पासबुक', 4),
      const Signal('शाखा', 1),
      const Signal('passbook', 6), const Signal('ifsc', 3),
      const Signal('micr', 3), const Signal('savings account', 3),
      const Signal('or bearer', 5), const Signal('mode of operation', 3),
      const Signal('customer id', 2), const Signal('cif', 2),
      Signal.pattern(r'\b[A-Z]{4}0[A-Z0-9]{6}\b', 2),
    ],
  ),
  const DocumentKind(
    id: 'utility_bill',
    label: 'Utility or society bill',
    categoryId: 'utilities',
    attachmentKind: 'bill',
    matchField: 'Consumer number',
    read: _utility,
    signals: [
      // Hindi / Marathi (ADR-002).
      Signal('महावितरण', 7),
      Signal('वीज देयक', 6),
      Signal('बिजली बिल', 6),
      Signal('वीज', 4),
      Signal('विद्युत', 4),
      Signal('बिजली', 4),
      Signal('ग्राहक क्रमांक', 5),
      Signal('उपभोक्ता संख्या', 5),
      Signal('युनिट', 2),
      Signal('यूनिट', 2),
      Signal('देय दिनांक', 2),
      Signal('पाणीपट्टी', 5),
      Signal('देखभाल शुल्क', 4),
      Signal('consumer no', 4), Signal('consumer number', 4),
      Signal('kwh', 5), Signal('units consumed', 4), Signal('electricity', 3),
      Signal('water charges', 4), Signal('gas bill', 4), Signal('png', 2),
      Signal('maintenance charges', 4), Signal('bill date', 1),
      Signal('amount payable', 1),
      // Electricity and gas providers: the name alone says what it is.
      Signal('mahavitaran', 6), Signal('msedcl', 6),
      Signal('maharashtra state electricity', 6), Signal('tata power', 6),
      Signal('adani electricity', 6), Signal('best undertaking', 6),
      Signal('brihanmumbai electric', 6), Signal('bescom', 6),
      Signal('tangedco', 6), Signal('tneb', 6), Signal('tsspdcl', 6),
      Signal('apspdcl', 6), Signal('cesc', 4), Signal('bses', 6),
      Signal('torrent power', 6), Signal('kseb', 6), Signal('pspcl', 6),
      Signal('uppcl', 6), Signal('dhbvn', 6), Signal('jvvnl', 6),
      Signal('mahanagar gas', 6), Signal('indraprastha gas', 6),
      Signal('gujarat gas', 6),
      // How bills are worded.
      Signal('billed units', 3), Signal('total units', 3),
      Signal('current reading', 3), Signal('previous reading', 2),
      Signal('meter reading', 3), Signal('energy charges', 3),
      Signal('fixed charges', 2), Signal('sanctioned load', 3),
      Signal('rr no', 3), Signal('net payable', 2), Signal('pay by', 1),
    ],
  ),
  const DocumentKind(
    id: 'property_document',
    label: 'Property document (deed, tax bill, 7/12)',
    categoryId: 'property',
    read: _property,
    signals: [
      // Hindi / Marathi (ADR-002).
      Signal('सातबारा', 7),
      Signal('गाव नमुना', 6),
      Signal('भूमापन क्रमांक', 5),
      Signal('सर्व्हे नंबर', 4),
      Signal('खरेदीखत', 7),
      Signal('विक्री करार', 6),
      Signal('मालमत्ता कर', 5),
      Signal('मालमत्ता', 3),
      Signal('सदनिका', 4),
      Signal('दस्त क्रमांक', 4),
      Signal('दुय्यम निबंधक', 6),
      Signal('उप पंजीयक', 6),
      Signal('रजिस्ट्री', 4),
      Signal('भूखंड', 3),
      Signal('शेतजमीन', 4),
      Signal('sale deed', 7), Signal('agreement for sale', 7),
      Signal('conveyance', 4), Signal('sub-registrar', 5),
      Signal('stamp duty', 4), Signal('7/12', 5), Signal('survey no', 3),
      Signal('property tax', 4), Signal('carpet area', 3),
      Signal('built-up area', 3),
    ],
  ),
  const DocumentKind(
    id: 'mutual_fund',
    label: 'Mutual fund statement',
    categoryId: 'investments',
    subtype: 'Mutual funds',
    matchField: 'Folio / account reference',
    read: _mutualFund,
    signals: [
      // Hindi / Marathi (ADR-002).
      Signal('म्युच्युअल फंड', 6),
      Signal('म्यूचुअल फंड', 6),
      Signal('फोलिओ', 4),
      Signal('consolidated account statement', 7), Signal('mutual fund', 5),
      Signal('folio', 4), Signal('nav', 3), Signal('units', 1),
      Signal('amc', 2), Signal('scheme', 1),
    ],
  ),
];
