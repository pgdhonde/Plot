import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/consent_models.dart';
import 'package:tijori/models/plan_models.dart';
import 'package:tijori/screens/plans_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/signup_consent.dart';

/// The server's fingerprint of the trial notice
/// (backend/app/services/consent_ledger.py, trial-notice-1.0).
const _serverTrialHash =
    'e1757e6acc4cc63d25e96f44afa8c84ccd90bc5e26c3db6a2c2cc131656818b0';

Map<String, dynamic> _planJson(
        {String plan = 'premium', String state = 'trial'}) =>
    {
      'enforced': true,
      'plan': plan,
      'state': state,
      'source': state == 'trial' ? 'trial' : 'play',
      'ends_at': '2027-02-01T00:00:00+00:00',
      'usage': {'storage_bytes': 1024},
    };

AppState _state(Map<String, dynamic>? plan) => AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          if (r.url.path.endsWith('/plan') && plan != null) {
            return http.Response(jsonEncode(plan), 200);
          }
          return http.Response(
              jsonEncode({
                'detail': "Pets & care isn't included in the Free plan. "
                    'Upgrade to add records here.'
              }),
              402);
        }),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    );

Future<AppState> _pumpPlans(WidgetTester tester, Size size,
    {Map<String, dynamic>? plan}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = _state(plan);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(theme: TijoriTheme.build(), home: const PlansScreen()),
  ));
  await tester.pumpAndSettle();
  return state;
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  group('plan rules match ADR-018', () {
    test('four plans, yearly prices, storage and people', () {
      expect(
          plans.map((p) => p.id), ['free', 'base', 'premium', 'super_premium']);
      expect(plans.map((p) => p.priceInr), [0, 99, 999, 4999]);
      expect(plans.map((p) => p.storageMb), [0, 100, 1024, 2048]);
      expect(plans.map((p) => p.familyMembers), [2, 4, 6, 8]);
      expect(plans.map((p) => p.families), [1, 1, 2, 4]);
      expect(plans.map((p) => p.trustedContacts), [3, 3, 10, 20]);
      expect(plans.map((p) => p.linkCategories), [0, 0, 5, null]);
      expect(planById('super_premium').title, '₹4,999 – Super Premium');
    });

    test('the trial notice is the exact text the server knows', () async {
      expect(await trialNoticeHash(), _serverTrialHash);
      expect(trialNoticeCanonical(), contains('until [date].'));
      expect(trialEndFrom(DateTime(2026, 12, 3)), DateTime(2027, 2, 1));
    });

    test('signup sends the trial notice only when it was shown', () async {
      const without = SignupConsent(
          privacyNotice: true, terms: null, adult: true, marketing: false);
      expect((await without.events()).map((e) => e['purpose']),
          isNot(contains('trial_notice')));

      const withTrial = SignupConsent(
          privacyNotice: true,
          terms: null,
          adult: true,
          marketing: false,
          trial: true);
      final trial = (await withTrial.events())
          .singleWhere((e) => e['purpose'] == 'trial_notice');
      expect(trial['action'], 'granted');
      expect(trial['notice_version'], trialNoticeVersion);
      expect(trial['notice_hash'], _serverTrialHash);
      expect(trial['affirmative_action'], 'ticked_checkbox');
    });
  });

  testWidgets('the trial notice card shows the end date and needs a tick',
      (tester) async {
    var ticked = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => TrialNoticeCard(
            endsOn: DateTime(2027, 2, 1),
            value: ticked,
            onChanged: (v) => setState(() => ticked = v),
          ),
        ),
      ),
    ));
    expect(find.text(trialNoticeTitle), findsOneWidget);
    expect(find.textContaining('until 1 Feb 2027', findRichText: true),
        findsOneWidget);
    expect(find.textContaining('permanently deleted', findRichText: true),
        findsOneWidget);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    expect(ticked, isTrue);
  });

  testWidgets('phone: four plan tiles, Premium chosen, switching plans',
      (tester) async {
    await _pumpPlans(tester, const Size(412, 1800), plan: _planJson());
    expect(find.text('Choose how your family stays prepared'), findsOneWidget);
    expect(find.text('₹999 – Premium'), findsOneWidget);
    expect(find.text('Recommended'), findsOneWidget);
    expect(find.text('Start with Premium — ₹999'), findsOneWidget);
    expect(find.textContaining('Premium (free trial)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('plan-tile-super_premium')));
    await tester.pumpAndSettle();
    expect(find.text('Start with Super Premium — ₹4,999'), findsOneWidget);
    expect(find.text('2 GB'), findsOneWidget);

    await tester.ensureVisible(find.text('See all features'));
    await tester.tap(find.text('See all features'));
    await tester.pumpAndSettle();
    expect(find.text('Linking related records'), findsOneWidget);
    expect(find.text('Unlimited'), findsWidgets);
  });

  testWidgets('phone: no logo line, and no "continue with Free" outside sign-up',
      (tester) async {
    await _pumpPlans(tester, const Size(412, 1800), plan: _planJson());
    expect(find.text('tijori.ai', findRichText: true), findsNothing);
    expect(find.textContaining('Continue with'), findsNothing);

    // On the trial, Free is where they already are: nothing to press.
    await tester.tap(find.byKey(const ValueKey('plan-tile-free')));
    await tester.pumpAndSettle();
    final button = tester.widget<FilledButton>(find.ancestor(
        of: find.text("You're on the free trial"),
        matching: find.byType(FilledButton)));
    expect(button.onPressed, isNull);
    expect(find.byType(PlansScreen), findsOneWidget);
  });

  testWidgets('phone: on a paid plan, Free explains cancelling in Google Play',
      (tester) async {
    await _pumpPlans(tester, const Size(412, 1800),
        plan: _planJson(plan: 'base', state: 'active'));
    await tester.tap(find.byKey(const ValueKey('plan-tile-free')));
    await tester.pumpAndSettle();
    expect(find.textContaining('To move to Free, cancel your subscription'),
        findsOneWidget);
    final manage = find.widgetWithText(FilledButton, 'Manage subscription');
    await tester.ensureVisible(manage);
    await tester.tap(manage);
    await tester.pumpAndSettle();
    expect(find.text('Manage your subscription'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    // Still on the page: nothing was changed.
    expect(find.byType(PlansScreen), findsOneWidget);
  });

  testWidgets('phone: the current paid plan is not offered again',
      (tester) async {
    await _pumpPlans(tester, const Size(412, 1800),
        plan: _planJson(plan: 'premium', state: 'active'));
    // The next plan up is chosen first.
    expect(find.text('Start with Super Premium — ₹4,999'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('plan-tile-premium')));
    await tester.pumpAndSettle();
    final button = tester.widget<FilledButton>(find.ancestor(
        of: find.text('Your current plan'),
        matching: find.byType(FilledButton)));
    expect(button.onPressed, isNull);
  });

  testWidgets('wide: four cards and the detailed comparison', (tester) async {
    await _pumpPlans(tester, const Size(1500, 1600), plan: _planJson());
    expect(find.text('Choose the right plan for your family'), findsOneWidget);
    // The website keeps its logo line.
    expect(find.text('tijori.ai', findRichText: true), findsOneWidget);
    for (final title in [
      'Free',
      '₹99 – Base',
      '₹999 – Premium',
      '₹4,999 – Super Premium'
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text('No ads or data selling'), findsOneWidget);
    expect(find.text('Trusted contacts'), findsNothing);
    await tester.ensureVisible(find.text('Expand all'));
    await tester.tap(find.text('Expand all'));
    await tester.pumpAndSettle();
    expect(find.text('Trusted contacts'), findsOneWidget);
    expect(find.text('Records per category'), findsOneWidget);
    expect(find.text('3 (after the trial)'), findsOneWidget);
  });

  testWidgets('the family photo is packed in the app and shown on both layouts',
      (tester) async {
    // In the app bundle (pubspec assets), not fetched from anywhere.
    final bytes = await rootBundle.load('assets/images/plans_family.png');
    expect(bytes.lengthInBytes, greaterThan(0));

    for (final size in const [Size(412, 1800), Size(1500, 1600)]) {
      await _pumpPlans(tester, size, plan: _planJson());
      final photo = find.byKey(const ValueKey('plans-family-photo'));
      expect(photo, findsOneWidget, reason: '$size');
      final image = tester.widget<Image>(photo).image as AssetImage;
      expect(image.assetName, 'assets/images/plans_family.png');
    }
  });

  testWidgets('a plan limit from the server opens the upgrade sheet',
      (tester) async {
    final state = _state(null);
    String? shown;
    state.api.onPlanLimit = (m) => shown = m;
    await expectLater(
        state.api.post('/records', {}),
        throwsA(
            isA<ApiException>().having((e) => e.statusCode, 'status', 402)));
    expect(shown, contains("isn't included in the Free plan"));

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showUpgradeSheet(context, shown!),
          child: const Text('go'),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('Upgrade your plan'), findsOneWidget);
    expect(find.text('See plans'), findsOneWidget);
  });
}
