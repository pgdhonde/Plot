// Keeps secrets out of ordinary record fields (ADR-014 3.6): Tijori is for
// what a family needs to know, never the keys to an account. Checked on
// this device before saving; nothing is sent anywhere.

final _labelled = RegExp(
  // Not a bare "PIN": Indian addresses write the postal code as "PIN - 411001".
  r'\b(cvv|cvc|otp|mpin|upi pin|atm pin|card pin|password|passcode|pwd)\s*(is|:|=|-)\s*\S',
  caseSensitive: false,
);
final _privateKey = RegExp(r'-----BEGIN [A-Z ]*PRIVATE KEY-----');
final _hexKey = RegExp(r'\b(0x)?[0-9a-fA-F]{64}\b');
final _cardNumber = RegExp(r'\b(?:\d[ -]?){13,19}\b');

/// Twelve or more short lower-case words and nothing else: how wallet seed
/// and recovery phrases look.
bool _looksLikeSeedPhrase(String value) {
  final words = value.trim().split(RegExp(r'\s+'));
  if (words.length < 12 || words.length > 24) return false;
  return words.every((w) => RegExp(r'^[a-z]{3,8}$').hasMatch(w));
}

/// Why [value] can't be saved, or null if it is fine. [lastFourOnly] fields
/// (a card's last 4 digits) take exactly four digits. [cardField] fields
/// refuse a full card number (only there: bank account numbers can look
/// like one).
String? secretProblem(String value,
    {bool lastFourOnly = false, bool cardField = false}) {
  final v = value.trim();
  if (v.isEmpty) return null;
  if (lastFourOnly && !RegExp(r'^\d{4}$').hasMatch(v)) {
    return 'Enter only the last 4 digits of the card.';
  }
  if (_labelled.hasMatch(v)) {
    return "Don't save passwords, PINs, OTPs or CVVs in Tijori. Note where "
        'they are kept, or who can help, instead.';
  }
  if (_privateKey.hasMatch(v) || _hexKey.hasMatch(v) || _looksLikeSeedPhrase(v)) {
    return "This looks like a private key or recovery phrase. Don't save it "
        'here; note where it is kept safely instead.';
  }
  final digits = v.replaceAll(RegExp(r'[ -]'), '');
  if (cardField &&
      _cardNumber.hasMatch(v) &&
      RegExp(r'^\d{13,19}$').hasMatch(digits) &&
      _luhn(digits)) {
    return 'This looks like a full card number. Keep only its last 4 digits.';
  }
  return null;
}

bool _luhn(String digits) {
  var sum = 0;
  var alt = false;
  for (var i = digits.length - 1; i >= 0; i--) {
    var n = digits.codeUnitAt(i) - 48;
    if (alt) {
      n *= 2;
      if (n > 9) n -= 9;
    }
    sum += n;
    alt = !alt;
  }
  return sum % 10 == 0;
}
