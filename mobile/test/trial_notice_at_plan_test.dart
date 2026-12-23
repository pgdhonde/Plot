// ADR-018 amendment (2026-12-23): the trial notice is shown when the person
// continues with the free trial on the plan screen, not at sign-up.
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
import 'package:tijori/models/plan_models.dart';
import 'package:tijori/screens/plans_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/signup_consent.dart';

/// backend/app/services/consent_ledger.py, trial-notice-1.0.
const _serverTrialHash =
    'e1757e6acc4cc63d25e96f44afa8c84ccd90bc5e26c3db6a2c2cc131656818b0';

typedef _Sent = List<(String, Map<String, dynamic>)>;

AppState _state(_Sent sent, {int consentStatus = 201}) => AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          final path = r.url.path;
          if (path.endsWith('/plan/public')) {
            return http.Response(jsonEncode({'enforced': true}), 200);
          }
          if (path.endsWith('/plan')) {
            return http.Response(
                jsonEncode({
                  'enforced': true,
                  'plan': 'premium',
                  'state': 'trial',
                  'source': 'trial',
                  'ends_at': '2027-02-21T00:00:00+00:00',
                }),
                200);
          }
          if (path.endsWith('/consent') && r.method == 'POST') {
            sent.add((path, jsonDecode(r.body) as Map<String, dynamic>));
            return http.Response(jsonEncode({'ok': true}), consentStatus);
          }
          return http.Response('{}', 404);
        }),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    );

/// A home page that opens the plan screen as at sign-up.
Future<void> _openPlans(WidgetTester tester, AppState state) async {
  tester.view.physicalSize = const Size(412, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => const PlansScreen(atSignup: true))),
              child: const Text('open plans'),
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open plans'));
  await tester.pumpAndSettle();
  expect(find.byType(PlansScreen), findsOneWidget);
}

Future<void> _continueWithTrial(WidgetTester tester) async {
  final button = find.widgetWithText(TextButton, 'Continue with free trial');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('the sign-up consent sheet no longer has the trial notice',
      (tester) async {
    final sent = <(String, Map<String, dynamic>)>[];
    final state = _state(sent);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showSignupConsent(context),
            child: const Text('sign up'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('sign up'));
    await tester.pumpAndSettle();
    expect(find.byType(SignupConsentSheet), findsOneWidget);
    expect(find.byType(TrialNoticeCard), findsNothing);
    expect(
        tester
            .widget<SignupConsentSheet>(find.byType(SignupConsentSheet))
            .trialNotice,
        isFalse);
  });

  testWidgets(
      'Continue with free trial shows the notice; I understand records it '
      'and moves on', (tester) async {
    final sent = <(String, Map<String, dynamic>)>[];
    await _openPlans(tester, _state(sent));
    await _continueWithTrial(tester);

    expect(find.byType(TrialNoticeCard), findsOneWidget);
    expect(find.text(trialNoticeTitle), findsOneWidget);
    // The trial's real end date, from the server.
    expect(find.textContaining('until 21 Feb 2027', findRichText: true),
        findsOneWidget);
    expect(find.byType(Checkbox), findsNothing);
    expect(sent, isEmpty, reason: 'nothing is recorded before I understand');

    await tester.tap(find.byKey(const Key('trial-notice-understand')));
    await tester.pumpAndSettle();

    final (_, body) = sent.single;
    expect(body['purpose'], 'trial_notice');
    expect(body['action'], 'granted');
    expect(body['notice_version'], trialNoticeVersion);
    expect(body['notice_hash'], _serverTrialHash);
    expect(body['affirmative_action'], 'tapped_button');
    expect(find.byType(PlansScreen), findsNothing);
  });

  testWidgets('Back to plans records nothing and stays', (tester) async {
    final sent = <(String, Map<String, dynamic>)>[];
    await _openPlans(tester, _state(sent));
    await _continueWithTrial(tester);
    await tester.tap(find.text('Back to plans'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    expect(find.byType(TrialNoticeCard), findsNothing);
    expect(find.byType(PlansScreen), findsOneWidget);
  });

  testWidgets('not saved: they stay on the plan screen', (tester) async {
    final sent = <(String, Map<String, dynamic>)>[];
    await _openPlans(tester, _state(sent, consentStatus: 500));
    await _continueWithTrial(tester);
    await tester.tap(find.byKey(const Key('trial-notice-understand')));
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
    expect(find.byType(PlansScreen), findsOneWidget);
    expect(find.textContaining("Couldn't save that"), findsOneWidget);
  });

  testWidgets('choosing a paid plan does not show the trial notice',
      (tester) async {
    final sent = <(String, Map<String, dynamic>)>[];
    await _openPlans(tester, _state(sent));
    final paid = find.textContaining('Start with Premium');
    await tester.ensureVisible(paid);
    await tester.tap(paid);
    await tester.pumpAndSettle();
    expect(find.byType(TrialNoticeCard), findsNothing);
    expect(sent, isEmpty);
  });
}
