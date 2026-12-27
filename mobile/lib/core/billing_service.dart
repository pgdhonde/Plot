import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';

import 'api_client.dart';

/// Which store sells plans in this app: Google Play on Android, the App
/// Store on iPhone (ADR-018 phase 5).
enum PlanStore { play, apple }

/// Google Play subscription ids, by plan (ADR-018 phase 2). They must match
/// Play Console and backend/app/services/google_play.py.
const playProductIds = {
  'base': 'tijori_base',
  'premium': 'tijori_premium',
  'super_premium': 'tijori_super_premium',
};

const _planOrder = ['free', 'base', 'premium', 'super_premium'];

/// One plan as Google Play sells it.
class PlayProduct {
  const PlayProduct({
    required this.planId,
    required this.price,
    required this.details,
  });

  final String planId;

  /// Google's price for this person's country, e.g. "₹999.00".
  final String price;
  final ProductDetails details;
}

/// The part of the store the app uses, so tests can use a fake. Google Play
/// and the App Store both fit it (the name is from phase 2).
abstract class PlayStoreGateway {
  Stream<List<PurchaseDetails>> get purchaseStream;
  Future<bool> isAvailable();
  Future<List<PlayProduct>> loadProducts();
  Future<void> buy(
    PlayProduct product, {
    required String accountId,
    PurchaseDetails? replacing,
    required bool upgrade,
  });
  Future<void> restore();
  Future<void> complete(PurchaseDetails purchase);

  /// Purchase tokens of this Google account's Tijori subscriptions, to
  /// cancel them when the account is deleted (ADR-018 decision 11).
  Future<List<String>> subscriptionTokens();
}

/// The real Google Play (Android only).
class GooglePlayGateway implements PlayStoreGateway {
  final InAppPurchase _iap = InAppPurchase.instance;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => _iap.purchaseStream;

  @override
  Future<bool> isAvailable() => _iap.isAvailable();

  @override
  Future<List<PlayProduct>> loadProducts() async {
    final res = await _iap.queryProductDetails(playProductIds.values.toSet());
    final out = <PlayProduct>[];
    for (final p in res.productDetails.whereType<GooglePlayProductDetails>()) {
      // The yearly base plan, not a special offer.
      final index = p.subscriptionIndex;
      final offers = p.productDetails.subscriptionOfferDetails;
      if (index == null || offers == null || offers[index].offerId != null) {
        continue;
      }
      final planId = playProductIds.entries
          .firstWhere((e) => e.value == p.id,
              orElse: () => const MapEntry('', ''))
          .key;
      if (planId.isEmpty) continue;
      out.add(PlayProduct(planId: planId, price: p.price, details: p));
    }
    return out;
  }

  @override
  Future<void> buy(
    PlayProduct product, {
    required String accountId,
    PurchaseDetails? replacing,
    required bool upgrade,
  }) async {
    final details = product.details;
    await _iap.buyNonConsumable(
      purchaseParam: GooglePlayPurchaseParam(
        productDetails: details,
        // Google returns it with the purchase, so the server can check the
        // purchase belongs to this Tijori account.
        applicationUserName: accountId,
        offerToken:
            details is GooglePlayProductDetails ? details.offerToken : null,
        changeSubscriptionParam: replacing is GooglePlayPurchaseDetails
            ? ChangeSubscriptionParam(
                oldPurchaseDetails: replacing,
                // Upgrades start now and charge the difference; downgrades
                // start at the next renewal.
                replacementMode: upgrade
                    ? ReplacementMode.chargeProratedPrice
                    : ReplacementMode.deferred,
              )
            : null,
      ),
    );
  }

  @override
  Future<void> restore() => _iap.restorePurchases();

  @override
  Future<void> complete(PurchaseDetails purchase) =>
      _iap.completePurchase(purchase);

  @override
  Future<List<String>> subscriptionTokens() async {
    final res = await _iap
        .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>()
        .queryPastPurchases();
    if (res.error != null) throw StateError('Google Play query failed');
    final ours = playProductIds.values.toSet();
    return [
      for (final p in res.pastPurchases)
        if (ours.contains(p.productID))
          p.verificationData.serverVerificationData,
    ];
  }
}

