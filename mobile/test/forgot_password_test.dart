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
import 'package:tijori/screens/forgot_password_screen.dart';
import 'package:tijori/screens/login_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

/// A fake server for the reset; [requests] records (path, body).
AppState _state(List<(String, Map)> requests,
    {bool needsSms = false, int completeStatus = 204}) {
  return AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        final path = r.url.path.replaceFirst('/api/v1', '');
        final body = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body);
        requests.add((path, body as Map));
        return switch (path) {
          '/auth/options' => http.Response('{"sms_enabled": false}', 200),
          '/auth/password-reset/start' => http.Response(
              jsonEncode({
                'reset_id': 'ticket-123',
                'needs_sms': needsSms,
                'resend_after_seconds': 30,
              }),
              200),
          '/auth/password-reset/complete' => completeStatus == 204
              ? http.Response('', 204)
              : http.Response('{"detail": "That code doesn\'t match."}',
                  completeStatus),
          // Signing in afterwards: not needed for these checks.
          _ => http.Response('{"detail": "not here"}', 404),
        };
      }),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
  );
}

Future<void> _pump(WidgetTester tester, AppState state, Widget home) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(theme: TijoriTheme.build(), home: home),
  ));
  await tester.pumpAndSettle();
}

Future<void> _fillAndReset(WidgetTester tester,
    {String code = '123456', String pw = 'new-password-1'}) async {
  await tester.enterText(
      _otp('otp-email'), code);
  await tester.enterText(find.widgetWithText(TextFormField, 'New password'), pw);
  await tester.enterText(
      find.widgetWithText(TextFormField, 'Confirm new password'), pw);
  await tester.ensureVisible(find.text('Reset password'));
  await tester.tap(find.text('Reset password'));
  await tester.pumpAndSettle();
}

/// The text field under a set of code boxes.
Finder _otp(String key) => find.descendant(
    of: find.byKey(ValueKey(key)), matching: find.byType(TextField));

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('sign in offers Forgot password?, with the email carried over',
      (tester) async {
    await _pump(tester, _state([]), const LoginScreen());
    // Not while creating an account.
    expect(find.text('Forgot password?'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('sign-in-switch')));
    await tester.pump();
    await tester.enterText(
        find.widgetWithText(TextFormField, 'you@example.com'), 'asha@example.com');
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    expect(find.byType(ForgotPasswordScreen), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'asha@example.com'),
        findsOneWidget);
  });

  testWidgets('code and new password: sent to the server, then signs in',
      (tester) async {
    final requests = <(String, Map)>[];
    await _pump(tester, _state(requests),
        const ForgotPasswordScreen(email: 'asha@example.com'));
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.textContaining('If an account exists for asha@example.com'),
        findsOneWidget);
    expect(find.text('Code from your SMS'), findsNothing);
    expect(find.text('Resend code in 30s'), findsOneWidget);

    await _fillAndReset(tester);
    final complete =
        requests.where((r) => r.$1 == '/auth/password-reset/complete').single;
    expect(complete.$2, {
      'reset_id': 'ticket-123',
      'email_code': '123456',
      'new_password': 'new-password-1',
    });
    // Then it signs in with the new password on this device.
    final login = requests.where((r) => r.$1 == '/auth/login').single;
    expect(login.$2['password'], 'new-password-1');
  });

  testWidgets('passwords must match and be 8+ characters', (tester) async {
    final requests = <(String, Map)>[];
    await _pump(tester, _state(requests),
        const ForgotPasswordScreen(email: 'asha@example.com'));
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();

    await tester.enterText(
        _otp('otp-email'), '123456');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'New password'), 'short');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Confirm new password'), 'other');
    await tester.tap(find.text('Reset password'));
    await tester.pumpAndSettle();
    expect(find.text('Use at least 8 characters'), findsOneWidget);
    expect(find.text("The passwords don't match"), findsOneWidget);
    expect(requests.where((r) => r.$1 == '/auth/password-reset/complete'),
        isEmpty);
  });

  testWidgets('a wrong code says so', (tester) async {
    await _pump(tester, _state([], completeStatus: 400),
        const ForgotPasswordScreen(email: 'asha@example.com'));
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    await _fillAndReset(tester, code: '000000');
    expect(find.textContaining("That code doesn't match"), findsOneWidget);
  });

  testWidgets('while SMS is on, an SMS code is asked for too',
      (tester) async {
    final requests = <(String, Map)>[];
    await _pump(tester, _state(requests, needsSms: true),
        const ForgotPasswordScreen(email: 'asha@example.com'));
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    expect(find.text('Code from your SMS'), findsOneWidget);
    await tester.enterText(
        _otp('otp-sms'), '654321');
    await _fillAndReset(tester);
    final complete =
        requests.where((r) => r.$1 == '/auth/password-reset/complete').single;
    expect(complete.$2['mobile_code'], '654321');
  });

  testWidgets('the eye button shows and hides the password', (tester) async {
    await _pump(tester, _state([]), const LoginScreen());
    final field = find.widgetWithText(TextFormField, 'Create a strong password');
    await tester.enterText(field, 'secret-pass-1');
    bool hidden() => tester
        .widget<EditableText>(
            find.descendant(of: field, matching: find.byType(EditableText)))
        .obscureText;
    expect(hidden(), isTrue);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(hidden(), isFalse);
    expect(find.text('secret-pass-1'), findsOneWidget);
    await tester.tap(find.byTooltip('Hide password'));
    await tester.pump();
    expect(hidden(), isTrue);
  });
}
