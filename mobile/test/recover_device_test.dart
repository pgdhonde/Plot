import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/screens/recover_device_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

const _aCode = 'K7QF-2M9D-XR4T-8BHW-3NPA';

/// The server's answer to the backup-code step.
typedef _Package = http.Response Function();

Future<List<String>> _pump(WidgetTester tester, _Package package,
    {bool sms = true, List<Map>? verifyBodies}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final calls = <String>[];
  http.Response json(Object body) => http.Response(jsonEncode(body), 200,
      headers: {'content-type': 'application/json; charset=utf-8'});
  final state = AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((req) async {
        final path = req.url.path.replaceFirst('/api/v1', '');
        calls.add(path);
        if (path == '/recovery/verify') {
          verifyBodies?.add(jsonDecode(req.body) as Map);
        }
        return switch (path) {
          '/recovery/start' => json({
              'recovery_id': 'rc1',
              'email_hint': 'p…@example.com',
              'mobile_hint': sms ? '…0000' : null,
            }),
          '/recovery/verify' =>
            (jsonDecode(req.body) as Map)['email_otp'] == '111111'
                ? json({'recovery_token': 'tok', 'expires_in': 600})
                : http.Response('{"detail":"The codes don\'t match."}', 400),
          '/recovery/package' => package(),
          _ => json(<Object>[]),
        };
      }),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
  )..userId = 'u1';
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: const RecoverDeviceScreen(),
    ),
  ));
  return calls;
}

Future<void> _confirmItsMe(WidgetTester tester, {String email = '111111'})
    async {
  await tester.tap(find.text('Send codes'));
  await tester.pumpAndSettle();
  expect(find.text('We sent codes to p…@example.com and …0000.'),
      findsOneWidget);
  await tester.enterText(
      find.widgetWithText(TextField, 'Code from your email'), email);
  await tester.enterText(
      find.widgetWithText(TextField, 'Code from your SMS'), '222222');
  await tester.tap(find.text('Continue'));
  await tester.pumpAndSettle();
}

Future<void> _useCode(WidgetTester tester, String code) async {
  await tester.enterText(find.widgetWithText(TextField, 'Backup code'), code);
  await tester.tap(find.text('Use this code'));
  await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('wrong email or SMS code stays on step 1', (tester) async {
    await _pump(tester, () => http.Response('{}', 500));
    await _confirmItsMe(tester, email: '999999');
    expect(find.textContaining("The codes don't match"), findsOneWidget);
    expect(find.text('Now enter a backup code'), findsNothing);
  });

  testWidgets('with SMS switched off, only the email code is asked for',
      (tester) async {
    final bodies = <Map>[];
    await _pump(tester, () => http.Response('{}', 500),
        sms: false, verifyBodies: bodies);
    await tester.tap(find.text('Send codes'));
    await tester.pumpAndSettle();
    expect(find.text('We sent a code to p…@example.com.'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Code from your SMS'), findsNothing);
    await tester.enterText(
        find.widgetWithText(TextField, 'Code from your email'), '111111');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(bodies.single.containsKey('mobile_otp'), isFalse);
    expect(find.text('Now enter a backup code'), findsOneWidget);
  });

  testWidgets('a typo is caught on the phone, without a try', (tester) async {
    final calls = await _pump(tester, () => http.Response('{}', 500));
    await _confirmItsMe(tester);
    expect(find.text('Now enter a backup code'), findsOneWidget);
    await _useCode(tester, 'K7QF-2M9D-XR4T');
    expect(find.textContaining("That isn't a backup code"), findsOneWidget);
    expect(calls, isNot(contains('/recovery/package')));
  });

  testWidgets('an unknown or used code says so', (tester) async {
    await _pump(
        tester,
        () => http.Response(
            '{"detail":"That backup code isn\'t valid or was already used."}',
            404));
    await _confirmItsMe(tester);
    await _useCode(tester, _aCode.toLowerCase());
    expect(find.textContaining("isn't valid or was already used. Try"),
        findsOneWidget);
    expect(find.text('Now enter a backup code'), findsOneWidget);
  });

  testWidgets('too many tries says to wait', (tester) async {
    await _pump(tester, () => http.Response('{"detail":"slow down"}', 429));
    await _confirmItsMe(tester);
    await _useCode(tester, _aCode);
    expect(find.textContaining('Too many tries'), findsOneWidget);
  });

  testWidgets('an expired recovery goes back to step 1', (tester) async {
    await _pump(
        tester, () => http.Response('{"detail":"Recovery has expired."}', 403));
    await _confirmItsMe(tester);
    await _useCode(tester, _aCode);
    expect(find.text('Send codes'), findsOneWidget);
    expect(find.textContaining('That took too long'), findsOneWidget);
  });
}
