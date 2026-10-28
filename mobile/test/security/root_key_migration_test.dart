// ADR-005 F3: installs from before the update stored the root key raw. On the
// next sign-in it is locked with the device key and the raw copy deleted —
// but only after the locked copy is proven to open.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/state/app_state.dart';

import 'fake_tijori_server.dart';
import 'stored_keys.dart';

const _password = 'Correct-Horse-Battery-42';
const _details = {'Insurer': 'HDFC Ergo Optima'};

/// Signs up, saves a record and returns the root key. Then rewrites storage
/// the way an older version kept it: raw root key, no locked copy.
Future<(FakeTijoriServer, List<int>)> _oldInstall(CryptoService crypto) async {
  final server = FakeTijoriServer(friendPublicKey: '');
  final a = AppState(
    api: ApiClient(baseUrl: 'http://test', client: server.client),
    crypto: crypto,
    store: SecureStore(),
  );
  var session = await a.startSignup(
    displayName: 'Pournima',
    email: 'p@example.com',
    mobile: '+919800000000',
    password: _password,
  );
  session = await a.verifySignupCode(session, 'email', '123456');
  session = await a.verifySignupCode(session, 'mobile', '654321');
  await a.completeSignup(session);
  await a.createFamily('Dhonde');
  await a.createRecord(
    categoryId: 'insurance',
    subtype: 'Health',
    title: 'Home cover',
    fieldValues: _details,
  );
  final urk = await openStoredRootKey(a.store, crypto);

  const storage = FlutterSecureStorage();
  await storage.delete(key: 'u.u1.tijori.crypto.device_wrapped_urk');
  await storage.delete(key: 'u.u1.tijori.crypto.device_wrapped_urk_nonce');
  await a.store.saveLegacyUserRootKey(base64Encode(urk));
  return (server, urk);
}

Future<AppState> _signIn(FakeTijoriServer server, CryptoService crypto) async {
  final b = AppState(
    api: ApiClient(baseUrl: 'http://test', client: server.client),
    crypto: crypto,
    store: SecureStore(),
  );
  await b.login(email: 'p@example.com', password: _password);
  return b;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('the raw root key is locked with the device key, then deleted',
      () async {
    final crypto = CryptoService();
    final (server, urk) = await _oldInstall(crypto);
    expect(await const FlutterSecureStorage().readAll(),
        contains('u.u1.tijori.crypto.user_root_key'));

    final app = await _signIn(server, crypto);
    expect(app.cryptoRecoveryRequired, isFalse);
    expect(await app.store.readUserRootKey(), isNull);
    expect(await openStoredRootKey(app.store, crypto), urk);
    expect(await app.decryptRecord(app.records.first), _details);

    // And the next sign-in opens the locked copy.
    await app.logout();
    final again = await _signIn(server, crypto);
    expect(again.cryptoRecoveryRequired, isFalse);
    expect(await again.decryptRecord(again.records.first), _details);
  });

  test('if it cannot be migrated, the raw key is kept and still works',
      () async {
    final crypto = CryptoService();
    final (server, urk) = await _oldInstall(crypto);
    // No device key: the locked copy can't be made.
    const storage = FlutterSecureStorage();
    await storage.delete(key: 'u.u1.tijori.crypto.device.private_key');

    final app = await _signIn(server, crypto);
    expect(app.cryptoRecoveryRequired, isFalse);
    expect(base64Decode((await app.store.readUserRootKey())!), urk);
    expect(await app.store.readDeviceWrappedUrk(), isNull);
    expect(await app.decryptRecord(app.records.first), _details);
  });
}
