import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/open_link.dart';
import 'package:tijori/core/platform.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/screens/forgot_password_screen.dart';
import 'package:tijori/screens/link_device_screen.dart' show QrCodeView;
import 'package:tijori/screens/login_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/web_sign_in_layout.dart';

AppState _state() => AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async => r.url.path.endsWith('/auth/options')
            ? http.Response('{"sms_enabled": false}', 200)
            : http.Response('{"detail": "not here"}', 404)),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    );

Future<void> _pump(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: _state(),
    child: MaterialApp(theme: TijoriTheme.build(), home: const LoginScreen()),
  ));
  await tester.pumpAndSettle();
}

void main() {
  final opened = <String>[];
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    AppPlatform.debugIsWeb = true;
    opened.clear();
    debugOpenLink = opened.add;
  });
  tearDown(() {
    AppPlatform.debugIsWeb = null;
    debugOpenLink = null;
  });

  testWidgets('wide screen: panel beside the form, QR code to the app',
      (tester) async {
    await _pump(tester, const Size(1440, 900));
    expect(find.byType(WebSignInLayout), findsOneWidget);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Encrypted on your device'), findsOneWidget);
    expect(find.text('You choose who sees what'), findsOneWidget);
    expect(find.byType(QrCodeView), findsOneWidget);
    expect(find.textContaining('Scan to get Tijori'), findsOneWidget);
    // Accounts are made in the app, never on the web.
    expect(find.text('Create a new account'), findsNothing);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.textContaining('On a shared computer?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow screen: no panel and no QR code', (tester) async {
    await _pump(tester, const Size(390, 844));
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Encrypted on your device'), findsNothing);
    expect(find.byType(QrCodeView), findsNothing);
    expect(find.textContaining('Get Tijori on Android'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('links open only the fixed public addresses', (tester) async {
    await _pump(tester, const Size(1440, 900));
    for (final text in [
      'Get it on Google Play',
      'tijori.ai',
      'Privacy policy',
      'Help: founder@tijori.ai',
    ]) {
      // A button: the panel's tijori.ai name is not a link.
      final button = find.widgetWithText(TextButton, text);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
    }
    expect(opened, [
      kPlayStoreUrl,
      'https://tijori.ai/',
      'https://tijori.ai/privacy',
      'mailto:founder@tijori.ai',
    ]);
  });

  testWidgets('Forgot password? still works inside the new page',
      (tester) async {
    await _pump(tester, const Size(1440, 900));
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Email'), 'asha@example.com');
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(find.byType(ForgotPasswordScreen), findsOneWidget);
  });

  testWidgets('the apps keep their own sign-in screen', (tester) async {
    AppPlatform.debugIsWeb = false;
    await _pump(tester, const Size(390, 844));
    expect(find.byType(WebSignInLayout), findsNothing);
    expect(find.text('Welcome back'), findsNothing);
    expect(find.textContaining('I already have an account'), findsOneWidget);
  });
}
