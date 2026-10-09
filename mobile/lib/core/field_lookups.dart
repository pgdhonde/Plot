import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Look up public reference data from one field and fill related fields,
/// e.g. IFSC -> bank name and branch.
///
/// Privacy rules for every lookup:
///  * runs only when the user taps the lookup button (never on each keystroke),
///  * sends only the one public code being looked up, directly from the
///    device — never via the Tijori backend and never with other fields,
///  * validates the code locally first so typos aren't sent anywhere.
abstract class FieldLookup {
  const FieldLookup();

  /// Short description of what leaves the device, shown under the field.
  String get privacyNote;

  bool isValid(String value);

  String normalize(String value) => value.trim().toUpperCase();

  /// Returns values keyed by field name. Throws [LookupException].
  Future<Map<String, String>> lookup(String value);
}

class LookupException implements Exception {
  const LookupException(this.message);
  final String message;
  @override
  String toString() => message;
}

class IfscLookup extends FieldLookup {
  IfscLookup({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static final _pattern = RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$');

  @override
  String get privacyNote =>
      'Lookup sends only this IFSC code to the public Razorpay IFSC directory.';

  @override
  bool isValid(String value) => _pattern.hasMatch(normalize(value));

  @override
  Future<Map<String, String>> lookup(String value) async {
    final code = normalize(value);
    if (!isValid(code)) {
      throw const LookupException('IFSC should look like HDFC0001234');
    }
    final http.Response res;
    try {
      res = await _client
          .get(Uri.https('ifsc.razorpay.com', '/$code'))
          .timeout(const Duration(seconds: 8));
    } on TimeoutException {
      throw const LookupException(
          'Lookup timed out — fill the details manually');
    } catch (_) {
      throw const LookupException('No connection — fill the details manually');
    }
    if (res.statusCode == 404) {
      throw const LookupException('No bank branch found for this IFSC');
    }
    if (res.statusCode != 200) {
      throw const LookupException(
          'Lookup unavailable — fill the details manually');
    }
    final body = jsonDecode(res.body);
    if (body is! Map<String, dynamic>) {
      throw const LookupException('Unexpected response from lookup');
    }
    String text(String key) => (body[key] ?? '').toString().trim();
    final branch = text('BRANCH');
    final city = text('CITY');
    return {
      'IFSC': code,
      if (text('BANK').isNotEmpty) 'Bank name': text('BANK'),
      if (branch.isNotEmpty)
        'Branch':
            city.isEmpty || branch.contains(city) ? branch : '$branch, $city',
    };
  }
}

/// Lookups available per field name. Add new ones here.
final Map<String, FieldLookup> fieldLookups = {
  'IFSC': IfscLookup(),
};
