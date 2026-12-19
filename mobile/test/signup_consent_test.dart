import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/features.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/consent_models.dart';
import 'package:tijori/screens/login_screen.dart';
import 'package:tijori/screens/privacy_policy_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/signup_consent.dart';

Finder _box(String text) => find.textContaining(text, findRichText: true);

Future<(AppState, List<http.Request>)> _pump(WidgetTester tester,
    {bool plansOn = false}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final requests = <http.Request>[];
  final state = AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        if (r.url.path.endsWith('/plan/public')) {
          return http.Response(
              jsonEncode({'enforced': plansOn, 'trial_days': 30}), 200);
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
  await tester.enterText(
      find.widgetWithText(TextFormField, 'Your full name'), 'Asha');
  await tester.enterText(
      find.widgetWithText(TextFormField, 'Email address'), 'Asha@Example.com');
  await tester.enterText(
      find.widgetWithText(TextFormField, 'Create a password'), 'a-long-password-1');
  await tester.ensureVisible(find.text('Create My Tijori Account'));
  await tester.tap(find.text('Create My Tijori Account'));
  await tester.pumpAndSettle();
  return (state, requests);
}

Future<void> _tick(WidgetTester tester, String text) async {
  if (_box(text).evaluate().isEmpty) {
    // Scrolled past it (the list is longer with the trial notice).
    await tester.scrollUntilVisible(_box(text), -200,
        scrollable: find
            .descendant(
                of: find.byType(SignupConsentSheet),
                matching: find.byType(Scrollable))
            .first);
  }
  await tester.ensureVisible(_box(text));
  await tester.pumpAndSettle();
  await tester.tap(_box(text));
  await tester.pump();
}

final _trialBox = find.descendant(
    of: find.byType(TrialNoticeCard), matching: find.byType(CheckboxListTile));

/// Whether the sheet includes the free-trial notice (it may be off screen).
bool _trialShown(WidgetTester tester) => tester
    .widget<SignupConsentSheet>(find.byType(SignupConsentSheet))
    .trialNotice;

/// The free-trial notice, shown when plans are on, must be ticked too.
Future<void> _tickTrialIfShown(WidgetTester tester) async {
  if (!_trialShown(tester)) return;
  await tester.scrollUntilVisible(_trialBox, 200,
      scrollable: find
          .descendant(
              of: find.byType(SignupConsentSheet),
              matching: find.byType(Scrollable))
          .first);
  await tester.pumpAndSettle();
  await tester.tap(_trialBox);
  await tester.pump();
}

Future<bool> _agreeEnabled(WidgetTester tester) async {
  final button = find.widgetWithText(FilledButton, 'Agree & send code');
  await tester.scrollUntilVisible(button, 200,
      scrollable: find
          .descendant(
              of: find.byType(SignupConsentSheet),
              matching: find.byType(Scrollable))
          .first);
  return tester.widget<FilledButton>(button).enabled;
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('no code is sent until the required boxes are ticked',
      (tester) async {
    final (_, requests) = await _pump(tester);

    expect(find.byType(SignupConsentSheet), findsOneWidget);
    expect(find.text('Your Privacy Matters'), findsOneWidget);
    expect(requests, isEmpty, reason: 'nothing is sent before agreeing');
    // Terms stay hidden until the document exists.
    expect(_box('Terms & Conditions'),
        termsConsentEnabled ? findsOneWidget : findsNothing);
    final footnote = find.text('Age confirmation is a self-declaration, not '
        'independent age verification.');
    await tester.scrollUntilVisible(footnote, 200,
        scrollable: find
            .descendant(
                of: find.byType(SignupConsentSheet),
                matching: find.byType(Scrollable))
            .first);
    expect(footnote, findsOneWidget);

    // Nothing is pre-ticked; marketing alone isn't enough.
    expect(await _agreeEnabled(tester), isFalse);
    await _tick(tester, 'I would like to receive product updates');
    expect(await _agreeEnabled(tester), isFalse);
    await _tick(tester, 'I have read the Privacy Notice');
    expect(await _agreeEnabled(tester), isFalse);
    await _tick(tester, 'I confirm that I am 18 years');
    if (pricingEnabled) {
      expect(await _agreeEnabled(tester), isFalse);
      await _tickTrialIfShown(tester);
    }
    expect(await _agreeEnabled(tester), isTrue);

    await tester.tap(find.text('Agree & send code'));
    await tester.pumpAndSettle();
    expect(requests.single.url.path, '/api/v1/auth/signup/start');
  });

  testWidgets('cancel sends nothing and keeps the form', (tester) async {
    final (state, requests) = await _pump(tester);
    await tester.scrollUntilVisible(find.text('Cancel'), 200,
        scrollable: find
            .descendant(
                of: find.byType(SignupConsentSheet),
                matching: find.byType(Scrollable))
            .first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(SignupConsentSheet), findsNothing);
    expect(requests, isEmpty);
    expect(find.text('Asha@Example.com'), findsOneWidget);
    expect(await state.store.readPendingConsents(), isNull);
  });

  testWidgets('Read Privacy Notice opens the policy', (tester) async {
    await _pump(tester);
    await tester.ensureVisible(find.text('Read Privacy Notice'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read Privacy Notice'));
    await tester.pumpAndSettle();
    expect(find.byType(PrivacyPolicyScreen), findsOneWidget);
  });

  testWidgets('choices are kept for the account until recorded',
      (tester) async {
    final (state, _) = await _pump(tester);
    await _tick(tester, 'I have read the Privacy Notice');
    await _tick(tester, 'I confirm that I am 18 years');
    await _tickTrialIfShown(tester);
    await tester.ensureVisible(find.text('Agree & send code'));
    await tester.tap(find.text('Agree & send code'));
    await tester.pumpAndSettle();
    final saved = jsonDecode((await state.store.readPendingConsents())!) as Map;
    expect(saved['email'], 'asha@example.com');
    final events = [for (final e in saved['events'] as List) e as Map];
    expect({for (final e in events) e['purpose']: e['action']}, {
      'privacy_notice': 'granted',
      if (termsConsentEnabled) 'terms': 'granted',
      'age_18_plus': 'granted',
      'marketing_email': 'refused',
      if (pricingEnabled) 'trial_notice': 'granted',
    });
  });

  testWidgets('the server switching plans on adds the trial notice',
      (tester) async {
    // The web and builds without pricing ask the server (ADR-018), as the
    // server then requires the notice at sign-up.
    final (state, requests) = await _pump(tester, plansOn: true);
    expect(_trialShown(tester), isTrue);
    expect(state.showPlans, isTrue);
    await _tick(tester, 'I have read the Privacy Notice');
    await _tick(tester, 'I confirm that I am 18 years');
    expect(await _agreeEnabled(tester), isFalse);
    await _tickTrialIfShown(tester);
    expect(await _agreeEnabled(tester), isTrue);
    await tester.ensureVisible(find.text('Agree & send code'));
    await tester.tap(find.text('Agree & send code'));
    await tester.pumpAndSettle();
    expect(requests.single.url.path, '/api/v1/auth/signup/start');
    final saved = jsonDecode((await state.store.readPendingConsents())!) as Map;
    expect([for (final e in saved['events'] as List) (e as Map)['purpose']],
        contains('trial_notice'));
  });

  testWidgets('plans off on the server: no trial notice without pricing',
      (tester) async {
    final (state, _) = await _pump(tester);
    expect(_trialShown(tester), pricingEnabled);
    expect(state.plansLive, isFalse);
  });

  test('consent events name each purpose, the notice and the action',
      () async {
    const c = SignupConsent(
        privacyNotice: true, terms: null, adult: true, marketing: false);
    final events = await c.events();
    expect([for (final e in events) e['purpose']],
        ['privacy_notice', 'age_18_plus', 'marketing_email']);
    final privacy = events.first;
    expect(privacy['action'], 'granted');
    expect(privacy['affirmative_action'], 'ticked_checkbox');
    expect(privacy['notice_version'], consentNoticeVersion);
    expect(privacy['notice_hash'], await privacyNoticeHash());
    expect(events.last['action'], 'refused');
    expect(events.last['affirmative_action'], 'left_unticked');
  });
}
