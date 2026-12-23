// ADR-018: right after sign-up in the app, "Choose your plan" opens before
// the Emergency Kit. Free continues the trial; a paid plan is bought through
// Google Play and the page moves on only once the server confirms it.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/billing_service.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/features.dart';
import 'package:tijori/core/platform.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/models/plan_models.dart';
import 'package:tijori/screens/home_shell.dart';
import 'package:tijori/screens/plans_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

import 'security/fake_tijori_server.dart';

class _Play implements PlayStoreGateway {
  final controller = StreamController<List<PurchaseDetails>>.broadcast();
  final bought = <String>[];

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => controller.stream;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<List<PlayProduct>> loadProducts() async => [
        for (final e in {'base': '₹99.00', 'premium': '₹999.00'}.entries)
          PlayProduct(
            planId: e.key,
            price: e.value,
            details: ProductDetails(
              id: playProductIds[e.key]!,
              title: e.key,
              description: '',
              price: e.value,
              rawPrice: 0,
              currencyCode: 'INR',
            ),
          ),
      ];

  @override
  Future<void> buy(PlayProduct product,
          {required String accountId,
          PurchaseDetails? replacing,
          required bool upgrade}) async =>
      bought.add(product.planId);

  @override
  Future<void> restore() async {}

  @override
  Future<void> complete(PurchaseDetails purchase) async {}

  @override
  Future<List<String>> subscriptionTokens() async => const [];
}

PurchaseDetails _purchase(PurchaseStatus status) => PurchaseDetails(
      purchaseID: 'GPA.1',
      productID: 'tijori_premium',
      verificationData: PurchaseVerificationData(
        localVerificationData: '',
        serverVerificationData: 'tok-123456789',
        source: 'google_play',
      ),
      transactionDate: '0',
      status: status,
    )..pendingCompletePurchase = true;

Map<String, dynamic> _plan(String plan, String state, String source) => {
      'enforced': true,
      'plan': plan,
      'state': state,
      'source': source,
      'ends_at': '2027-02-04T00:00:00+00:00',
      'usage': {'storage_bytes': 0},
      'play_account_id': 'acct-hash',
    };

(AppState, _Play) _setup() {
  final play = _Play();
  final family = Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner');
  final state = AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        if (r.url.path.endsWith('/plan')) {
          return http.Response(
              jsonEncode(_plan('premium', 'trial', 'trial')), 200);
        }
        if (r.url.path.endsWith('/plan/play/verify')) {
          return http.Response(
              jsonEncode(_plan('premium', 'active', 'play')), 200);
        }
        return http.Response('[]', 200);
      }),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
    playStore: play,
  )
    ..authenticated = true
    ..userId = 'u1'
    ..families = [family]
    ..activeFamily = family;
  return (state, play);
}

/// A page that opens the sign-up plans and notes when they close.
Future<List<String>> _open(WidgetTester tester, AppState state) async {
  tester.view.physicalSize = const Size(412, 1900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await state.loadAccountPlan();
    await state.billing!.start();
  });
  final events = <String>[];
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => const PlansScreen(atSignup: true)));
              events.add('closed');
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return events;
}

/// Lets Google Play's answer arrive. Not pumpAndSettle: a spinner turns
/// while a purchase is open.
Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Scrolls the plans page to the free trial button.
Future<void> _toTrial(WidgetTester tester) async {
  final button = find.text('Continue with free trial');
  await tester.scrollUntilVisible(
    button,
    200,
    scrollable: find
        .descendant(
            of: find.byType(PlansScreen), matching: find.byType(Scrollable))
        .first,
  );
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
}

