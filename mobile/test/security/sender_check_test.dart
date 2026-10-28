// ADR-005 F2 through the app's real code: values must come from the right
// person and sit in the right place; a server that swaps a family member's
// key is caught; vendor deliveries become the user's own v2 values.
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/inbox_models.dart';
import 'package:tijori/state/app_state.dart';

import 'fake_tijori_server.dart';

const _password = 'Correct-Horse-Battery-42';

Future<(AppState, FakeTijoriServer, SimpleKeyPair)> _signedUp() async {
  final crypto = CryptoService();
  final asha = await crypto.generateKeyPair();
  final server = FakeTijoriServer(
      friendPublicKey: base64Encode((await asha.extractPublicKey()).bytes));
  final app = AppState(
    api: ApiClient(baseUrl: 'http://test', client: server.client),
    crypto: crypto,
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
  return (app, server, asha);
}

Future<String> _myKey(AppState app) async =>
    (await app.store.readAccountPublicKey())!;

/// A record Asha owns, with one detail sealed by [writer] for me.
Future<Map<String, dynamic>> _ashaRecord(
  AppState app, {
  required String id,
  required SimpleKeyPair writer,
  required String ownerKeyB64,
  String fieldKey = 'Nominee',
}) async {
  final mine = SimplePublicKey(base64Decode(await _myKey(app)),
      type: KeyPairType.x25519);
  final f = await app.crypto.encryptField(
    recordId: id,
    fieldKey: fieldKey,
    plaintext: 'Asha Dhonde',
    recipientPublicKey: mine,
    senderKeyPair: writer,
  );
  return {
    'id': id,
    'family_id': 'f1',
    'category': 'insurance',
    'subtype_meta': 'Health',
    'title_meta': "Asha's cover",
    'owner_user_id': 'u2',
    'owner_name': 'Asha',
    'owner_public_key': ownerKeyB64,
    'fields': [f.toJson()],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('new values are v2 and bound to a record ID made on the phone',
      () async {
    final (app, server, _) = await _signedUp();
    final record = await app.createRecord(
      categoryId: 'insurance',
      subtype: 'Health',
      title: 'Home cover',
      fieldValues: const {'Insurer': 'HDFC Ergo Optima'},
    );
    final sent = jsonDecode(server.requests
        .lastWhere((r) => r.label == 'POST /records')
        .body) as Map<String, dynamic>;
    expect(sent['id'], matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(record.id, sent['id']);
    final wrapped =
        base64Decode((sent['fields'] as List).single['wrapped_dek'] as String);
    expect((wrapped.length, wrapped[0]), (93, 2));
    expect(await app.decryptRecord(record), {'Insurer': 'HDFC Ergo Optima'});
  });

  test("a shared record opens only as written by its owner", () async {
    final (app, server, asha) = await _signedUp();
    final ashaKey = server.friendPublicKey;

    server.addRecord(await _ashaRecord(app,
        id: 'a1', writer: asha, ownerKeyB64: ashaKey));
    expect(await app.openSharedRecord('a1'), {'Nominee': 'Asha Dhonde'});

    // The server plants a value written by someone else into her record.
    final stranger = await app.crypto.generateKeyPair();
    server.addRecord(await _ashaRecord(app,
        id: 'a2', writer: stranger, ownerKeyB64: ashaKey));
    expect(await app.openSharedRecord('a2'),
        {'Nominee': AppState.unreadableValue});

    // Or moves her value to another record.
    final moved = await _ashaRecord(app,
        id: 'a1', writer: asha, ownerKeyB64: ashaKey);
    server.addRecord({...moved, 'id': 'a3'});
    expect(await app.openSharedRecord('a3'),
        {'Nominee': AppState.unreadableValue});
    expect(app.changedKeys, isEmpty);
  });

  test("a family member's key swapped by the server is caught", () async {
    final (app, server, asha) = await _signedUp();
    final record = await app.createRecord(
      categoryId: 'insurance',
      subtype: 'Health',
      title: 'Home cover',
      fieldValues: const {'Insurer': 'HDFC Ergo Optima'},
    );
    // First share: Asha's key is remembered.
    await app.shareRecord(
        record: record,
        email: FakeTijoriServer.friendEmail,
        fieldKeys: const ['Insurer']);
    final realAsha = server.friendPublicKey;

    // The server now hands out its own key as Asha's.
    final fake = await app.crypto.generateKeyPair();
    server.friendPublicKey =
        base64Encode((await fake.extractPublicKey()).bytes);
    final sharesBefore =
        server.requests.where((r) => r.label == 'POST /shares').length;
    await expectLater(
      app.shareRecord(
          record: record,
          email: FakeTijoriServer.friendEmail,
          fieldKeys: const ['Insurer']),
      throwsA(isA<StateError>()
          .having((e) => e.message, 'message', contains('has changed'))),
    );
    expect(server.requests.where((r) => r.label == 'POST /shares').length,
        sharesBefore, reason: 'nothing may be shared with the swapped key');
    expect(app.changedKeys.keys, contains('user:u2'));

    // Her records are no longer shown either, even ones she really wrote.
    server.addRecord(await _ashaRecord(app,
        id: 'a1', writer: asha, ownerKeyB64: server.friendPublicKey));
    expect(await app.openSharedRecord('a1'),
        {'Nominee': AppState.unreadableValue});
    expect(realAsha, isNot(server.friendPublicKey));
  });

  test('a vendor delivery becomes my own v2 record; no ciphertext is copied',
      () async {
    final (app, server, _) = await _signedUp();
    // Sealed by a vendor's own key in the published v1 envelope.
    final vendor = await app.crypto.generateKeyPair();
    final mine = SimplePublicKey(base64Decode(await _myKey(app)),
        type: KeyPairType.x25519);
    final aead = AesGcm.with256bits();
    final dek = await aead.newSecretKey();
    final box =
        await aead.encrypt(utf8.encode('Sale deed - Flat 1203'), secretKey: dek);
    final kek = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: await X25519()
          .sharedSecretKey(keyPair: vendor, remotePublicKey: mine),
      info: utf8.encode('tijori-dek-wrap-v1'),
      nonce: utf8.encode('tijori'),
    );
    final wrap = await aead.encrypt(await dek.extractBytes(), secretKey: kek);
    final field = EncryptedField(
      fieldKey: 'Document name',
      ciphertext: base64Encode([...box.cipherText, ...box.mac.bytes]),
      nonce: base64Encode(box.nonce),
      wrappedDek: base64Encode([
        ...(await vendor.extractPublicKey()).bytes,
        ...wrap.nonce,
        ...wrap.cipherText,
        ...wrap.mac.bytes,
      ]),
      keyVersion: 1,
    );
    final item = InboxItem(
      id: 'd1',
      partnerName: 'Skyline Builders',
      partnerKind: 'builder',
      category: 'insurance',
      subtype: 'Health',
      title: 'Flat 1203',
      createdAt: DateTime(2026, 10, 27),
      expiresAt: DateTime(2026, 11, 27),
      fields: [field],
    );

    expect(await app.openDeliveryFields(item.fields),
        {'Document name': 'Sale deed - Flat 1203'});

    final record = await app.acceptDelivery(item);
    expect(await app.decryptRecord(record),
        {'Document name': 'Sale deed - Flat 1203'});
    final created = record.fields.single;
    expect(base64Decode(created.wrappedDek)[0], 2);
    expect(created.ciphertext, isNot(field.ciphertext));
    expect(server.inboxAccepts.single,
        {'family_id': 'f1', 'record_id': record.id});
  });
}
