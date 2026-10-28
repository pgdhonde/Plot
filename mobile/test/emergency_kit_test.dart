import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/emergency_kit_pdf.dart';
import 'package:tijori/core/screen_security.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/screens/emergency_kit_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

final _codes = [
  for (var i = 0; i < 10; i++) 'K7QF-2M9D-XR4T-8BH${'ABCDEFGHJK'[i]}-3NP$i',
];

AppState _state(http.Client client) => AppState(
      api: ApiClient(baseUrl: 'http://test', client: client),
      crypto: CryptoService(),
      store: SecureStore(),
    );

Future<List<Uint8List>> _pumpKit(WidgetTester tester, AppState state,
    {bool atSignup = false}) async {
  // Tall enough that the whole kit is built at once.
  tester.view.physicalSize = const Size(1080, 6000);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final printed = <Uint8List>[];
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => EmergencyKitScreen(
                codes: _codes,
                email: 'p@example.com',
                atSignup: atSignup,
                printer: (pdf) async => printed.add(pdf),
              ),
            )),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return printed;
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('the Emergency Kit PDF is built on the device', () async {
    final pdf = await buildEmergencyKitPdf(
      codes: _codes,
      email: 'p@example.com',
      createdOn: DateTime(2026, 10, 26),
    );
    expect(latin1.decode(pdf.sublist(0, 5)), '%PDF-');
    expect(pdf.length, greaterThan(1000));
  });

  testWidgets('shows all ten codes and prints the kit', (tester) async {
    final printed = await _pumpKit(
        tester, _state(MockClient((_) async => http.Response('[]', 200))));
    for (final c in _codes) {
      expect(find.text(c), findsOneWidget);
    }
    // No screenshots while the codes are on screen (ADR-009).
    expect(ScreenSecurity.instance.secureScreens, 1);
    await tester.ensureVisible(find.text('Save or print'));
    await tester.tap(find.text('Save or print'));
    await tester.runAsync(() => Future.delayed(const Duration(seconds: 2)));
    await tester.pumpAndSettle();
    expect(printed, hasLength(1));
    expect(latin1.decode(printed.single.sublist(0, 5)), '%PDF-');
  });

  testWidgets('done only after typing the end of code 3', (tester) async {
    final state = _state(MockClient((_) async => http.Response('[]', 200)))
      ..pendingEmergencyKit = true;
    await _pumpKit(tester, state, atSignup: true);
    final done = find.widgetWithText(FilledButton, "I've saved my Emergency Kit");
    await tester.ensureVisible(done);
    expect(tester.widget<FilledButton>(done).onPressed, isNull);

    await tester.enterText(find.byType(TextField), 'xxxx');
    await tester.pump();
    expect(tester.widget<FilledButton>(done).onPressed, isNull);

    // Lower case is fine.
    await tester.enterText(
        find.byType(TextField), _codes[2].substring(20).toLowerCase());
    await tester.pump();
    expect(tester.widget<FilledButton>(done).onPressed, isNotNull);
    await tester.tap(done);
    await tester.pumpAndSettle();
    expect(find.byType(EmergencyKitScreen), findsNothing);
    expect(state.pendingEmergencyKit, isFalse);
  });

  testWidgets('skipping at signup asks first', (tester) async {
    final state = _state(MockClient((_) async => http.Response('[]', 200)))
      ..pendingEmergencyKit = true;
    await _pumpKit(tester, state, atSignup: true);
    await tester.ensureVisible(find.text('Skip for now'));
    await tester.tap(find.text('Skip for now'));
    await tester.pumpAndSettle();
    expect(find.text('Skip the Emergency Kit?'), findsOneWidget);
    await tester.tap(find.text('Go back'));
    await tester.pumpAndSettle();
    expect(find.byType(EmergencyKitScreen), findsOneWidget);

    await tester.tap(find.text('Skip for now'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip for now').last);
    await tester.pumpAndSettle();
    expect(find.byType(EmergencyKitScreen), findsNothing);
    expect(state.pendingEmergencyKit, isFalse);
  });

  testWidgets('a wrong password keeps the old codes', (tester) async {
    final puts = <String>[];
    final state = _state(MockClient((req) async {
      if (req.method != 'PUT') return http.Response('[]', 200);
      puts.add(req.url.path);
      return http.Response('{"detail":"Wrong password"}', 403);
    }))
      ..userId = 'u1';
    state.debugRootKey = List.filled(32, 7);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => openEmergencyKit(context, password: 'nope'),
              child: const Text('make'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('make'));
    await tester.runAsync(() => Future.delayed(const Duration(seconds: 2)));
    await tester.pumpAndSettle();
    expect(puts, hasLength(1));
    expect(find.byType(EmergencyKitScreen), findsNothing);
    expect(find.text('Wrong password. Your old codes still work.'),
        findsOneWidget);
  });
}
