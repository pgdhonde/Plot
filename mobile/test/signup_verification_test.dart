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
import 'package:tijori/screens/login_screen.dart';
import 'package:tijori/screens/verify_signup_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/signup_consent.dart';

/// "Your Privacy Matters" comes first: tick the required boxes and agree.
Future<void> _agreeToConsent(WidgetTester tester) async {
  expect(find.byType(SignupConsentSheet), findsOneWidget);
  for (final text in [
    'I have read the Privacy Notice',
    'I confirm that I am 18 years',
  ]) {
    final box = find.textContaining(text, findRichText: true);
    await tester.ensureVisible(box);
    await tester.tap(box);
    await tester.pump();
  }
  // With plans on, the free-trial notice must be ticked too (ADR-018).
  final trial = find.descendant(
      of: find.byType(TrialNoticeCard),
      matching: find.byType(CheckboxListTile));
  if (tester
      .widget<SignupConsentSheet>(find.byType(SignupConsentSheet))
      .trialNotice) {
    await tester.scrollUntilVisible(trial, 200,
        scrollable: find
            .descendant(
                of: find.byType(SignupConsentSheet),
                matching: find.byType(Scrollable))
            .first);
    await tester.pumpAndSettle();
    await tester.tap(trial);
    await tester.pump();
  }
  await tester.ensureVisible(find.text('Agree & send code'));
  await tester.tap(find.text('Agree & send code'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('verification is on unless deliberately switched off', () {
    expect(kVerifySignup, isTrue);
  });

  testWidgets('signup asks for a mobile and goes to the code screen',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    final requests = <http.Request>[];
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          if (r.url.path.endsWith('/plan/public')) {
            return http.Response(jsonEncode({'enforced': false}), 200);
          }
          if (r.url.path.endsWith('/auth/options')) {
            return http.Response(jsonEncode({'sms_enabled': true}), 200);
          }
          requests.add(r);
          return http.Response(
            jsonEncode({
              'signup_id': 's1',
              'email': 'asha@example.com',
              'mobile': '+919876543210',
              'email_verified': false,
              'mobile_verified': false,
            }),
            200,
          );
        }),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    );
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(theme: TijoriTheme.build(), home: const LoginScreen()),
    ));

    await tester.enterText(
        find.widgetWithText(TextFormField, 'Your full name'), 'Asha');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'you@example.com'), 'asha@example.com');
    await tester.enterText(
        find.widgetWithText(TextFormField, '10-digit mobile number'), '9876543210');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Create a strong password'), 'a-long-password-1');
    await tester.ensureVisible(find.text('Create my Tijori'));
    await tester.tap(find.text('Create my Tijori'));
    await tester.pumpAndSettle();
    await _agreeToConsent(tester);

    // The verified flow, not the development-only /auth/register shortcut.
    expect(requests.single.url.path, '/api/v1/auth/signup/start');
    expect(jsonDecode(requests.single.body)['mobile'], '+919876543210');
    expect(find.byType(VerifySignupScreen), findsOneWidget);
    expect(find.text('Email code'), findsOneWidget);
    expect(find.text('SMS code'), findsOneWidget);
    expect(find.textContaining('2Factor sender'), findsOneWidget);
  });

  testWidgets('with SMS switched off, signup asks for the email only',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    final requests = <http.Request>[];
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          if (r.url.path.endsWith('/plan/public')) {
            return http.Response(jsonEncode({'enforced': false}), 200);
          }
          if (r.url.path.endsWith('/auth/options')) {
            return http.Response(jsonEncode({'sms_enabled': false}), 200);
          }
          requests.add(r);
          return http.Response(
            jsonEncode({
              'signup_id': 's1',
              'email': 'asha@example.com',
              'mobile': null,
              'email_verified': false,
              'mobile_verified': false,
            }),
            200,
          );
        }),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    );
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(theme: TijoriTheme.build(), home: const LoginScreen()),
    ));
    await tester.pumpAndSettle();

    expect(state.smsEnabled, isFalse);
    expect(find.widgetWithText(TextFormField, '10-digit mobile number'), findsNothing);
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Your full name'), 'Asha');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'you@example.com'), 'asha@example.com');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Create a strong password'), 'a-long-password-1');
    await tester.ensureVisible(find.text('Create my Tijori'));
    await tester.tap(find.text('Create my Tijori'));
    await tester.pumpAndSettle();
    await _agreeToConsent(tester);

    expect(requests.single.url.path, '/api/v1/auth/signup/start');
    expect((jsonDecode(requests.single.body) as Map).containsKey('mobile'),
        isFalse);
    expect(find.byType(VerifySignupScreen), findsOneWidget);
    expect(find.text('Email code'), findsOneWidget);
    expect(find.text('SMS code'), findsNothing);
    expect(find.textContaining('It expires in 5 minutes'), findsOneWidget);
  });

  test('a new password needs 8 characters, with letters and numbers', () {
    const problem = 'Use at least 8 characters, with letters and numbers';
    expect(newPasswordProblem('short1'), problem);
    expect(newPasswordProblem('onlyletters'), problem);
    expect(newPasswordProblem('12345678'), problem);
    expect(newPasswordProblem('letters123'), isNull);
    expect(newPasswordProblem('a-long-password-1'), isNull);
  });

  testWidgets('signup refuses a password without a number, and sends nothing',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    final requests = <http.Request>[];
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          if (r.url.path.endsWith('/plan/public')) {
            return http.Response(jsonEncode({'enforced': false}), 200);
          }
          if (r.url.path.endsWith('/auth/options')) {
            return http.Response(jsonEncode({'sms_enabled': false}), 200);
          }
          requests.add(r);
          return http.Response('{}', 500);
        }),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    );
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(theme: TijoriTheme.build(), home: const LoginScreen()),
    ));
    await tester.pumpAndSettle();

    // The design: the tabs, the title and the tip under the password.
    expect(find.text('Create Account'), findsOneWidget);
    expect(find.text('Start organising what matters to your family.'),
        findsOneWidget);
    expect(find.text('Use at least 8 characters, with letters and numbers.'),
        findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Your full name'), 'Asha');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'you@example.com'), 'asha@example.com');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Create a strong password'), 'only-letters');
    await tester.ensureVisible(find.text('Create my Tijori'));
    await tester.tap(find.text('Create my Tijori'));
    await tester.pumpAndSettle();

    expect(find.text('Use at least 8 characters, with letters and numbers'),
        findsOneWidget);
    expect(find.byType(SignupConsentSheet), findsNothing);
    expect(requests, isEmpty);
  });
}
