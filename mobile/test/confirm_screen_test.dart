import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/features.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/contact_models.dart';
import 'package:tijori/screens/confirm_person_screen.dart';
import 'package:tijori/screens/link_device_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

import 'security/fake_tijori_server.dart';

Future<AppState> _app() async {
  final asha = await CryptoService().generateKeyPair();
  final server = FakeTijoriServer(
      friendPublicKey: base64Encode((await asha.extractPublicKey()).bytes));
  final app = AppState(
    api: ApiClient(baseUrl: 'http://test', client: server.client),
    crypto: CryptoService(),
    store: SecureStore(),
  );
  var s = await app.startSignup(
    displayName: 'Pournima',
    email: 'p@example.com',
    mobile: '+919800000000',
    password: 'Correct-Horse-Battery-42',
  );
  s = await app.verifySignupCode(s, 'email', '123456');
  s = await app.verifySignupCode(s, 'mobile', '654321');
  await app.completeSignup(s);
  await app.createFamily('Dhonde');
  await app.loadContacts();
  return app;
}

Future<void> _pump(WidgetTester tester, AppState app, Widget home) async {
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: app,
    child: MaterialApp(theme: TijoriTheme.build(), home: home),
  ));
  await tester
      .runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
  await tester.pump();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('together: shows my code; on a call: pictures, then confirmed',
      (tester) async {
    final app = (await tester.runAsync(_app))!;
    final asha = app.contacts.single;
    await _pump(tester, app, ConfirmPersonScreen(contact: asha));

    expect(find.text("Confirm it's really Asha"), findsOneWidget);
    expect(find.byType(QrCodeView), findsOneWidget);

    await tester.tap(find.text('On a call'));
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    final pictures =
        (await tester.runAsync(() => app.confirmPicturesWith(asha)))!;
    for (final p in pictures) {
      expect(find.text(p.english), findsWidgets);
    }
    await tester.tap(find.text('मराठी'));
    await tester.pumpAndSettle();
    expect(find.text(pictures.first.marathi), findsWidgets);

    await tester.tap(find.text('Yes, they match'));
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.text("Confirmed — it's really Asha"), findsOneWidget);
    expect(app.confirmStateOf(asha), ConfirmState.confirmed);
  });

  testWidgets('"they\'re different" pauses sharing', (tester) async {
    final app = (await tester.runAsync(_app))!;
    final asha = app.contacts.single;
    await _pump(tester, app, ConfirmPersonScreen(contact: asha));
    await tester.tap(find.text('On a call'));
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    await tester.tap(find.text("No, they're different"));
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.text("Don't share yet"), findsOneWidget);
    expect(app.confirmStateOf(asha), ConfirmState.paused);
  });

  // Runs again when confirming is switched back on (features.dart).
  testWidgets('the first share asks once; "Share anyway" goes ahead',
      skip: !confirmPeopleEnabled, (tester) async {
    final app = (await tester.runAsync(_app))!;
    final results = <bool>[];
    await _pump(
      tester,
      app,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => results.add(await confirmBeforeSharing(
                context, FakeTijoriServer.friendEmail,
                what: 'Home cover')),
            child: const Text('share'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('share'));
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Before you share Home cover with Asha'),
        findsOneWidget);
    await tester.tap(find.text('Share anyway'));
    await tester.pumpAndSettle();
    expect(results, [true]);

    // Asked once only.
    await tester.tap(find.text('share'));
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Before you share'), findsNothing);
    expect(results, [true, true]);
  });

  testWidgets('confirming switched off: sharing goes ahead without asking',
      skip: confirmPeopleEnabled, (tester) async {
    final app = (await tester.runAsync(_app))!;
    final results = <bool>[];
    await _pump(
      tester,
      app,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => results.add(await confirmBeforeSharing(
                context, FakeTijoriServer.friendEmail,
                what: 'Home cover')),
            child: const Text('share'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('share'));
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Before you share'), findsNothing);
    expect(results, [true]);
  });
}
