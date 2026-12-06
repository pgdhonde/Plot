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
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/plan_models.dart';
import 'package:tijori/screens/plans_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

class FakeStore implements PlayStoreGateway {
  final controller = StreamController<List<PurchaseDetails>>.broadcast();
  final bought = <(String, String, bool, bool)>[];
  final completed = <String>[];
  int restores = 0;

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
      required bool upgrade}) async {
    bought.add((product.planId, accountId, replacing != null, upgrade));
  }

  @override
  Future<void> restore() async => restores++;

  @override
  Future<void> complete(PurchaseDetails purchase) async =>
      completed.add(purchase.purchaseID ?? '');

  List<String> tokens = [];

  @override
  Future<List<String>> subscriptionTokens() async => tokens;
}

PurchaseDetails _purchase(String product, PurchaseStatus status,
        {String token = 'tok-123456789'}) =>
    PurchaseDetails(
      purchaseID: 'GPA.$token',
      productID: product,
      verificationData: PurchaseVerificationData(
        localVerificationData: '',
        serverVerificationData: token,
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
      'ends_at': '2027-12-03T00:00:00+00:00',
      'usage': {'storage_bytes': 0},
      'play_account_id': 'acct-hash',
      'play_product_id': source == 'play' ? playProductIds[plan] : null,
      'auto_renewing': source == 'play' ? true : null,
    };

/// An AppState whose server answers /plan and /plan/play/verify.
(AppState, FakeStore, List<http.Request>) _setup(
    {int verifyStatus = 200, String verifyDetail = ''}) {
  final store = FakeStore();
  final requests = <http.Request>[];
  final state = AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        requests.add(r);
        if (r.url.path.endsWith('/plan')) {
          return http.Response(
              jsonEncode(_plan('premium', 'trial', 'trial')), 200);
        }
        if (r.url.path.endsWith('/plan/play/verify')) {
          if (verifyStatus != 200) {
            return http.Response(
                jsonEncode({'detail': verifyDetail}), verifyStatus);
          }
          final product = (jsonDecode(r.body) as Map)['product_id'];
          final plan = playProductIds.entries
              .firstWhere((e) => e.value == product)
              .key;
          return http.Response(jsonEncode(_plan(plan, 'active', 'play')), 200);
        }
        return http.Response('{}', 404);
      }),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
    playStore: store,
  );
  return (state, store, requests);
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('start loads Google prices and re-checks earlier purchases', () async {
    final (state, store, _) = _setup();
    await state.billing!.start();
    expect(state.billing!.priceFor('premium'), '₹999.00');
    expect(state.billing!.priceFor('super_premium'), isNull);
    expect(store.restores, 1);
  });

  test('a purchase is checked by the server before it is completed', () async {
    final (state, store, requests) = _setup();
    await state.billing!.start();
    await state.buyPlan('premium');
    expect(store.bought.single, ('premium', 'acct-hash', false, true));

    store.controller.add([_purchase('tijori_premium', PurchaseStatus.purchased)]);
    await _settle();
    final verify =
        requests.where((r) => r.url.path.endsWith('/plan/play/verify')).single;
    expect(jsonDecode(verify.body), {
      'product_id': 'tijori_premium',
      'purchase_token': 'tok-123456789',
    });
    expect(store.completed, ['GPA.tok-123456789']);
    expect(state.accountPlan!.planId, 'premium');
    expect(state.accountPlan!.isPlay, isTrue);
    expect(state.billing!.message, isNull);
  });

  test('an upgrade replaces the current subscription', () async {
    final (state, store, _) = _setup();
    await state.billing!.start();
    store.controller.add([_purchase('tijori_base', PurchaseStatus.purchased)]);
    await _settle();
    expect(state.accountPlan!.planId, 'base');
    await state.buyPlan('premium');
    expect(store.bought.last, ('premium', 'acct-hash', true, true));
  });

  test('not completed when the server can\'t confirm it', () async {
    final (state, store, _) = _setup(verifyStatus: 503, verifyDetail: 'down');
    await state.billing!.start();
    store.controller.add([_purchase('tijori_premium', PurchaseStatus.purchased)]);
    await _settle();
    expect(store.completed, isEmpty);
    expect(state.billing!.message, contains("couldn't confirm it yet"));
  });

  test("another account's purchase: said when bought, quiet when restored",
      () async {
    const detail = 'This purchase belongs to another Tijori account.';
    final (state, store, _) = _setup(verifyStatus: 409, verifyDetail: detail);
    await state.billing!.start();
    store.controller.add([_purchase('tijori_premium', PurchaseStatus.restored)]);
    await _settle();
    expect(state.billing!.message, isNull);
    store.controller.add([_purchase('tijori_premium', PurchaseStatus.purchased)]);
    await _settle();
    expect(state.billing!.message, detail);
    expect(store.completed, isEmpty);
  });

  test('pending and failed payments are explained', () async {
    final (state, store, _) = _setup();
    await state.billing!.start();
    store.controller.add([_purchase('tijori_premium', PurchaseStatus.pending)]);
    await _settle();
    expect(state.billing!.message, contains('Waiting for your payment'));
    store.controller.add([_purchase('tijori_premium', PurchaseStatus.error)]);
    await _settle();
    expect(state.billing!.message, contains("haven't been charged"));
  });

  testWidgets('plans page: Google price on the button, buying, restore',
      (tester) async {
    tester.view.physicalSize = const Size(412, 1900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (state, store, _) = _setup();
    await tester.runAsync(() async {
      await state.loadAccountPlan();
      await state.billing!.start();
    });
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(theme: TijoriTheme.build(), home: const PlansScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Start with Premium — ₹999.00'), findsOneWidget);
    await tester.tap(find.text('Start with Premium — ₹999.00'));
    await tester.runAsync(_settle);
    expect(store.bought.single.$1, 'premium');

    await tester.ensureVisible(find.text('Restore purchases'));
    await tester.tap(find.text('Restore purchases'));
    await tester.runAsync(_settle);
    expect(store.restores, 2);

    await tester.tap(find.text('Manage subscription'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Payments & subscriptions'), findsOneWidget);
    expect(planById('premium').priceInr, 999);
  });
}
