import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tijori/core/field_lookups.dart';

void main() {
  test('valid IFSC fills bank name and branch, sending only the code',
      () async {
    late Uri requested;
    final lookup = IfscLookup(
      client: MockClient((req) async {
        requested = req.url;
        return http.Response(
          '{"BANK":"HDFC Bank","BRANCH":"Kandivali West","CITY":"Mumbai"}',
          200,
        );
      }),
    );
    final values = await lookup.lookup(' hdfc0001234 ');
    expect(requested.toString(), 'https://ifsc.razorpay.com/HDFC0001234');
    expect(values, {
      'IFSC': 'HDFC0001234',
      'Bank name': 'HDFC Bank',
      'Branch': 'Kandivali West, Mumbai',
    });
  });

  test('malformed IFSC is rejected without a network call', () async {
    var called = false;
    final lookup = IfscLookup(
      client: MockClient((_) async {
        called = true;
        return http.Response('', 200);
      }),
    );
    expect(() => lookup.lookup('HDFC1234'), throwsA(isA<LookupException>()));
    expect(called, isFalse);
  });

  test('unknown IFSC gives a friendly error', () async {
    final lookup = IfscLookup(
      client: MockClient((_) async => http.Response('"Not Found"', 404)),
    );
    expect(
      () => lookup.lookup('ABCD0123456'),
      throwsA(isA<LookupException>()
          .having((e) => e.message, 'message', contains('No bank branch'))),
    );
  });
}
