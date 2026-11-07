// Signup consents ("Your Privacy Matters") are recorded in the server's
// consent records once the account exists, and kept for the next sign-in
// if that fails.
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/consent_models.dart';
import 'package:tijori/state/app_state.dart';

import 'fake_tijori_server.dart';

const _consent = SignupConsent(
    privacyNotice: true, terms: null, adult: true, marketing: false);

Future<(AppState, FakeTijoriServer)> _app() async {
  final crypto = CryptoService();
  final SimpleKeyPair friend = await crypto.generateKeyPair();
  final server = FakeTijoriServer(
      friendPublicKey: base64Encode((await friend.extractPublicKey()).bytes));
  final app = AppState(
    api: ApiClient(baseUrl: 'http://test', client: server.client),
    crypto: crypto,
    store: SecureStore(),
  );
  return (app, server);
}

Future<void> _signUp(AppState app) async {
  var session = await app.startSignup(
    displayName: 'Pournima',
    email: 'p@example.com',
    mobile: '+919800000000',
    password: 'Correct-Horse-Battery-42',
  );
  session = await app.verifySignupCode(session, 'email', '123456');
  session = await app.verifySignupCode(session, 'mobile', '654321');
  await app.completeSignup(session);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('consents are recorded once the account is created', () async {
    final (app, server) = await _app();
    await app.rememberSignupConsent('P@Example.com', _consent);
    await _signUp(app);

    expect(server.consents, [
      for (final (p, a) in [
        ('privacy_notice', 'grant'),
        ('age_18_plus', 'grant'),
        ('marketing', 'decline'),
      ])
        {'purpose': p, 'notice_version': consentNoticeVersion, 'action': a},
    ]);
    expect(await app.store.readPendingConsents(), isNull);
  });

  test('if recording fails they are kept and sent at the next sign-in',
      () async {
    final (app, server) = await _app();
    await app.rememberSignupConsent('p@example.com', _consent);
    server.failConsents = true;
    await _signUp(app);
    expect(app.authenticated, isTrue, reason: 'signup still succeeds');
    expect(await app.store.readPendingConsents(), isNotNull);

    server.failConsents = false;
    await app.logout();
    await app.login(
        email: 'p@example.com', password: 'Correct-Horse-Battery-42');
    expect(server.consents.map((c) => c['purpose']),
        ['privacy_notice', 'age_18_plus', 'marketing']);
    expect(await app.store.readPendingConsents(), isNull);
  });

  test("another person's choices are never recorded for this account",
      () async {
    final (app, server) = await _app();
    await app.rememberSignupConsent('someone.else@example.com', _consent);
    await _signUp(app);
    expect(server.consents, isEmpty);
  });
}
