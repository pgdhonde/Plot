import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/screens/link_device_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

import 'security/fake_tijori_server.dart';

const _password = 'Correct-Horse-Battery-42';

AppState _app(FakeTijoriServer server) => AppState(
      api: ApiClient(baseUrl: 'http://test', client: server.client),
      crypto: CryptoService(),
      store: SecureStore(),
    );

Future<(AppState, AppState)> _phoneAndComputer(FakeTijoriServer server) async {
  final phone = _app(server);
  var s = await phone.startSignup(
    displayName: 'Pournima',
    email: 'p@example.com',
    mobile: '+919800000000',
    password: _password,
  );
  s = await phone.verifySignupCode(s, 'email', '123456');
  s = await phone.verifySignupCode(s, 'mobile', '654321');
  await phone.completeSignup(s);
  FlutterSecureStorage.setMockInitialValues({});
  final computer = _app(server);
  await computer.login(email: 'p@example.com', password: _password);
  return (phone, computer);
}

Future<void> _pumpOpen(WidgetTester tester, AppState state, Widget screen) async {
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => screen)),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  // Not pumpAndSettle: the waiting spinner never settles.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _settle(WidgetTester tester, [int ms = 400]) async {
  await tester.runAsync(() => Future.delayed(Duration(milliseconds: ms)));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('the new device shows the code, then opens once approved',
      (tester) async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final (phone, computer) =
        (await tester.runAsync(() => _phoneAndComputer(server)))!;
    await _pumpOpen(tester, computer,
        const LinkThisDeviceScreen(pollEvery: Duration(milliseconds: 100)));
    await _settle(tester);

    expect(find.byType(QrCodeView), findsOneWidget);
    expect(find.text('No camera? Type K7QF-2M9D instead.'), findsOneWidget);
    expect(find.text('Waiting for your phone…'), findsOneWidget);
    final shown =
        tester.widget<Text>(find.byKey(const Key('link-match-code'))).data!;

    await tester.runAsync(() async {
      final request = await phone.readLinkRequest(typedCode: 'K7QF-2M9D');
      expect(request.matchCode, shown.replaceAll(' ', ''));
      await phone.approveLink(request);
    });
    for (var i = 0; i < 10 && find.byType(LinkThisDeviceScreen).evaluate().isNotEmpty; i++) {
      await _settle(tester, 300);
    }
    expect(find.byType(LinkThisDeviceScreen), findsNothing);
    expect(computer.cryptoRecoveryRequired, isFalse);
  });

  testWidgets('the phone compares the numbers before approving',
      (tester) async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final (phone, computer) =
        (await tester.runAsync(() => _phoneAndComputer(server)))!;
    final start = (await tester.runAsync(computer.startLinking))!;

    await _pumpOpen(tester, phone, const LinkAnotherDeviceScreen());
    await tester.enterText(find.widgetWithText(TextField, 'Code'), 'k7qf2m9d');
    await tester.tap(find.text('Continue'));
    await _settle(tester);

    final shown =
        tester.widget<Text>(find.byKey(const Key('link-match-code'))).data!;
    expect(shown.replaceAll(' ', ''), start.matchCode);

    // Different numbers: nothing is approved.
    await tester.tap(find.text("No, they're different"));
    await tester.pumpAndSettle();
    expect(find.textContaining("Don't link this device"), findsOneWidget);
    expect(server.linkSession!['status'], 'pending');
  });

  testWidgets('matching numbers and the password link the device',
      (tester) async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final (phone, _) =
        (await tester.runAsync(() => _phoneAndComputer(server)))!;
    await tester.runAsync(() async {
      FlutterSecureStorage.setMockInitialValues({});
      final computer = _app(server);
      await computer.login(email: 'p@example.com', password: _password);
      await computer.startLinking();
    });

    await _pumpOpen(tester, phone, const LinkAnotherDeviceScreen());
    await tester.enterText(find.widgetWithText(TextField, 'Code'), 'K7QF-2M9D');
    await tester.tap(find.text('Continue'));
    await _settle(tester);
    await tester.tap(find.text('Yes, they match'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Password'), _password);
    await tester.tap(find.text('Continue'));
    await _settle(tester, 800);
    await tester.pumpAndSettle();

    expect(server.linkSession!['status'], 'approved');
    expect(find.textContaining('is linked'), findsOneWidget);
  });
}
