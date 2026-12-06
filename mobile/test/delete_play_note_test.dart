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
import 'package:tijori/screens/delete_account_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

/// Deleting the account with a Google Play subscription (ADR-018 decision
/// 11): the warning, and cancelling it first.

const _token = 'tok-delete-aaaaaaaa';

Map<String, dynamic> _plan(String source, {bool? renewing}) => {
      'enforced': true,
      'plan': 'premium',
      'state': 'active',
      'source': source,
      'ends_at': '2027-12-01T00:00:00+00:00',
      'auto_renewing': renewing,
      'usage': {'storage_bytes': 0},
    };

class _Play implements PlayStoreGateway {
  @override
  Stream<List<PurchaseDetails>> get purchaseStream => const Stream.empty();
  @override
  Future<bool> isAvailable() async => true;
  @override
  Future<List<PlayProduct>> loadProducts() async => const [];
  @override
  Future<void> buy(PlayProduct product,
      {required String accountId,
      PurchaseDetails? replacing,
      required bool upgrade}) async {}
  @override
  Future<void> restore() async {}
  @override
  Future<void> complete(PurchaseDetails purchase) async {}
  @override
  Future<List<String>> subscriptionTokens() async => const [_token];
}

/// Delete requests the server received, and its answers in order.
class _Server {
  _Server(this.answers, {this.cancelOn = false});
  final List<http.Response> answers;
  final bool cancelOn;
  final bodies = <Map<String, dynamic>>[];

  ApiClient api() => ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          if (r.url.path.endsWith('/plan/public')) {
            return http.Response(
                jsonEncode({'enforced': true, 'play_cancel_on_delete': cancelOn}),
                200);
          }
          if (r.url.path.endsWith('/me/delete-account')) {
            bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
            return answers.removeAt(0);
          }
          return http.Response('{}', 200);
        }),
      );
}

http.Response _couldntCancel() => http.Response(
    jsonEncode({'detail': "We couldn't cancel your Google Play subscription."}),
    409);

http.Response _failed() =>
    http.Response(jsonEncode({'detail': 'Incorrect password.'}), 403);

Future<void> _pump(WidgetTester tester, Map<String, dynamic>? plan,
    {_Server? server, bool play = false}) async {
  final state = AppState(
    api: server?.api() ?? ApiClient(baseUrl: 'http://test'),
    crypto: CryptoService(),
    store: SecureStore(),
    playStore: play ? _Play() : null,
  )..accountPlan = plan == null ? null : PlanStatus.fromJson(plan);
  tester.view.physicalSize = const Size(420, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
        theme: TijoriTheme.build(), home: const DeleteAccountScreen()),
  ));
  await tester.pump();
}

