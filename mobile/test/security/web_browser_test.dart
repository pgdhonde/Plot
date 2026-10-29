// ADR-008 Part 2 through the app's real code, as a browser: linking from the
// phone, "Trust this browser", the password unlock, Temporary mode, and the
// 10-minute lock and 12-hour sign-out.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/app_lock.dart';
import 'package:tijori/core/browser_keys.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/platform.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/state/app_state.dart';

import 'fake_tijori_server.dart';
import 'stored_keys.dart';

const _password = 'Correct-Horse-Battery-42';
const _details = {'Insurer': 'HDFC Ergo Optima'};

/// Stands in for web/tijori_keys.js (tested in a real browser by
/// tool/test_browser_keys.py).
class FakeBrowserKeys implements BrowserKeys {
  final roots = <String, (Uint8List, String)>{};
  final accounts = <String, String>{};

  @override
  Future<void> save(String userId, List<int> rootKey, String deviceId) async =>
      roots[userId] = (Uint8List.fromList(rootKey), deviceId);
  @override
  Future<Uint8List?> open(String userId) async => roots[userId]?.$1;
  @override
  Future<String?> deviceId(String userId) async => roots[userId]?.$2;
  @override
  Future<void> forget(String userId) async => roots.remove(userId);
  @override
  Future<void> rememberAccount(String email, String userId) async =>
      accounts[email.toLowerCase()] = userId;
  @override
  Future<String?> account(String email) async =>
      accounts[email.toLowerCase()];
}

/// The phone, as the app (not the web).
Future<(AppState, List<int>)> _phone(FakeTijoriServer server) async {
  AppPlatform.debugIsWeb = false;
  final a = AppState(
    api: ApiClient(baseUrl: 'http://test', client: server.client),
    crypto: CryptoService(),
    store: SecureStore(),
  );
  var s = await a.startSignup(
    displayName: 'Pournima',
    email: 'p@example.com',
    mobile: '+919800000000',
    password: _password,
  );
  s = await a.verifySignupCode(s, 'email', '123456');
  s = await a.verifySignupCode(s, 'mobile', '654321');
  await a.completeSignup(s);
  await a.createFamily('Dhonde');
  await a.createRecord(
    categoryId: 'insurance',
    subtype: 'Health',
    title: 'Home cover',
    fieldValues: _details,
  );
  return (a, await openStoredRootKey(a.store, a.crypto));
}

/// A browser tab: memory-only storage, the given browser keys.
Future<AppState> _browser(FakeTijoriServer server, FakeBrowserKeys keys) async {
  AppPlatform.debugIsWeb = true;
  final b = AppState(
    api: ApiClient(baseUrl: 'http://test', client: server.client),
    crypto: CryptoService(),
    store: SecureStore(MemorySecureStorage()),
  )..debugBrowserKeys = keys;
  await b.login(email: 'p@example.com', password: _password);
  return b;
}

/// The phone approves a link the browser started.
Future<void> _link(AppState phone, AppState browser) async {
  final start = await browser.startLinking();
  AppPlatform.debugIsWeb = false;
  await phone.approveLink(await phone.readLinkRequest(qr: start.qrData));
  AppPlatform.debugIsWeb = true;
  expect(await browser.checkLinking(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() => AppPlatform.debugIsWeb = null);

  test('a browser is linked as temporary and signs in as the web', () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final (phone, _) = await _phone(server);
    final keys = FakeBrowserKeys();
    final browser = await _browser(server, keys);

    final login = server.requests.lastWhere((r) => r.path == '/auth/login');
    expect(jsonDecode(login.body)['client'], 'web');
    expect(browser.cryptoRecoveryRequired, isTrue);

    await _link(phone, browser);
    final start = server.requests
        .lastWhere((r) => r.path == '/devices/link-sessions' && r.method == 'POST');
    expect(jsonDecode(start.body)['device_kind'], 'browser-temporary');
    expect(await browser.decryptRecord(browser.records.first), _details);
    // Temporary: nothing kept in the browser.
    expect(keys.roots, isEmpty);
    expect(browser.webTrusted, isFalse);
  });

  test('a temporary browser signs out when it locks', () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final (phone, _) = await _phone(server);
    final browser = await _browser(server, FakeBrowserKeys());
    await _link(phone, browser);

    browser.lock();
    await pumpEventQueue();
    expect(browser.authenticated, isFalse);
    expect(browser.debugKeysInMemory, isFalse);
  });

  test('"Trust this browser": the password opens it again later', () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final (phone, urk) = await _phone(server);
    final keys = FakeBrowserKeys();
    final browser = await _browser(server, keys);
    await _link(phone, browser);

    await browser.trustThisBrowser();
    final deviceId = await browser.store.readDeviceId();
    expect(server.trusted, [deviceId]);
    expect(keys.roots['u1']!.$1, urk);
    expect(keys.roots['u1']!.$2, deviceId);

    // Idle for 10 minutes: locked, keys gone from memory.
    browser.webTick(DateTime.now().add(const Duration(minutes: 11)));
    await pumpEventQueue();
    expect(browser.locked, isTrue);
    expect(browser.debugKeysInMemory, isFalse);
    expect(await browser.unlock('wrong'), UnlockResult.wrong);
    expect(browser.locked, isTrue);
    await browser.unlock(_password);
    expect(browser.locked, isFalse);
    expect(await browser.decryptRecord(browser.records.first), _details);

    // A new tab next day: sign in, and the saved key opens everything.
    final tab = await _browser(server, keys);
    final login = server.requests.lastWhere((r) => r.path == '/auth/login');
    expect(jsonDecode(login.body)['device_id'], deviceId);
    expect(tab.cryptoRecoveryRequired, isFalse);
    expect(tab.webTrusted, isTrue);
    expect(await tab.decryptRecord(tab.records.first), _details);
  });

  test('signed out after 12 hours, by the clock or by the server', () async {
    final server = FakeTijoriServer(friendPublicKey: '');
    final (phone, _) = await _phone(server);
    final keys = FakeBrowserKeys();
    final browser = await _browser(server, keys);
    await _link(phone, browser);
    await browser.trustThisBrowser();

    browser.webActivity(DateTime.now().add(const Duration(hours: 12)));
    browser.webTick(DateTime.now().add(const Duration(hours: 12, minutes: 1)));
    await pumpEventQueue();
    expect(browser.authenticated, isFalse);
    expect(browser.webSessionEnded, isTrue);
    // A trusted browser keeps its saved key for the next sign-in.
    expect(keys.roots, contains('u1'));

    final again = await _browser(server, keys);
    expect(again.webSessionEnded, isFalse);
    server.webSessionOver = true;
    await expectLater(again.loadDevices(), throwsA(isA<ApiException>()));
    await pumpEventQueue();
    expect(again.authenticated, isFalse);
    expect(again.webSessionEnded, isTrue);
  });
}