/// A store that can show its own subscription settings (the App Store).
abstract class ManagesSubscriptions {
  Future<void> showManageSubscriptions();
}

/// The real App Store (iPhone), through StoreKit 2: each purchase comes
/// with Apple's signed transaction, which the server verifies.
class AppleAppStoreGateway implements PlayStoreGateway, ManagesSubscriptions {
  final InAppPurchase _iap = InAppPurchase.instance;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => _iap.purchaseStream;

  @override
  Future<bool> isAvailable() => _iap.isAvailable();

  @override
  Future<List<PlayProduct>> loadProducts() async {
    final res = await _iap.queryProductDetails(playProductIds.values.toSet());
    return [
      for (final p in res.productDetails)
        for (final e in playProductIds.entries)
          if (e.value == p.id) PlayProduct(planId: e.key, price: p.price, details: p),
    ];
  }

  @override
  Future<void> buy(
    PlayProduct product, {
    required String accountId,
    PurchaseDetails? replacing,
    required bool upgrade,
  }) async {
    // [accountId] is the server's appAccountToken (a UUID): Apple returns it
    // in the signed transaction, so the purchase counts only for this
    // account. Apple moves between plans in the same subscription group by
    // itself, so nothing is "replaced" here.
    await _iap.buyNonConsumable(
      purchaseParam: PurchaseParam(
        productDetails: product.details,
        applicationUserName: accountId,
      ),
    );
  }

  @override
  Future<void> restore() => _iap.restorePurchases();

  @override
  Future<void> complete(PurchaseDetails purchase) =>
      _iap.completePurchase(purchase);

  /// Tijori can't cancel App Store subscriptions: nothing to send.
  @override
  Future<List<String>> subscriptionTokens() async => const [];

  @override
  Future<void> showManageSubscriptions() => _iap
      .getPlatformAddition<InAppPurchaseStoreKitPlatformAddition>()
      .showManageSubscriptions();
}

/// Buying and restoring plans through Google Play or the App Store. Every
/// purchase is sent to the server, which checks it with Google or Apple
/// before the plan changes; only then is it completed here.
class BillingService extends ChangeNotifier {
  BillingService({
    required this.api,
    required this.gateway,
    required this.onPlan,
    this.store = PlanStore.play,
  });

  final ApiClient api;
  final PlayStoreGateway gateway;
  final PlanStore store;

  bool get isApple => store == PlanStore.apple;

  String get _storeName => isApple ? 'the App Store' : 'Google Play';
  String get _confirmer => isApple ? 'Apple' : 'Google Play';

  /// Called with the server's /plan answer after a purchase is checked.
  final void Function(Map<String, dynamic> plan) onPlan;

  StreamSubscription<List<PurchaseDetails>>? _sub;
  bool available = false;
  bool busy = false;

  /// The last thing worth telling the person (a problem, or "waiting").
  String? message;
  Map<String, PlayProduct> products = {};

  /// The person's current Play subscriptions, by product id (for upgrades).
  final Map<String, PurchaseDetails> _owned = {};

