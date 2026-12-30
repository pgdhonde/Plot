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
import 'package:tijori/core/apple_terms.dart';
import 'package:tijori/core/billing_service.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/plan_models.dart';
import 'package:tijori/screens/delete_account_screen.dart';
import 'package:tijori/screens/plans_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

/// Buying plans on iPhone through the App Store (ADR-018 phase 5), against
/// a fake App Store and a fake server.

const _appleToken = '6a1f0c3e-2b4d-4e8f-9a7b-1c2d3e4f5a6b';
const _jws = 'eyJhbGciOiJFUzI1NiJ9.signed-by-apple.sig';

class FakeAppStore implements PlayStoreGateway, ManagesSubscriptions {
  final controller = StreamController<List<PurchaseDetails>>.broadcast();
  final bought = <(String, String, bool)>[];
  final completed = <String>[];
  int restores = 0;
  int manageOpened = 0;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => controller.stream;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<List<PlayProduct>> loadProducts() async => [
        for (final e in {'base': '₹99', 'premium': '₹999'}.entries)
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
      required bool upgrade}) async {
    bought.add((product.planId, accountId, replacing != null));
  }

  @override
  Future<void> restore() async => restores++;

  @override
  Future<void> complete(PurchaseDetails purchase) async =>
      completed.add(purchase.purchaseID ?? '');

  @override
  Future<List<String>> subscriptionTokens() async => const [];

  @override
  Future<void> showManageSubscriptions() async => manageOpened++;
}

PurchaseDetails _purchase(String product, PurchaseStatus status) =>
    PurchaseDetails(
      purchaseID: '2000000123',
      productID: product,
      verificationData: PurchaseVerificationData(
        localVerificationData: '{}',
        serverVerificationData: _jws,
        source: 'app_store',
      ),
      transactionDate: '0',
      status: status,
    )..pendingCompletePurchase = status == PurchaseStatus.purchased;

Map<String, dynamic> _plan(String plan, String state, String source,
        {bool shared = false, bool? renewing}) =>
    {
      'enforced': true,
      'plan': plan,
      'state': state,
      'source': source,
      'ends_at': '2027-12-27T00:00:00+00:00',
      'usage': {'storage_bytes': 0},
      'play_account_id': 'acct-hash',
      'apple_account_token': _appleToken,
      'apple_product_id': source == 'apple' ? playProductIds[plan] : null,
      'apple_family_shared': source == 'apple' ? shared : null,
      'auto_renewing': renewing ?? (source == 'trial' ? null : true),
    };

/// An AppState on iPhone (or Android with [android]) whose server answers
/// /plan with [plan] and checks Apple purchases.
(AppState, FakeAppStore, List<http.Request>) _setup(
    {Map<String, dynamic>? plan,
    bool appleIap = true,
    bool? serverAppleIap,
    bool android = false,
    int verifyStatus = 200}) {
  final store = FakeAppStore();
  final requests = <http.Request>[];
  final state = AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        requests.add(r);
        if (r.url.path.endsWith('/plan/public')) {
          return http.Response(
              jsonEncode({
                'enforced': true,
                'apple_iap': serverAppleIap ?? appleIap,
              }),
              200);
        }
        if (r.url.path.endsWith('/plan')) {
          return http.Response(
              jsonEncode(plan ?? _plan('premium', 'trial', 'trial')), 200);
        }
        if (r.url.path.endsWith('/plan/apple/verify')) {
          if (verifyStatus != 200) {
            return http.Response(
                jsonEncode({'detail': 'This purchase belongs to another '
                    'Tijori account.'}),
                verifyStatus);
          }
          return http.Response(
              jsonEncode(_plan('premium', 'active', 'apple')), 200);
        }
        return http.Response('{}', 404);
      }),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
    playStore: android ? store : null,
    appStore: android ? null : store,
  )..appleIap = appleIap;
  return (state, store, requests);
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 20));

Future<void> _pumpPlans(WidgetTester tester, AppState state) async {
  tester.view.physicalSize = const Size(412, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await state.loadAccountPlan();
    await state.billing!.start();
  });
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(theme: TijoriTheme.build(), home: const PlansScreen()),
  ));
  await tester.pumpAndSettle();
}

