// ADR-006 Part 3: setting up a new device with a backup code.
//
// Device A signs up, saves a record and makes the Emergency Kit. Device B
// (a fresh secure store, same account) signs in, can't read anything, then
// recovers with one backup code and reads the record. Everything device B
// sends is scanned: no backup code, key or typed detail may leave it.
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/recovery_models.dart';
import 'package:tijori/state/app_state.dart';

import 'fake_tijori_server.dart';
import 'leak_detector.dart';
import 'stored_keys.dart';

const _password = 'Correct-Horse-Battery-42';
const _details = {
  'Insurer': 'HDFC Ergo Optima',
  'Policy reference': 'POL-998877-ZX',
  'Nominee': 'Asha Dhonde',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('a backup code sets up a new device, and nothing secret leaves it',
      () async {
    final crypto = CryptoService();
    final friend = await crypto.generateKeyPair();
    final server = FakeTijoriServer(
        friendPublicKey:
            base64Encode((await friend.extractPublicKey()).bytes));
    AppState device() => AppState(
          api: ApiClient(baseUrl: 'http://test', client: server.client),
          crypto: crypto,
          store: SecureStore(),
        );

    // --- Device A: sign up, a record, the Emergency Kit -------------------
    final a = device();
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
    final codes = await a.createBackupCodes(_password);
    final urk = await openStoredRootKey(a.store, crypto);
    final accountPrivate = await crypto.decryptSecret(
      wrappingKey: SecretKey(urk),
      ciphertext: (await a.store.readAccountEncryptedPrivateKey())!,
      nonce: (await a.store.readAccountPrivateKeyNonce())!,
    );

    // --- Device B: a new phone ---------------------------------------------
    FlutterSecureStorage.setMockInitialValues({});
    final sentBefore = server.requests.length;
    final b = device();
    await b.login(email: 'p@example.com', password: _password);
    expect(b.authenticated, isTrue);
    expect(b.cryptoRecoveryRequired, isTrue);

    final start = await b.startDeviceRecovery();
    expect(start.mobileHint, '…0000');
    final token = await b.verifyDeviceRecovery(
      recoveryId: start.recoveryId,
      emailCode: FakeTijoriServer.recoveryEmailCode,
      mobileCode: FakeTijoriServer.recoveryMobileCode,
    );

    // A typo is caught on the phone: no request, no try used.
    final beforeTypo = server.requests.length;
    await expectLater(
      b.recoverWithBackupCode(
          recoveryToken: token, code: codes[3].substring(1)),
      throwsFormatException,
    );
    expect(server.requests.length, beforeTypo);

    // A real-looking code that isn't one of the 10: refused, nothing saved.
    await expectLater(
      b.recoverWithBackupCode(
          recoveryToken: token, code: crypto.generateBackupCode()),
      throwsA(isA<ApiException>()
          .having((e) => e.statusCode, 'status', 404)),
    );
    expect(await b.store.readDeviceWrappedUrk(), isNull);
    expect(b.cryptoRecoveryRequired, isTrue);

    // Code 4, typed the way people type.
    final typed = codes[3].toLowerCase().replaceAll('-', ' ');
    await b.recoverWithBackupCode(recoveryToken: token, code: typed);

    expect(b.cryptoRecoveryRequired, isFalse);
    expect(b.deviceEnrolmentPending, isFalse);
    // Stored only locked with device B's key (ADR-005 F3).
    expect(await openStoredRootKey(b.store, crypto), urk);
    expect(await b.store.readUserRootKey(), isNull);
    expect(await b.store.readDeviceId(), 'd2');
    expect(b.backupCodes?.unused, 9);
    expect(server.enrolments, hasLength(1));
    expect(server.enrolments.single['lookup_id'],
        await crypto.backupCodeLookupId(codes[3], 'u1'));

    // Device B reads what device A saved.
    expect(b.records, isNotEmpty);
    expect(await b.decryptRecord(b.records.first), _details);

    // The used code no longer opens anything.
    await expectLater(
      b.recoverWithBackupCode(recoveryToken: token, code: codes[3]),
      throwsA(isA<ApiException>()),
    );

    // --- What device B sent -------------------------------------------------
    final detector = LeakDetector()
      ..addBytes('root key (URK)', urk)
      ..addBytes('account private key', accountPrivate)
      ..addBytes('device B private key',
          base64Decode((await b.store.readDevicePrivateKey())!));
    for (final (i, code) in codes.indexed) {
      detector
        ..addText('backup code ${i + 1}', code)
        ..addText('backup code ${i + 1} (typed)', code.replaceAll('-', ''));
    }
    for (final e in _details.entries) {
      detector.addText('detail "${e.key}"', e.value);
    }
    final fromB = server.requests.skip(sentBefore).toList();
    final leaks = [
      for (final r in fromB) ...detector.scan(r.label, r.all),
      for (final r in fromB)
        if (r.all.contains(_password) && r.path != '/auth/login')
          'password — ${r.label}',
    ];
    expect(leaks, isEmpty, reason: leaks.join('\n'));
    expect(server.unknown, isEmpty, reason: '${server.unknown}');
  });

  test('if registering the device fails, the keys still work', () async {
    final crypto = CryptoService();
    final server = FakeTijoriServer(friendPublicKey: '');
    AppState device() => AppState(
          api: ApiClient(baseUrl: 'http://test', client: server.client),
          crypto: crypto,
          store: SecureStore(),
        );
    final a = device();
    var session = await a.startSignup(
      displayName: 'Pournima',
      email: 'p@example.com',
      mobile: '+919800000000',
      password: _password,
    );
    session = await a.verifySignupCode(session, 'email', '123456');
    session = await a.verifySignupCode(session, 'mobile', '654321');
    await a.completeSignup(session);
    final codes = await a.createBackupCodes(_password);

    FlutterSecureStorage.setMockInitialValues({});
    final b = device();
    await b.login(email: 'p@example.com', password: _password);
    final start = await b.startDeviceRecovery();
    final token = await b.verifyDeviceRecovery(
      recoveryId: start.recoveryId,
      emailCode: FakeTijoriServer.recoveryEmailCode,
      mobileCode: FakeTijoriServer.recoveryMobileCode,
    );

    server.failEnrolments = true;
    await expectLater(
      b.recoverWithBackupCode(recoveryToken: token, code: codes[0]),
      throwsA(isA<DeviceEnrolmentPending>()),
    );
    // Saved before registering: readable now, code not wasted.
    expect(b.cryptoRecoveryRequired, isFalse);
    expect(await b.store.readDeviceWrappedUrk(), isNotNull);
    expect(b.deviceEnrolmentPending, isTrue);
    expect(await b.store.readDeviceId(), isNull);

    server.failEnrolments = false;
    await b.finishDeviceEnrolment();
    expect(b.deviceEnrolmentPending, isFalse);
    expect(await b.store.readDeviceId(), 'd2');
    expect(server.enrolments, hasLength(1));
    expect(b.backupCodes?.unused, 9);
  });
}
