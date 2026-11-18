// Signup consents ("Your Privacy Matters") are saved with the account, in
// one step (ADR-015: save first, then let the user in).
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

  test('consents are saved with the account, in one step', () async {
    final (app, server) = await _app();
    await app.rememberSignupConsent('P@Example.com', _consent);
    await _signUp(app);

    expect(app.authenticated, isTrue);
    expect([for (final c in server.consents) (c['purpose'], c['action'])], [
      ('privacy_notice', 'granted'),
      ('age_18_plus', 'granted'),
      ('marketing_email', 'refused'),
    ]);
    final hash = await privacyNoticeHash();
    for (final c in server.consents) {
      expect(c['notice_version'], consentNoticeVersion);
      expect(c['notice_hash'], hash);
    }
    expect(await app.store.readPendingConsents(), isNull);
  });

  test("if they can't be saved, no account is made and nothing moves on",
      () async {
    final (app, server) = await _app();
    await app.rememberSignupConsent('p@example.com', _consent);
    server.failConsents = true;
    await _signUp(app);
    expect(app.authenticated, isFalse, reason: 'save first, then let in');
    expect(app.error, isNotNull);
    expect(server.consents, isEmpty);
    expect(await app.store.readPendingConsents(), isNotNull);

    // "Try again" on the same screen.
    server.failConsents = false;
    await _signUp(app);
    expect(app.authenticated, isTrue);
    expect(server.consents, hasLength(3));
  });

  test('choices saved by an older version are still sent', () async {
    final (app, server) = await _app();
    await app.store.savePendingConsents(jsonEncode({
      'email': 'p@example.com',
      'records': {'privacy_notice': 'grant', 'age_18_plus': 'grant'},
    }));
    await _signUp(app);
    expect([for (final c in server.consents) c['purpose']],
        ['privacy_notice', 'age_18_plus']);
  });

  test("another person's choices are never recorded for this account",
      () async {
    final (app, server) = await _app();
    await app.rememberSignupConsent('someone.else@example.com', _consent);
    await _signUp(app);
    expect(server.consents, isEmpty);
  });
}