Future<void> _pumpDelete(WidgetTester tester, AppState state) async {
  tester.view.physicalSize = const Size(420, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(state.loadAccountPlan);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
        theme: TijoriTheme.build(), home: const DeleteAccountScreen()),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('start loads Apple prices but never restores by itself', () async {
    final (state, store, _) = _setup();
    expect(state.billing!.isApple, isTrue);
    await state.billing!.start();
    expect(state.billing!.priceFor('premium'), '₹999');
    expect(store.restores, 0, reason: 'Restore can ask for a password');
  });

  test("a purchase carries the account's Apple token and Apple's signed "
      'transaction is checked before it is finished', () async {
    final (state, store, requests) = _setup();
    await state.loadAccountPlan();
    await state.billing!.start();
    await state.buyPlan('premium');
    expect(store.bought.single, ('premium', _appleToken, false));

    store.controller
        .add([_purchase('tijori_premium', PurchaseStatus.purchased)]);
    await _settle();
    final verify = requests
        .where((r) => r.url.path.endsWith('/plan/apple/verify'))
        .single;
    expect(jsonDecode(verify.body), {'signed_transaction': _jws});
    expect(requests.where((r) => r.url.path.endsWith('/plan/play/verify')),
        isEmpty);
    expect(store.completed, ['2000000123']);
    expect(state.accountPlan!.isApple, isTrue);
    expect(state.billing!.message, isNull);
  });

  test('not finished when the server refuses it', () async {
    final (state, store, _) = _setup(verifyStatus: 409);
    await state.billing!.start();
    store.controller
        .add([_purchase('tijori_premium', PurchaseStatus.purchased)]);
    await _settle();
    expect(store.completed, isEmpty);
    expect(state.billing!.message, contains('another Tijori account'));
  });

  test('Ask to Buy waits for approval', () async {
    final (state, store, _) = _setup();
    await state.billing!.start();
    store.controller.add([_purchase('tijori_premium', PurchaseStatus.pending)]);
    await _settle();
    expect(state.billing!.message, contains('Waiting for approval'));
  });

  test('nothing is bought while the server does not sell through Apple',
      () async {
    final (state, store, _) = _setup(appleIap: false);
    await state.loadAccountPlan();
    await state.billing!.start();
    await state.buyPlan('premium');
    expect(store.bought, isEmpty);
    expect(state.sellsThroughApple, isFalse);
  });

  testWidgets('iPhone plans page: Apple price, subscription terms and links',
      (tester) async {
    final opened = <String>[];
    debugOpenAppleTerms = () => opened.add('terms');
    addTearDown(() => debugOpenAppleTerms = null);
    final (state, store, _) = _setup();
    await _pumpPlans(tester, state);

    expect(find.text('Subscribe to Premium — ₹999/year'), findsOneWidget);
    expect(find.byKey(const ValueKey('apple-terms')), findsOneWidget);
    expect(find.textContaining('₹999 a year, charged to your Apple Account'),
        findsOneWidget);
    expect(find.textContaining('shared with your Apple family group'),
        findsOneWidget);

    await tester.tap(find.text('Subscribe to Premium — ₹999/year'));
    await tester.runAsync(_settle);
    expect(store.bought.single.$2, _appleToken);
    // They close Apple's sheet without buying.
    store.controller.add([_purchase('tijori_premium', PurchaseStatus.canceled)]);
    await tester.runAsync(_settle);
    await tester.pump();

    await tester.ensureVisible(find.text('Terms of Use'));
    await tester.tap(find.text('Terms of Use'));
    await tester.pumpAndSettle();
    expect(opened, ['terms']);

    await tester.ensureVisible(find.text('Manage subscription').last);
    await tester.tap(find.text('Manage subscription').last);
    await tester.pumpAndSettle();
    expect(store.manageOpened, 1, reason: "Apple's own page, no dialog");
    expect(find.text('Manage your subscription'), findsNothing);

    await tester.ensureVisible(find.text('Restore purchases'));
    await tester.tap(find.text('Restore purchases'));
    await tester.runAsync(_settle);
    expect(store.restores, 1);
  });

  testWidgets('iPhone with the Apple switch off: no terms, no buying',
      (tester) async {
    final (state, store, _) = _setup(appleIap: false);
    await _pumpPlans(tester, state);
    expect(find.byKey(const ValueKey('apple-terms')), findsNothing);
    await tester.tap(find.text('Subscribe to Premium — ₹999/year'));
    await tester.runAsync(_settle);
    await tester.pumpAndSettle();
    expect(store.bought, isEmpty);
    expect(find.text("Plans can't be bought on iPhone yet."), findsOneWidget);
  });

  testWidgets('Buy tapped before the check after sign-in has answered: asks '
      'the server again and goes on to Apple', (tester) async {
    final (state, store, requests) =
        _setup(appleIap: false, serverAppleIap: true);
    await _pumpPlans(tester, state);
    await tester.tap(find.text('Subscribe to Premium — ₹999/year'));
    await tester.runAsync(_settle);
    await tester.pump();
    expect(requests.where((r) => r.url.path.endsWith('/plan/public')),
        hasLength(1));
    expect(state.appleIap, isTrue);
    expect(find.text("Plans can't be bought on iPhone yet."), findsNothing);
    expect(store.bought.single.$2, _appleToken);
  });

  testWidgets('a plan bought on this iPhone, and a shared one',
      (tester) async {
    var (state, _, _) = _setup(plan: _plan('premium', 'active', 'apple'));
    await _pumpPlans(tester, state);
    expect(find.text('Your plan: Premium · renews 27 Dec 2027'),
        findsOneWidget);
    expect(find.text('Bought on iPhone · App Store'), findsOneWidget);
    expect(find.text('Renews automatically'), findsOneWidget);

    (state, _, _) = _setup(
        plan: _plan('premium', 'active', 'apple', shared: true));
    await _pumpPlans(tester, state);
    expect(find.text('Shared with you · Apple Family Sharing'),
        findsOneWidget);
    expect(find.textContaining('stops being shared with you'), findsOneWidget);
  });

  testWidgets('Android with a plan bought on iPhone: managed by Apple, '
      'no Google Play buying', (tester) async {
    final (state, store, _) =
        _setup(plan: _plan('premium', 'active', 'apple'), android: true);
    await _pumpPlans(tester, state);
    expect(state.planManagedElsewhere, PlanStore.apple);
    expect(find.text('Managed by Apple'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('plan-tile-super_premium')));
    await tester.pumpAndSettle();
    final button = find.widgetWithText(
        FilledButton, 'Change your plan on your iPhone');
    expect(button, findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await state.buyPlan('super_premium');
    expect(store.bought, isEmpty);

    await tester.ensureVisible(find.text('Manage subscription').last);
    await tester.tap(find.text('Manage subscription').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Your plan was bought on iPhone, through the '
        'App Store'), findsOneWidget);
  });

  testWidgets('iPhone with a plan bought in the Android app: managed by '
      'Google Play', (tester) async {
    final (state, store, _) = _setup(plan: _plan('premium', 'active', 'play'));
    await _pumpPlans(tester, state);
    expect(state.planManagedElsewhere, PlanStore.play);
    expect(find.text('Managed by Google Play'), findsOneWidget);
    await state.buyPlan('super_premium');
    expect(store.bought, isEmpty);
  });

  group('delete account', () {
    testWidgets('renewing Apple plan on iPhone: cancel first, with a button '
        "to Apple's Subscriptions page", (tester) async {
      final (state, store, _) =
          _setup(plan: _plan('premium', 'active', 'apple'));
      await _pumpDelete(tester, state);
      expect(find.text('Cancel your App Store subscription first'),
          findsOneWidget);
      expect(find.textContaining('Subscriptions → Tijori.ai → Cancel'),
          findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('open-apple-subscriptions')));
      await tester.pumpAndSettle();
      expect(store.manageOpened, 1);
      expect(find.text('Delete my account'), findsOneWidget);
      // Never says "we cancel it for you".
      expect(find.text('Your Google Play subscription will be cancelled'),
          findsNothing);
    });

    testWidgets('renewing Apple plan on Android: the steps, no button',
        (tester) async {
      final (state, _, _) = _setup(
          plan: _plan('premium', 'active', 'apple'), android: true);
      await _pumpDelete(tester, state);
      expect(find.text('Cancel your App Store subscription first'),
          findsOneWidget);
      expect(find.byKey(const ValueKey('open-apple-subscriptions')),
          findsNothing);
    });

    testWidgets('cancelled Apple plan: the refund note', (tester) async {
      final (state, _, _) = _setup(
          plan: _plan('premium', 'active', 'apple', renewing: false));
      await _pumpDelete(tester, state);
      expect(find.text('Cancel your App Store subscription first'),
          findsNothing);
      expect(find.textContaining("Refunds follow Apple's policy"),
          findsOneWidget);
    });

    testWidgets('a shared plan: the buyer is not affected', (tester) async {
      final (state, _, _) = _setup(
          plan: _plan('premium', 'active', 'apple', shared: true));
      await _pumpDelete(tester, state);
      expect(find.textContaining('shared with you through Apple Family '
          'Sharing'), findsOneWidget);
      expect(find.text('Cancel your App Store subscription first'),
          findsNothing);
    });

    testWidgets('no Apple plan: no Apple note', (tester) async {
      final (state, _, _) = _setup();
      await _pumpDelete(tester, state);
      expect(find.byKey(const ValueKey('apple-plan-note')), findsNothing);
    });
  });

  test('the plan knows where it was bought', () {
    final apple = PlanStatus.fromJson(
        _plan('premium', 'active', 'apple', shared: true));
    expect(apple.isApple && apple.isAppleShare && apple.isStorePlan, isTrue);
    expect(apple.appleAccountToken, _appleToken);
    final trial = PlanStatus.fromJson(_plan('premium', 'trial', 'trial'));
    expect(trial.isStorePlan, isFalse);
  });
}
