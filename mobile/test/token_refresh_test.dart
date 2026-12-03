// The sign-in pass lasts 2 hours; the app renews it with the 30-day renewal
// pass and repeats the request, so a long-open app keeps working.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/state/app_state.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

const _expired = {'detail': 'invalid token'};

/// A server where only `valid` opens /records; /auth/token/refresh answers
/// with [renew].
class _Server {
  _Server({this.renew});

  static const valid = 'new-access';
  http.Response Function(Map body)? renew;
  int renewals = 0;
  final renewBodies = <Map>[];
  final paths = <String>[];
  Completer<void>? holdRenewal;

  Future<http.Response> handle(http.Request r) async {
    paths.add(r.url.path);
    if (r.url.path.endsWith('/auth/token/refresh')) {
      renewals++;
      final body = jsonDecode(r.body) as Map;
      renewBodies.add(body);
      // A renewal never carries the old sign-in pass.
      expect(r.headers['Authorization'], isNull);
      await holdRenewal?.future;
      return (renew ??
          (_) => _json({
                'access_token': valid,
                'refresh_token': 'new-refresh',
              }))(body);
    }
    if (r.headers['Authorization'] == 'Bearer $valid') {
      return _json({'ok': true, 'path': r.url.path});
    }
    return _json(_expired, 401);
  }
}

