// ADR-009: the app lock. Runs the real signup against the fake server, then
// locks and unlocks: locking must clear the keys and decrypted details from
// memory, and unlocking must bring them back only with the right password.
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/app_lock.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/state/app_state.dart';

import 'fake_tijori_server.dart';

const _password = 'Correct-Horse-Battery-42';
const _details = {'Insurer': 'HDFC Ergo Optima'};

Future<(AppState, FakeTijoriServer)> _signedUp() async {
  final server = FakeTijoriServer(friendPublicKey: '');
  final app = AppState(
    api: ApiClient(baseUrl: 'http://test', client: server.client),
    crypto: CryptoService(),
    store: SecureStore(),
  );
  var session = await app.startSignup(
    displayName: 'Pournima',
    email: 'p@example.com',
    mobile: '+919800000000',
    password: _password,
  );
  session = await app.verifySignupCode(session, 'email', '123456');
  session = await app.verifySignupCode(session, 'mobile', '654321');
  await app.completeSignup(session);
  await app.createFamily('Dhonde');
  await app.createRecord(
    categoryId: 'insurance',
    subtype: 'Health',
    title: 'Home cover',
    fieldValues: _details,
  );
  return (app, server);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  group('settings', () {
    test('recommended: all on, lock after 5 minutes', () {
      const c = PasswordChecks();
      expect(c.allOn, isTrue);
      expect(c.lockAfterMinutes, 5);
      expect(c.offered, isFalse);
    });

    test('saved and read back; bad data falls back to recommended', () {
      const c = PasswordChecks(
          lockOnOpen: false, lockAfterMinutes: 1, askBeforeDelete: false,
          offered: true);
      final back = PasswordChecks.decode(c.encode());
      expect(back.lockOnOpen, isFalse);
      expect(back.lockAfterMinutes, 1);
      // 15 minutes is no longer a choice (it signs out): read as 5.
      expect(PasswordChecks.decode('{"lock_after_minutes": 15}')
          .lockAfterMinutes, 5);
      expect(back.askBeforeReveal, isTrue);
      expect(back.askBeforeDelete, isFalse);
      expect(back.offered, isTrue);
      expect(PasswordChecks.decode('not json').allOn, isTrue);
      expect(PasswordChecks.decode('{"lock_after_minutes": 7}').lockAfterMinutes,
          5);
    });

    test('when coming back locks', () {
      const five = PasswordChecks();
      expect(five.locksAfter(const Duration(minutes: 4, seconds: 59)), isFalse);
      expect(five.locksAfter(const Duration(minutes: 5)), isTrue);
      expect(const PasswordChecks(lockAfterMinutes: 0).locksAfter(Duration.zero),
          isTrue);
      expect(const PasswordChecks(lockOnOpen: false)
          .locksAfter(const Duration(hours: 9)), isFalse);
    });
  });

  test('locking clears the keys; the right password brings them back',
      () async {
    final (app, _) = await _signedUp();
    expect(app.debugKeysInMemory, isTrue);
    app.revealAllowed = true;

    app.lock();
    expect(app.locked, isTrue);
    expect(app.debugKeysInMemory, isFalse);
    expect(app.revealAllowed, isFalse);
    expect(app.activities, isEmpty);
    await expectLater(app.decryptRecord(app.records.first), throwsA(anything));

    expect(await app.unlock('wrong one'), UnlockResult.wrong);
    expect(app.locked, isTrue);
    expect(app.debugKeysInMemory, isFalse);

    expect(await app.unlock(_password), UnlockResult.unlocked);
    expect(app.locked, isFalse);
    expect(app.debugKeysInMemory, isTrue);
    expect(await app.decryptRecord(app.records.first), _details);
  });

  test('time away, screen off and going outside on purpose', () async {
    final (app, _) = await _signedUp();
    final t = DateTime(2026, 10, 26, 10);

    app.appPaused(t);
    app.appResumed(t.add(const Duration(minutes: 4)));
    expect(app.locked, isFalse);

    app.appPaused(t);
    app.appResumed(t.add(const Duration(minutes: 5)));
    expect(app.locked, isTrue);
    await app.unlock(_password);

    // The camera or a file picker doesn't count as leaving.
    await OutsideApp.run(() async {
      app.appPaused(t);
    });
    app.appResumed(t.add(const Duration(hours: 1)));
    expect(app.locked, isFalse);

    app.screenTurnedOff();
    expect(app.locked, isTrue);
    await app.unlock(_password);

    // Switched off: never locks (within the 15 minutes that sign out).
    await app.savePasswordChecks(const PasswordChecks(lockOnOpen: false));
    app.appPaused(t);
    app.appResumed(t.add(const Duration(minutes: 14)));
    app.screenTurnedOff();
    expect(app.locked, isFalse);
    expect(app.authenticated, isTrue);

    // Settings stay on this device for this account.
    expect(PasswordChecks.decode(await app.store.readPasswordChecks()).lockOnOpen,
        isFalse);
  });

  test('15 minutes away signs out; signing in again needs no backup code',
      () async {
    final (app, _) = await _signedUp();
    final t = DateTime(2026, 12, 3, 10);

    // Just under: only locked.
    app.appPaused(t);
    app.appResumed(t.add(const Duration(minutes: 14, seconds: 59)));
    expect(app.authenticated, isTrue);
    expect(app.locked, isTrue);

    // Still locked (screen off) and away 15 minutes: signed out.
    app.appPaused(t);
    app.appResumed(t.add(AppState.idleSignOut));
    await pumpEventQueue();
    expect(app.authenticated, isFalse);
    expect(app.signedOutIdle, isTrue);
    expect(app.debugKeysInMemory, isFalse);
    expect(app.records, isEmpty);

    // Same phone: the keys are still here, so everything opens again.
    await app.login(email: 'p@example.com', password: _password);
    expect(app.authenticated, isTrue);
    expect(app.cryptoRecoveryRequired, isFalse);
    expect(app.signedOutIdle, isFalse);
    expect(await app.decryptRecord(app.records.first), _details);

    // Even with locking switched off, and from the camera's return only if
    // Tijori itself wasn't left.
    await app.savePasswordChecks(const PasswordChecks(lockOnOpen: false));
    await OutsideApp.run(() async => app.appPaused(t));
    app.appResumed(t.add(const Duration(hours: 1)));
    await pumpEventQueue();
    expect(app.authenticated, isTrue);
    app.appPaused(t);
    app.appResumed(t.add(const Duration(minutes: 20)));
    await pumpEventQueue();
    expect(app.authenticated, isFalse);
  });

  test('five wrong passwords sign out', () async {
    final (app, _) = await _signedUp();
    app.lock();
    for (var i = 1; i < AppState.maxUnlockTries; i++) {
      expect(await app.unlock('nope $i'), UnlockResult.wrong);
    }
    expect(await app.unlock('nope 5'), UnlockResult.signedOut);
    expect(app.authenticated, isFalse);
    expect(app.locked, isFalse);
  });

  test('offline: says so and stays locked', () async {
    final (app, server) = await _signedUp();
    app.lock();
    server.offline = true;
    expect(await app.unlock(_password), UnlockResult.offline);
    expect(app.locked, isTrue);
    server.offline = false;
    expect(await app.unlock(_password), UnlockResult.unlocked);
  });
}
