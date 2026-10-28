// ADR-007 Part 2 through the app's real code: the account signing key and
// the signed device list. A server that adds, re-adds or hides devices, or
// swaps the signing key, is caught on the device.
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/device_models.dart';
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

Future<DeviceInfo> _listed(AppState app, String id) async =>
    (await app.loadDevices()).singleWhere((d) => d.id == id);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('signup makes the signing key and signs this device in', () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final app = await _signUp(server);

    expect(server.signingKey['public_key'], isNotEmpty);
    expect(server.signedLists, hasLength(1));
    final list = server.signedList;
    final payload = jsonDecode(list['payload'] as String) as Map;
    expect(payload['version'], 1);
    expect(payload['user'], 'u1');
    expect(payload['devices'], [
      {'id': 'd1', 'key': server.devices['d1']},
    ]);
    // Anyone can check it with the published key.
    expect(
        await CryptoService().verifyDeviceList(
          payload: list['payload'] as String,
          signature: list['signature'] as String,
          signingPublicKey: SimplePublicKey(
              base64Decode(server.signingKey['public_key']!),
              type: KeyPairType.ed25519),
        ),
        isTrue);

    final approvals = await app.loadDeviceApprovals();
    expect(approvals.verified, isTrue);
    expect(approvals.approves(await _listed(app, 'd1')), isTrue);
  });

  test('a device the server added is not approved until the user approves it',
      () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final app = await _signUp(server);
    final stranger = await CryptoService().generateKeyPair();
    server.devices['d9'] =
        base64Encode((await stranger.extractPublicKey()).bytes);

    final planted = await _listed(app, 'd9');
    expect((await app.loadDeviceApprovals()).approves(planted), isFalse);

    await app.approveDevice(planted);
    expect(server.signedLists, hasLength(2));
    expect((await app.loadDeviceApprovals()).approves(planted), isTrue);
  });

  test('an older list, a bad signature or another key is caught', () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final app = await _signUp(server);
    final v1 = Map<String, dynamic>.of(server.signedList);
    server.devices['d9'] = base64Encode(List.filled(32, 9));
    await app.approveDevice(await _listed(app, 'd9'));

    // Rolled back to v1 (before d9 was approved… or after it was removed).
    server.signedList = v1;
    expect((await app.loadDeviceApprovals()).verified, isFalse);
    expect(app.deviceListUnverified, isTrue);

    // A changed list with the old signature.
    final v2 = server.signedLists.last;
    server.signedList = {
      ...v2,
      'payload': (v2['payload'] as String).replaceFirst('"d9"', '"d8"'),
    };
    expect((await app.loadDeviceApprovals()).verified, isFalse);

    // Signed by a key that isn't the account's.
    final other = await Ed25519().newKeyPair();
    final payload = CryptoService.deviceListPayload(
        userId: 'u1', version: 3, devices: {'d1': server.devices['d1']!});
    server.signedList = {
      'version': 3,
      'payload': payload,
      'signature': await CryptoService().signDeviceList(payload, other),
    };
    expect((await app.loadDeviceApprovals()).verified, isFalse);
  });

  test("a signing key swapped by the server doesn't open", () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final app = await _signUp(server);
    await app.logout();

    // The server publishes its own key, locked with a root key it made.
    final theirs = await Ed25519().newKeyPair();
    final locked = await CryptoService().lockSigningKey(
      rootKey: SecretKey(List.filled(32, 7)),
      seed: await theirs.extractPrivateKeyBytes(),
      userId: 'u1',
    );
    server.signingKey = {
      'public_key': base64Encode((await theirs.extractPublicKey()).bytes),
      'encrypted_private_key': locked.ciphertext,
      'nonce': locked.nonce,
    };
    final again = _app(server);
    await again.login(email: 'p@example.com', password: _password);
    expect(again.deviceListUnverified, isTrue);
    expect((await again.loadDeviceApprovals()).verified, isFalse);
  });

  test('existing accounts: first sign-in approves only this device', () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final app = await _signUp(server);
    await app.logout();
    // As before the update: no signing key, no list, another device listed.
    server.signingKey = {};
    server.signedList = {'version': 0, 'payload': '', 'signature': ''};
    server.devices['d2'] = base64Encode(List.filled(32, 2));
    FlutterSecureStorage.setMockInitialValues({
      ...await const FlutterSecureStorage().readAll(),
    }..removeWhere((k, _) => k.endsWith('devices.version')));

    final again = _app(server);
    await again.login(email: 'p@example.com', password: _password);
    expect(server.signingKey['public_key'], isNotEmpty);
    final approvals = await again.loadDeviceApprovals();
    expect(approvals.approves(await _listed(again, 'd1')), isTrue);
    expect(approvals.approves(await _listed(again, 'd2')), isFalse);
  });

  test('a device recovered with a backup code signs itself in', () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final a = await _signUp(server);
    final codes = await a.createBackupCodes(_password);

    FlutterSecureStorage.setMockInitialValues({});
    final b = _app(server);
    await b.login(email: 'p@example.com', password: _password);
    final start = await b.startDeviceRecovery();
    final token = await b.verifyDeviceRecovery(
      recoveryId: start.recoveryId,
      emailCode: FakeTijoriServer.recoveryEmailCode,
      mobileCode: FakeTijoriServer.recoveryMobileCode,
    );
    await b.recoverWithBackupCode(recoveryToken: token, code: codes[0]);

    final payload = jsonDecode(server.signedList['payload'] as String) as Map;
    expect(payload['version'], 2);
    expect([for (final d in payload['devices'] as List) d['id']], ['d1', 'd2']);
    expect(b.deviceListUnverified, isFalse);
  });
}