ApiClient _client(_Server s) {
  final api = ApiClient(baseUrl: 'http://test', client: MockClient(s.handle))
    ..setToken('old-access')
    ..setRefreshToken('old-refresh');
  return api;
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('an expired pass is renewed and the request goes through', () async {
    final s = _Server();
    final api = _client(s);
    final saved = <String>[];
    api.onTokensRenewed = (a, r) async => saved.addAll([a, r]);

    final res = await api.post('/records', {'title': 'x'});

    expect(res['ok'], isTrue);
    expect(s.renewals, 1);
    expect(s.renewBodies.single['refresh_token'], 'old-refresh');
    expect(saved, ['new-access', 'new-refresh']);
    // Later requests use the new pass straight away.
    await api.get('/families');
    expect(s.renewals, 1);
  });

  test('renewing ahead keeps an open app signed in; refused signs out',
      () async {
    final s = _Server();
    final api = _client(s);
    final saved = <String>[];
    api.onTokensRenewed = (a, r) async => saved.addAll([a, r]);
    expect(await api.renewNow(), isTrue);
    expect(s.renewBodies.single['refresh_token'], 'old-refresh');
    expect(saved, ['new-access', 'new-refresh']);
    expect(await api.renewNow(), isTrue);
    expect(s.renewBodies.last['refresh_token'], 'new-refresh');

    // 15 minutes without contact: the server refuses.
    var expired = 0;
    s.renew = (_) => _json({'detail': 'invalid token'}, 401);
    api.onSessionExpired = () => expired++;
    expect(await api.renewNow(), isFalse);
    expect(expired, 1);

    // Signed out: nothing to renew.
    api.setToken(null);
    expect(await api.renewNow(), isFalse);
    expect(s.renewals, 3);
  });

  test('several requests failing at once share one renewal', () async {
    final s = _Server()..holdRenewal = Completer<void>();
    final api = _client(s);

    final all = Future.wait([
      api.get('/a'),
      api.get('/b'),
      api.post('/c'),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    s.holdRenewal!.complete();
    final res = await all;

    expect(res.every((r) => r['ok'] == true), isTrue);
    expect(s.renewals, 1);
  });

  test('a refused renewal signs out once and is not tried again', () async {
    final s = _Server(renew: (_) => _json(_expired, 401));
    final api = _client(s);
    var expired = 0;
    api.onSessionExpired = () => expired++;

    await expectLater(api.get('/records'), throwsA(isA<ApiException>()));
    await expectLater(api.get('/records'), throwsA(isA<ApiException>()));

    expect(expired, 1);
    expect(s.renewals, 1);
  });

  test('server trouble while renewing does not sign out', () async {
    final s = _Server(renew: (_) => http.Response('busy', 503));
    final api = _client(s);
    var expired = 0;
    api.onSessionExpired = () => expired++;

    await expectLater(api.get('/records'), throwsA(isA<ApiException>()));
    expect(expired, 0);
    // The renewal pass is kept, so the next request tries again.
    s.renew = null;
    expect((await api.get('/records'))['ok'], isTrue);
    expect(s.renewals, 2);
  });

  test('device removed and password changed keep their own handling',
      () async {
    for (final detail in [
      'This device was removed from your account.',
      'Your password was changed. Please sign in again.',
    ]) {
      final s = _Server(renew: (_) => _json({'detail': detail}, 401));
      final api = _client(s);
      var expired = 0, removed = 0, changed = 0;
      api.onSessionExpired = () => expired++;
      api.onDeviceRemoved = () => removed++;
      api.onPasswordChanged = () => changed++;

      await expectLater(api.get('/records'), throwsA(isA<ApiException>()));

      expect(expired, 0, reason: detail);
      expect(removed + changed, 1, reason: detail);
    }
  });

  test('other refusals are not retried', () async {
    final s = _Server();
    final api = ApiClient(
      baseUrl: 'http://test',
      client: MockClient((r) async {
        s.paths.add(r.url.path);
        if (r.url.path.endsWith('/auth/token/refresh')) s.renewals++;
        return _json({'detail': 'not allowed'}, 403);
      }),
    )
      ..setToken('old-access')
      ..setRefreshToken('old-refresh');

    await expectLater(api.get('/records'), throwsA(isA<ApiException>()));
    expect(s.renewals, 0);
    expect(s.paths, ['/api/v1/records']);
  });

  test('nothing is renewed when signed out', () async {
    final s = _Server();
    final api = _client(s)..setToken(null);

    await expectLater(api.get('/records'), throwsA(isA<ApiException>()));
    expect(s.renewals, 0);
  });

  test('a renewal finishing after sign-out does not sign back in', () async {
    final s = _Server()..holdRenewal = Completer<void>();
    final api = _client(s);
    var saved = 0;
    api.onTokensRenewed = (_, __) async => saved++;

    final pending = api.get('/records');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    api.setToken(null); // signed out meanwhile
    s.holdRenewal!.complete();

    await expectLater(pending, throwsA(isA<ApiException>()));
    expect(saved, 0);
    // Still signed out: the next request carries no pass.
    await expectLater(api.get('/records'), throwsA(isA<ApiException>()));
    expect(s.renewals, 1);
  });

  test('the app signs out cleanly and keeps this device\'s keys', () async {
    final store = SecureStore(MemorySecureStorage());
    store.scopeToUser('u1');
    await store.saveDeviceId('dev-1');
    await store.saveDeviceWrappedUrk('wrapped', 'nonce');
    await store.saveTokens('old-access', 'old-refresh');

    final s = _Server(renew: (_) => _json(_expired, 401));
    final api = _client(s);
    final state = AppState(api: api, crypto: CryptoService(), store: store)
      ..authenticated = true
      ..userId = 'u1';

    await expectLater(api.get('/records'), throwsA(isA<ApiException>()));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(state.authenticated, isFalse);
    expect(state.sessionExpired, isTrue);
    expect(await store.readAccess(), isNull);
    expect(await store.readRefresh(), isNull);
    // No backup code needed: the keys are still here.
    store.scopeToUser('u1');
    expect(await store.readDeviceId(), 'dev-1');
    expect(await store.readDeviceWrappedUrk(), isNotNull);
  });

  test('renewed passes are saved on the device', () async {
    final store = SecureStore(MemorySecureStorage());
    final s = _Server();
    final api = _client(s);
    AppState(api: api, crypto: CryptoService(), store: store).authenticated =
        true;

    await api.get('/records');

    expect(await store.readAccess(), 'new-access');
    expect(await store.readRefresh(), 'new-refresh');
  });
}
