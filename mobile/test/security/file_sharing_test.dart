// ADR-013 through the app's real code: sharing a record's files re-wraps
// their keys for the recipient on this phone; a file added later is shared
// with existing recipients; a shared file opens only as written by the
// record's owner.
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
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

Future<SimplePublicKey> _myKey(AppState app) async =>
    SimplePublicKey(base64Decode((await app.store.readAccountPublicKey())!),
        type: KeyPairType.x25519);

/// What Asha's phone would do: open [part] of a file with her own key and
/// the wrapped key the owner made for her.
Future<String> _ashaOpens(AppState app, SimpleKeyPair asha,
    Map<String, dynamic> file, String part, String wrappedForAsha) async {
  final sealed = file[part] as Map<String, dynamic>;
  final bytes = await app.crypto.decryptBytes(
    sealed: SealedBytes(
      ciphertext: sealed['ciphertext'] as String,
      nonce: sealed['nonce'] as String,
      wrappedDek: wrappedForAsha,
    ),
    context: SealContext.attachment(
        file['record_id'] as String, file['id'] as String, part),
    recipientKeyPair: asha,
    senders: [await _myKey(app)],
  );
  return utf8.decode(bytes);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('sharing a record shares the chosen files, re-wrapped for her',
      () async {
    final (app, server, asha) = await _signedUp();
    final record = await app.createRecord(
      categoryId: 'property',
      subtype: 'Flat',
      title: 'Pune flat',
      fieldValues: const {'Address': 'Baner'},
    );
    final deed = await app.uploadAttachment(
        recordId: record.id,
        bytes: utf8.encode('%PDF sale deed'),
        fileName: 'deed.pdf',
        mimeType: 'application/pdf');
    await app.uploadAttachment(
        recordId: record.id,
        bytes: utf8.encode('%PDF private'),
        fileName: 'private.pdf',
        mimeType: 'application/pdf');

    await app.shareRecord(
      record: record,
      email: FakeTijoriServer.friendEmail,
      fieldKeys: const ['Address'],
      files: [deed],
    );

    final grant = server.shares.single;
    expect(grant['attachment_scope'], [deed.id]);
    final wraps = grant['recipient_attachment_wraps'] as Map;
    expect(wraps.keys, [deed.id]);
    final file = server.attachments[deed.id]!;
    expect(
        await _ashaOpens(app, asha, file, 'content',
            wraps[deed.id]['content_wrapped_dek'] as String),
        '%PDF sale deed');
    expect(
        await _ashaOpens(app, asha, file, 'name',
            wraps[deed.id]['name_wrapped_dek'] as String),
        'deed.pdf');
    // Nothing readable reached the server.
    expect(jsonEncode(server.requests.map((r) => r.body).toList()),
        isNot(contains('sale deed')));
  });

  test('a file added later is shared with people who already have access',
      () async {
    final (app, server, asha) = await _signedUp();
    final record = await app.createRecord(
      categoryId: 'property',
      subtype: 'Flat',
      title: 'Pune flat',
      fieldValues: const {'Address': 'Baner'},
    );
    await app.shareRecord(
      record: record,
      email: FakeTijoriServer.friendEmail,
      fieldKeys: const ['Address'],
      files: const [],
    );

    final bill = await app.uploadAttachment(
        recordId: record.id,
        bytes: utf8.encode('%PDF tax bill'),
        fileName: 'bill.pdf',
        mimeType: 'application/pdf');

    expect(app.lastFileShareProblem, isNull);
    final sent = server.shareWraps[bill.id]!.single as Map;
    expect(sent['grant_id'], server.shares.single['id']);
    expect(
        await _ashaOpens(app, asha, server.attachments[bill.id]!, 'content',
            sent['content_wrapped_dek'] as String),
        '%PDF tax bill');
  });

  test('a new file is not shared with a key the server swapped', () async {
    final (app, server, _) = await _signedUp();
    final record = await app.createRecord(
      categoryId: 'property',
      subtype: 'Flat',
      title: 'Pune flat',
      fieldValues: const {'Address': 'Baner'},
    );
    await app.shareRecord(
      record: record,
      email: FakeTijoriServer.friendEmail,
      fieldKeys: const ['Address'],
      files: const [],
    );
    // The server now hands out another key for her.
    final fake = await app.crypto.generateKeyPair();
    server.shares.single['recipient_public_key'] =
        base64Encode((await fake.extractPublicKey()).bytes);

    final bill = await app.uploadAttachment(
        recordId: record.id,
        bytes: utf8.encode('%PDF tax bill'),
        fileName: 'bill.pdf',
        mimeType: 'application/pdf');

    expect(server.shareWraps[bill.id], isNull,
        reason: 'nothing may be wrapped to the swapped key');
    expect(app.lastFileShareProblem, contains('not shared'));
  });

  test("a file shared with me opens only as written by the record's owner",
      () async {
    final (app, server, asha) = await _signedUp();
    final me = await _myKey(app);
    server.addRecord({
      'id': 'a1',
      'family_id': 'f1',
      'category': 'property',
      'subtype_meta': 'Flat',
      'title_meta': "Asha's flat",
      'owner_user_id': 'u2',
      'owner_name': 'Asha',
      'owner_public_key': server.friendPublicKey,
      'fields': <Object>[],
    });
    Future<void> addFile(String id, SimpleKeyPair writer, String text) async {
      Future<Map<String, dynamic>> seal(String part, String value) async =>
          (await app.crypto.encryptBytes(
            data: utf8.encode(value),
            context: SealContext.attachment('a1', id, part),
            recipientPublicKey: me,
            senderKeyPair: writer,
          ))
              .toJson();
      server.attachments[id] = {
        'id': id,
        'record_id': 'a1',
        'kind': 'document',
        'mime_type': 'application/pdf',
        'size_bytes': text.length,
        'name': await seal('name', '$id.pdf'),
        'content': await seal('content', text),
        'created_at': '2026-11-07T10:00:00Z',
      };
    }

    await addFile('f-real', asha, '%PDF from Asha');
    // The server plants a file written by someone else into her record.
    await addFile('f-planted', await app.crypto.generateKeyPair(), '%PDF fake');

    final files = {
      for (final f in await app.loadAttachments('a1')) f.id: f,
    };
    expect(files['f-real']!.name, 'f-real.pdf');
    expect(files['f-planted']!.name, 'Encrypted file');
    expect(utf8.decode(await app.downloadAttachment(files['f-real']!)),
        '%PDF from Asha');
    await expectLater(
        app.downloadAttachment(files['f-planted']!), throwsA(anything));
  });
}