Future<void> _confirmDelete(WidgetTester tester) async {
  await tester.enterText(
      find.widgetWithText(TextField, 'Your password'), 'password123');
  await tester.enterText(
      find.widgetWithText(TextField, 'Type DELETE to confirm'), 'DELETE');
  await tester.pump();
  await tester.tap(find.text('Delete my account'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('a renewing Play plan: cancel it first', (tester) async {
    await _pump(tester, _plan('play', renewing: true));
    expect(find.text('Cancel your Google Play subscription first'),
        findsOneWidget);
    expect(find.textContaining('keep charging you'), findsOneWidget);
    // It only warns: deleting is still possible.
    expect(find.text('Delete my account'), findsOneWidget);
  });

  testWidgets('unknown renewal still warns', (tester) async {
    await _pump(tester, _plan('play'));
    expect(find.text('Cancel your Google Play subscription first'),
        findsOneWidget);
  });

  testWidgets('a Play plan that will not renew: the refund note',
      (tester) async {
    await _pump(tester, _plan('play', renewing: false));
    expect(find.text('Cancel your Google Play subscription first'),
        findsNothing);
    expect(find.textContaining("doesn't give a refund"), findsOneWidget);
  });

  testWidgets('no Play plan: no note', (tester) async {
    await _pump(tester, _plan('trial'));
    expect(find.byKey(const ValueKey('play-plan-note')), findsNothing);
    await _pump(tester, null);
    expect(find.byKey(const ValueKey('play-plan-note')), findsNothing);
  });

  testWidgets('auto-cancel on, in the Android app: says we cancel it',
      (tester) async {
    await _pump(tester, _plan('play', renewing: true),
        server: _Server([], cancelOn: true), play: true);
    await tester.pumpAndSettle();
    expect(find.text('Your Google Play subscription will be cancelled'),
        findsOneWidget);
    expect(find.textContaining("won't be charged again"), findsOneWidget);
    expect(find.textContaining("doesn't give a refund"), findsOneWidget);
    expect(find.text('Cancel your Google Play subscription first'),
        findsNothing);
  });

  testWidgets('auto-cancel off, or no Google Play here: the warning stays',
      (tester) async {
    // Switched off on the server.
    await _pump(tester, _plan('play', renewing: true),
        server: _Server([]), play: true);
    await tester.pumpAndSettle();
    expect(find.text('Cancel your Google Play subscription first'),
        findsOneWidget);
    // On but this app can't read the purchase (the web): can't cancel.
    await _pump(tester, _plan('play', renewing: true),
        server: _Server([], cancelOn: true));
    await tester.pumpAndSettle();
    expect(find.text('Cancel your Google Play subscription first'),
        findsOneWidget);
    expect(find.text('Your Google Play subscription will be cancelled'),
        findsNothing);
  });

  testWidgets('auto-cancel on, plan that will not renew: the refund note',
      (tester) async {
    await _pump(tester, _plan('play', renewing: false),
        server: _Server([], cancelOn: true), play: true);
    await tester.pumpAndSettle();
    expect(find.text('Your Google Play subscription will be cancelled'),
        findsNothing);
    expect(find.textContaining("Refunds follow Google Play's policy"),
        findsOneWidget);
  });

  testWidgets('the phone sends its Play tokens so the server cancels first',
      (tester) async {
    final server = _Server([_failed()]);
    await _pump(tester, _plan('play', renewing: true),
        server: server, play: true);
    await _confirmDelete(tester);
    expect(server.bodies.single['play_tokens'], [_token]);
    expect(server.bodies.single.containsKey('skip_play_cancel'), isFalse);
  });

  testWidgets("couldn't cancel: Delete anyway sends no tokens",
      (tester) async {
    final server = _Server([_couldntCancel(), _failed()]);
    await _pump(tester, _plan('play', renewing: true),
        server: server, play: true);
    await _confirmDelete(tester);
    expect(find.byKey(const ValueKey('play-cancel-failed')), findsOneWidget);
    expect(find.textContaining('Nothing has been deleted'), findsOneWidget);
    await tester.tap(find.text('Delete anyway'));
    await tester.pumpAndSettle();
    expect(server.bodies, hasLength(2));
    expect(server.bodies.last['skip_play_cancel'], isTrue);
    expect(server.bodies.last.containsKey('play_tokens'), isFalse);
  });

  testWidgets("couldn't cancel: Try again and Cancel it myself",
      (tester) async {
    final server = _Server([_couldntCancel(), _couldntCancel()]);
    await _pump(tester, _plan('play', renewing: true),
        server: server, play: true);
    await _confirmDelete(tester);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(server.bodies, hasLength(2));
    expect(server.bodies.last['play_tokens'], [_token]);
    // Failed again: this time they cancel it in Google Play themselves.
    await tester.tap(find.text('Cancel it myself'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Payments & subscriptions'), findsWidgets);
    expect(server.bodies, hasLength(2), reason: 'nothing more sent');
  });

  testWidgets('no Play plan, or one that will not renew: no tokens sent',
      (tester) async {
    for (final plan in [_plan('trial'), _plan('play', renewing: false)]) {
      final server = _Server([_failed()]);
      await _pump(tester, plan, server: server, play: true);
      await _confirmDelete(tester);
      expect(server.bodies.single.containsKey('play_tokens'), isFalse);
    }
  });
}
