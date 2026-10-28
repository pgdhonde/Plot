// ADR-007 Part 1 through the app's real code: sign-ins tied to this device,
// and a device the user removed elsewhere deletes its keys and signs out.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/state/app_state.dart';

import 'fake_tijori_server.dart';

const _password = 'Correct-Horse-Battery-42';

AppState _app(FakeTijoriServer server) => AppState(
      api: ApiClient(baseUrl: 'http://test', client: server.client),
      crypto: CryptoService(),
      store: SecureStore(),
    );

Future<AppState> _signUp(FakeTijoriServer server) async {
  final app = _app(server);
  var session = await app.startSignup(
    displayName: 'Pournima',
    email: 'p@example.com',
    mobile: '+919800000000',
    password: _password,
  );
  session = await app.verifySignupCode(session, 'email', '123456');
  session = await app.verifySignupCode(session, 'mobile', '654321');
  await app.completeSignup(session);
  return app;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('after setup the app signs in as this device', () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final app = await _signUp(server);
    final setup = server.requests.indexWhere((r) => r.path == '/crypto/setup');
    final after = server.requests.skip(setup + 1).toList();
    expect(after, isNotEmpty);
    expect(after.every((r) =>
            r.headers['Authorization'] ==
            'Bearer ${FakeTijoriServer.deviceToken}'),
        isTrue);
    expect(await app.store.readAccess(), FakeTijoriServer.deviceToken);

    // Signing in again on this device names it.
    await app.logout();
    final again = _app(server);
    await again.login(email: 'P@Example.com', password: _password);
    final login = server.requests.lastWhere((r) => r.path == '/auth/login');
    expect(jsonDecode(login.body)['device_id'], 'd1');
    expect(again.cryptoRecoveryRequired, isFalse);
  });

  test('a device removed elsewhere deletes its keys and signs out',
      () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final app = await _signUp(server);
    expect(await app.store.readDeviceWrappedUrk(), isNotNull);

    server.deviceRemoved = true;
    await expectLater(app.loadDevices(), throwsA(isA<ApiException>()));
    await pumpEventQueue();

    expect(app.authenticated, isFalse);
    expect(app.deviceWasRemoved, isTrue);
    expect(app.debugKeysInMemory, isFalse);
    // Its keys are gone from this device.
    app.store.scopeToUser('u1');
    expect(await app.store.readDeviceWrappedUrk(), isNull);
    expect(await app.store.readAccountEncryptedPrivateKey(), isNull);
    expect(await app.store.readDevicePrivateKey(), isNull);
  });
}