  bool _started = false;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _sub = gateway.purchaseStream.listen(_onPurchases, onError: (Object _) {
      _say("$_confirmer isn't responding. Try again.");
    });
    try {
      available = await gateway.isAvailable();
      if (available) {
        products = {for (final p in await gateway.loadProducts()) p.planId: p};
        // Sends any subscription bought earlier (or on another phone) to
        // the server again, e.g. after a reinstall or a missed renewal.
        // Not on iPhone: Apple's restore can ask for the Apple Account
        // password, so it runs only from "Restore purchases"; renewals and
        // unfinished purchases arrive by themselves.
        if (!isApple) await gateway.restore();
      }
    } catch (_) {
      available = false;
    }
    notifyListeners();
  }

  String? priceFor(String planId) => products[planId]?.price;

  /// Starts the store's purchase for [planId]. [currentPlanId] is the plan
  /// they have now, to choose upgrade or downgrade (Google Play only).
  Future<void> buy(String planId,
      {required String accountId, String? currentPlanId}) async {
    final product = products[planId];
    if (!available || product == null) {
      _say(isApple
          ? "Plans can't be bought right now. Check you're signed in with "
              'your Apple Account and try again.'
          : "Plans can't be bought right now. Check you're signed in to "
              'Google Play and try again.');
      return;
    }
    final replacing =
        isApple || _owned.values.isEmpty ? null : _owned.values.first;
    final upgrade = _planOrder.indexOf(planId) >
        _planOrder.indexOf(currentPlanId ?? 'free');
    busy = true;
    message = null;
    notifyListeners();
    try {
      await gateway.buy(product,
          accountId: accountId, replacing: replacing, upgrade: upgrade);
    } catch (_) {
      busy = false;
      _say("Couldn't open $_storeName. Try again.");
    }
  }

  Future<void> restore() async {
    busy = true;
    message = null;
    notifyListeners();
    try {
      await gateway.restore();
    } catch (_) {
      _say("Couldn't check your purchases with $_storeName.");
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Opens the App Store's own subscription settings. False where the
  /// store has none (Google Play: the app explains the steps instead).
  Future<bool> openManageSubscriptions() async {
    final Object g = gateway;
    if (g is! ManagesSubscriptions) return false;
    try {
      await g.showManageSubscriptions();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _onPurchases(List<PurchaseDetails> purchases) async {
    for (final p in purchases) {
      switch (p.status) {
        case PurchaseStatus.pending:
          _say(isApple
              ? 'Waiting for approval. Your plan starts as soon as Apple '
                  'confirms it.'
              : 'Waiting for your payment to go through. Your plan starts '
                  'as soon as Google Play confirms it.');
        case PurchaseStatus.canceled:
          busy = false;
          _say(null);
        case PurchaseStatus.error:
          busy = false;
          _say("The purchase didn't go through. You haven't been charged.");
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          await _check(p);
      }
    }
  }

  Future<void> _check(PurchaseDetails p) async {
    if (isApple && p.status == PurchaseStatus.purchased) {
      _say('Checking your purchase with Apple… Your plan starts as soon as '
          'Apple confirms it.');
    }
    try {
      final res = await (isApple
          ? api.post('/plan/apple/verify', {
              // Apple's signed transaction (StoreKit 2's JWS).
              'signed_transaction': p.verificationData.serverVerificationData,
            })
          : api.post('/plan/play/verify', {
              'product_id': p.productID,
              'purchase_token': p.verificationData.serverVerificationData,
            })) as Map<String, dynamic>;
      _owned
        ..clear()
        ..[p.productID] = p;
      if (p.pendingCompletePurchase) await gateway.complete(p);
      busy = false;
      message = null;
      onPlan(res);
      notifyListeners();
    } on ApiException catch (e) {
      busy = false;
      // Bought on this Google account for another Tijori account: nothing
      // to say when it only came back with "restore".
      if (e.statusCode == 409 && p.status == PurchaseStatus.restored) return;
      // Not completed: Google keeps offering it until it's checked (or
      // refunds it after 3 days if it never is).
      _say(e.statusCode == 409
          ? e.message
          : "Your payment went through, but we couldn't confirm it yet. "
              "We'll try again automatically.");
    } catch (_) {
      busy = false;
      _say("Your payment went through, but we couldn't confirm it yet. "
          "We'll try again automatically.");
    }
  }

  /// Tokens to cancel at account deletion; empty if Google Play can't say
  /// (the warning on the delete screen still applies).
  Future<List<String>> tokensForDeletion() async {
    try {
      final tokens = await gateway
          .subscriptionTokens()
          .timeout(const Duration(seconds: 10));
      return tokens.take(5).toList();
    } catch (_) {
      return const [];
    }
  }

  void _say(String? text) {
    message = text;
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
