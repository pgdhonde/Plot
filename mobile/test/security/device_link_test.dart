// ADR-007 Part 3 through the app's real code: a phone links a new device;
// a swapped key shows as different numbers; the root key opens only on the
// device it was sealed for.
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/state/app_state.dart';

import 'fake_tijori_server.dart';
import 'leak_detector.dart';
import 'stored_keys.dart';

const _password = 'Correct-Horse-Battery-42';
const _details = {'Insurer': 'HDFC Ergo Optima'};

AppState _app(FakeTijoriServer server) => AppState(
      api: ApiClient(baseUrl: 'http://test', client: server.client),
      crypto: CryptoService(),
      store: SecureStore(),
    );

/// The phone: signed up, with a record. Returns it and its root key.
Future<(AppState, List<int>)> _phone(FakeTijoriServer server) async {
  final a = _app(server);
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
  return (a, await openStoredRootKey(a.store, a.crypto));
}

/// A new computer: signed in, no keys (its own storage).
Future<AppState> _newDevice(FakeTijoriServer server) async {
  FlutterSecureStorage.setMockInitialValues({});
  final b = _app(server);
  await b.login(email: 'p@example.com', password: _password);
  expect(b.cryptoRecoveryRequired, isTrue);
  return b;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('the link code is 6 digits and changes with either key', () async {
    Future<String> code(String device, String signing) =>
        CryptoService.linkCode(
            sessionId: 's1', devicePublicKey: device, signingPublicKey: signing);
    final c = await code('device-key', 'signing-key');
    expect(c, matches(RegExp(r'^\d{6}$')));
    expect(await code('device-key', 'signing-key'), c);
    expect(await code('other-key', 'signing-key'), isNot(c));
    expect(await code('device-key', 'other-signing'), isNot(c));
  });

  test('a phone links a new device, which then reads everything', () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final (phone, urk) = await _phone(server);
    final computer = await _newDevice(server);
    final sentBefore = server.requests.length;

    final start = await computer.startLinking();
    expect(await computer.checkLinking(), isFalse); // waiting

    final request = await phone.readLinkRequest(qr: start.qrData);
    expect(request.matchCode, start.matchCode);
    expect(request.deviceId, start.deviceId);
    await phone.approveLink(request);

    expect(await computer.checkLinking(), isTrue);
    expect(computer.cryptoRecoveryRequired, isFalse);
    expect(await computer.decryptRecord(computer.records.first), _details);
    expect(await computer.store.readAccess(), 'linked-device-token');
    // Stored only locked with the computer's own device key (ADR-005 F3).
    expect(await openStoredRootKey(computer.store, computer.crypto), urk);
    expect(await computer.store.readUserRootKey(), isNull);
    // The phone signed it into the device list.
    final payload = jsonDecode(server.signedList['payload'] as String) as Map;
    expect([for (final d in payload['devices'] as List) d['id']],
        containsAll(['d1', start.deviceId]));
    expect(computer.deviceListUnverified, isFalse);

    // Nothing secret went over the wire, nor the numbers the user compares.
    final detector = LeakDetector()
      ..addBytes('root key', urk)
      ..addText('match code', start.matchCode)
      ..addText('detail', _details.values.single);
    final leaks = [
      for (final r in server.requests.skip(sentBefore))
        ...detector.scan(r.label, r.all),
    ];
    expect(leaks, isEmpty, reason: leaks.join('\n'));
  });

  test('a key swapped by the server shows a different number', () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final (phone, _) = await _phone(server);
    final computer = await _newDevice(server);
    final start = await computer.startLinking();

    final attacker = await CryptoService().generateKeyPair();
    server.swapLinkKey =
        base64Encode((await attacker.extractPublicKey()).bytes);
    final request = await phone.readLinkRequest(typedCode: start.typedCode);
    expect(request.matchCode, isNot(start.matchCode));
  });

  test('the package opens only on the device it was sealed for', () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final (phone, _) = await _phone(server);
    final computer = await _newDevice(server);
    final start = await computer.startLinking();

    // The phone was shown another device's key (it would have seen a
    // different number); the real computer can't open what it sends.
    final other = await CryptoService().generateKeyPair();
    final request = await phone.readLinkRequest(qr: jsonEncode({
      ...jsonDecode(start.qrData) as Map,
      'k': base64Encode((await other.extractPublicKey()).bytes),
    }));
    // Not signing the other key into the list matters less here than that
    // the computer gets nothing it can open.
    server.devices[request.deviceId] = request.devicePublicKey;
    await phone.approveLink(request);
    await expectLater(computer.checkLinking(), throwsA(anything));
    expect(computer.cryptoRecoveryRequired, isTrue);
    expect(await computer.store.readDeviceWrappedUrk(), isNull);
  });

  test('a package sealed by a stranger is refused', () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    await _phone(server);
    final computer = await _newDevice(server);
    final start = await computer.startLinking();

    // The server makes its own package for the computer's real key.
    final stranger = await CryptoService().generateKeyPair();
    final forged = await CryptoService().encryptBytes(
      data: List.filled(32, 1),
      context: SealContext.link(start.sessionId, start.deviceId),
      recipientPublicKey: SimplePublicKey(
          base64Decode((jsonDecode(start.qrData) as Map)['k'] as String),
          type: KeyPairType.x25519),
      senderKeyPair: stranger,
    );
    server.linkSession!
      ..['status'] = 'approved'
      ..['sealed'] = forged.toJson();
    await expectLater(computer.checkLinking(), throwsA(anything));
    expect(computer.cryptoRecoveryRequired, isTrue);
  });
}
