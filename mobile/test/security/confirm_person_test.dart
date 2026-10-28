// ADR-007 Part 4 through the app's real code: "Confirm it's really Asha".
// Her phone's own key decides; a server-swapped key never gets confirmed,
// and confirming in person is how a changed key is accepted.
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/confirm_pictures.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/contact_models.dart';
import 'package:tijori/state/app_state.dart';

import 'fake_tijori_server.dart';

const _password = 'Correct-Horse-Battery-42';

Future<(AppState, FakeTijoriServer, String)> _setUp() async {
  final asha = await CryptoService().generateKeyPair();
  final ashaKey = base64Encode((await asha.extractPublicKey()).bytes);
  final server = FakeTijoriServer(friendPublicKey: ashaKey);
  final app = AppState(
    api: ApiClient(baseUrl: 'http://test', client: server.client),
    crypto: CryptoService(),
    store: SecureStore(),
  );
  var s = await app.startSignup(
    displayName: 'Pournima',
    email: 'p@example.com',
    mobile: '+919800000000',
    password: _password,
  );
  s = await app.verifySignupCode(s, 'email', '123456');
  s = await app.verifySignupCode(s, 'mobile', '654321');
  await app.completeSignup(s);
  await app.createFamily('Dhonde');
  await app.loadContacts();
  return (app, server, ashaKey);
}

ContactItem _asha(AppState app) => app.contacts.single;

Future<String> _myKey(AppState app) async =>
    (await app.store.readAccountPublicKey())!;

/// What Asha's own phone shows: her key, and the key her phone has for me.
String _ashaQr(String ashaKey, String keyForMe, {String user = 'u2'}) =>
    jsonEncode({'t': 'tijori-confirm-v1', 'u': user, 'k': ashaKey, 'p': keyForMe});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('both phones get the same 4 pictures; another key, other pictures',
      () async {
    final a = base64Encode(List.filled(32, 1));
    final b = base64Encode(List.filled(32, 2));
    final ab = await CryptoService.confirmPictureIndexes(a, b);
    expect(ab, hasLength(4));
    expect(ab.every((i) => i >= 0 && i < confirmPictures.length), isTrue);
    expect(await CryptoService.confirmPictureIndexes(b, a), ab);
    expect(await CryptoService.confirmPictureIndexes(
            a, base64Encode(List.filled(32, 3))),
        isNot(ab));
    expect(confirmPictures, hasLength(64));
    expect({for (final p in confirmPictures) p.emoji}, hasLength(64));
    expect({for (final p in confirmPictures) p.english}, hasLength(64));
  });

  test("scanning Asha's code confirms her; the app's pictures match hers",
      () async {
    final (app, _, ashaKey) = await _setUp();
    final asha = _asha(app);
    expect(app.confirmStateOf(asha), ConfirmState.notConfirmed);
    expect(app.familyConfirmed, (0, 1));

    final mine = await _myKey(app);
    final onMyPhone = await app.confirmPicturesWith(asha);
    final onHers = [
      for (final i in await CryptoService.confirmPictureIndexes(ashaKey, mine))
        confirmPictures[i],
    ];
    expect(onMyPhone, onHers);

    // My code carries my key and the key I have for her.
    final myQr = jsonDecode(app.confirmQrFor(asha)) as Map;
    expect((myQr['k'], myQr['p']), (mine, ashaKey));

    expect(await app.checkConfirmQr(asha, _ashaQr(ashaKey, mine)), isTrue);
    expect(app.confirmStateOf(asha), ConfirmState.confirmed);
    expect(app.confirmations['u2']!.how, 'in person');
    expect(app.familyConfirmed, (1, 1));
  });

  test("a code that doesn't match pauses sharing; someone else's is ignored",
      () async {
    final (app, _, ashaKey) = await _setUp();
    final asha = _asha(app);
    // Not her code: nothing changes.
    await expectLater(
        app.checkConfirmQr(asha, _ashaQr(ashaKey, await _myKey(app), user: 'u9')),
        throwsFormatException);
    await expectLater(app.checkConfirmQr(asha, 'hello'), throwsFormatException);
    expect(app.confirmStateOf(asha), ConfirmState.notConfirmed);

    // Her phone has a different key for me: the server swapped mine.
    final swapped = base64Encode(List.filled(32, 8));
    expect(await app.checkConfirmQr(asha, _ashaQr(ashaKey, swapped)), isFalse);
    expect(app.confirmStateOf(asha), ConfirmState.paused);
    await expectLater(
        app.shareRecord(
            record: await app.createRecord(
                categoryId: 'insurance',
                subtype: 'Health',
                title: 'Home cover',
                fieldValues: const {'Insurer': 'HDFC Ergo'}),
            email: FakeTijoriServer.friendEmail,
            fieldKeys: const ['Insurer']),
        throwsA(isA<StateError>()));
  });

  test('a pause is remembered after signing in again', () async {
    final (app, server, ashaKey) = await _setUp();
    await app.checkConfirmQr(
        _asha(app), _ashaQr(ashaKey, base64Encode(List.filled(32, 8))));
    await app.logout();
    final again = AppState(
      api: ApiClient(baseUrl: 'http://test', client: server.client),
      crypto: CryptoService(),
      store: SecureStore(),
    );
    await again.login(email: 'p@example.com', password: _password);
    await again.loadContacts();
    expect(again.confirmStateOf(_asha(again)), ConfirmState.paused);
  });

  test('a changed key is accepted only after confirming in person', () async {
    final (app, server, oldKey) = await _setUp();
    final mine = await _myKey(app);
    await app.checkConfirmQr(_asha(app), _ashaQr(oldKey, mine));

    // Asha reset her account: a new key.
    final fresh = await Ed25519().newKeyPair(); // any 32 bytes will do
    final newKey = base64Encode((await fresh.extractPublicKey()).bytes);
    server.friendPublicKey = newKey;
    await app.loadContacts();
    final asha = _asha(app);
    expect(app.confirmStateOf(asha), ConfirmState.paused);
    expect(app.changedKeys.keys, contains('user:u2'));

    // A server that hands out a key her phone doesn't have stays paused.
    expect(await app.checkConfirmQr(asha, _ashaQr(oldKey, mine)), isFalse);
    expect(app.confirmStateOf(asha), ConfirmState.paused);

    // Her phone shows the new key: confirmed, and it's used from now on.
    expect(await app.checkConfirmQr(asha, _ashaQr(newKey, mine)), isTrue);
    expect(app.confirmStateOf(asha), ConfirmState.confirmed);
    expect(app.changedKeys, isEmpty);
    expect(await app.store.readPinnedKey('user:u2'), newKey);
    await app.loadContacts();
    expect(app.confirmStateOf(_asha(app)), ConfirmState.confirmed);
  });

  test('on a call: "they match" confirms', () async {
    final (app, _, _) = await _setUp();
    await app.markConfirmed(_asha(app), how: 'on a call');
    expect(app.confirmStateOf(_asha(app)), ConfirmState.confirmed);
    expect(app.confirmations['u2']!.how, 'on a call');
  });

  test('the first share asks once', () async {
    final (app, _, _) = await _setUp();
    expect((await app.askBeforeSharingWith('ASHA@example.com'))?.userId, 'u2');
    expect(await app.askBeforeSharingWith('asha@example.com'), isNull);
    expect(await app.askBeforeSharingWith('nobody@example.com'), isNull);
  });

  test('asking her to open Tijori sends one request', () async {
    final (app, server, _) = await _setUp();
    await app.requestConfirmation(_asha(app));
    expect(server.requests.where((r) => r.path.endsWith('/confirm-request')),
        hasLength(1));
  });
}