/// The trial notice (ADR-018 amendment, 2026-12-23): "I understand".
Future<void> _understand(WidgetTester tester) async {
  expect(find.text(trialNoticeTitle), findsOneWidget);
  await tester.tap(find.byKey(const Key('trial-notice-understand')));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('Premium is chosen; no way back; free trial continues',
      (tester) async {
    final (state, play) = _setup();
    final events = await _open(tester, state);

    expect(find.text('Choose your plan'), findsOneWidget);
    expect(find.textContaining('your 2-month free trial has started'),
        findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    expect(find.text('Start with Premium — ₹999.00'), findsOneWidget);
    // The trial isn't shown as a "current plan" here.
    expect(find.textContaining('Your plan:'), findsNothing);

    // The phone's back button doesn't skip the choice.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PlansScreen), findsOneWidget);

    await tester.ensureVisible(find.text('Continue with free trial'));
    await tester.tap(find.text('Continue with free trial'));
    await tester.pumpAndSettle();
    await _understand(tester);
    expect(find.byType(PlansScreen), findsNothing);
    expect(events, ['closed']);
    expect(play.bought, isEmpty);
  });

  testWidgets('Free tile: the main button continues the trial',
      (tester) async {
    final (state, _) = _setup();
    final events = await _open(tester, state);
    await tester.tap(find.byKey(const ValueKey('plan-tile-free')));
    await tester.pumpAndSettle();
    final cta = find.widgetWithText(FilledButton, 'Continue with free trial');
    expect(cta, findsOneWidget);
    await tester.ensureVisible(cta);
    await tester.tap(cta);
    await tester.pumpAndSettle();
    await _understand(tester);
    expect(events, ['closed']);
  });

  testWidgets('buying: cancelled or failed stays; confirmed moves on',
      (tester) async {
    final (state, play) = _setup();
    final events = await _open(tester, state);

    await tester.tap(find.text('Start with Premium — ₹999.00'));
    await _settle(tester);
    expect(play.bought, ['premium']);

    play.controller.add([_purchase(PurchaseStatus.canceled)]);
    await _settle(tester);
    expect(find.byType(PlansScreen), findsOneWidget);

    play.controller.add([_purchase(PurchaseStatus.error)]);
    await _settle(tester);
    expect(find.byType(PlansScreen), findsOneWidget);
    expect(find.textContaining("haven't been charged"), findsOneWidget);

    // Waiting for the payment: still here, and the trial is one tap away.
    play.controller.add([_purchase(PurchaseStatus.pending)]);
    await _settle(tester);
    expect(find.byType(PlansScreen), findsOneWidget);
    expect(events, isEmpty);

    play.controller.add([_purchase(PurchaseStatus.purchased)]);
    await _settle(tester);
    await tester.pumpAndSettle(); // confirmed: no spinner, the page closes
    expect(state.accountPlan!.planId, 'premium');
    expect(state.accountPlan!.isPlay, isTrue);
    expect(find.byType(PlansScreen), findsNothing);
    expect(events, ['closed']);
  });

  testWidgets('after sign-up: plans first, then the Emergency Kit',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final (state, _) = _setup();
    state
      ..pendingEmergencyKit = true
      ..pendingSignupPlan = true;

    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(theme: TijoriTheme.build(), home: const HomeShell()),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(PlansScreen), findsOneWidget);
    expect(find.text('New backup codes replace any you made before.'),
        findsNothing);

    await _toTrial(tester);
    await tester.tap(find.text('Continue with free trial'));
    await tester.pumpAndSettle();
    await _understand(tester);
    expect(state.pendingSignupPlan, isFalse);
    expect(find.byType(PlansScreen), findsNothing);
    // The Emergency Kit comes next (here it asks for the password, as no
    // sign-up password is in memory in this test).
    expect(find.text('New backup codes replace any you made before.'),
        findsOneWidget);
  });

  testWidgets('nothing opens on top of the sign-up code screen',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final (state, _) = _setup();
    state.authenticated = false;
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        navigatorKey: nav,
        theme: TijoriTheme.build(),
        home: Consumer<AppState>(
          builder: (_, s, __) =>
              s.authenticated ? const HomeShell() : const Text('sign-in'),
        ),
      ),
    ));
    // The code screen is open over the sign-in screen.
    nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Enter your code'))));
    await tester.pumpAndSettle();

    // The account is ready: the home screen opens underneath.
    state
      ..pendingEmergencyKit = true
      ..pendingSignupPlan = true
      ..authenticated = true;
    state.notifyListeners();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(PlansScreen), findsNothing);

    // The code screen closes; then the plans open.
    nav.currentState!.popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byType(PlansScreen), findsOneWidget);
  });

  testWidgets('without the plan step, the Emergency Kit opens straight away',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final (state, _) = _setup();
    state.pendingEmergencyKit = true; // web, or a build without pricing

    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(theme: TijoriTheme.build(), home: const HomeShell()),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(PlansScreen), findsNothing);
    expect(find.text('New backup codes replace any you made before.'),
        findsOneWidget);
  });

  // Run with and without --dart-define=TIJORI_PRICING=true.
  for (final web in [false, true]) {
    test('sign-up sets the plan step only with pricing, in the app (web: $web)',
        () async {
      AppPlatform.debugIsWeb = web;
      addTearDown(() => AppPlatform.debugIsWeb = null);
      final server = FakeTijoriServer(friendPublicKey: '');
      final app = AppState(
        api: ApiClient(baseUrl: 'http://test', client: server.client),
        crypto: CryptoService(),
        store: SecureStore(),
      );
      var session = await app.startSignup(
        displayName: 'Pournima',
        email: 'p@example.com',
        mobile: '+919800000000',
        password: 'Correct-Horse-Battery-42',
      );
      session = await app.verifySignupCode(session, 'email', '123456');
      session = await app.verifySignupCode(session, 'mobile', '654321');
      // The home screen opens at the first change after sign-in and looks
      // only then: both steps must already be set at that moment.
      (bool, bool)? atFirstSignedIn;
      app.addListener(() {
        if (app.authenticated && atFirstSignedIn == null) {
          atFirstSignedIn = (app.pendingSignupPlan, app.pendingEmergencyKit);
        }
      });
      await app.completeSignup(session);
      expect(app.authenticated, isTrue);
      expect(atFirstSignedIn, (pricingEnabled && !web, true));
      expect(app.pendingEmergencyKit, isTrue);
      expect(app.pendingSignupPlan, pricingEnabled && !web);
    });
  }

  test('a failed sign-up leaves no steps waiting', () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final app = AppState(
      api: ApiClient(baseUrl: 'http://test', client: server.client),
      crypto: CryptoService(),
      store: SecureStore(),
    );
    var session = await app.startSignup(
      displayName: 'Pournima',
      email: 'p@example.com',
      mobile: '+919800000000',
      password: 'Correct-Horse-Battery-42',
    );
    session = await app.verifySignupCode(session, 'email', '123456');
    session = await app.verifySignupCode(session, 'mobile', '654321');
    server.offline = true; // creating the account fails
    await app.completeSignup(session);
    expect(app.authenticated, isFalse);
    expect(app.pendingEmergencyKit, isFalse);
    expect(app.pendingSignupPlan, isFalse);
  });

  test('signing out forgets the plan step', () async {
    final (state, _) = _setup();
    state.pendingSignupPlan = true;
    await state.logout();
    expect(state.pendingSignupPlan, isFalse);
  });
}
