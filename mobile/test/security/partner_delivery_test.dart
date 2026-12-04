// ADR-017 slice 1 through the app's real code: a partner's v2 delivery with
// a file is opened on the phone and saved as the user's own record and file
// (nothing of the partner's ciphertext is kept); a failed file leaves
// nothing half-saved; connection answers carry the exact notice.
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/consent_models.dart';
import 'package:tijori/models/inbox_models.dart';
import 'package:tijori/models/partner_models.dart';
import 'package:tijori/state/app_state.dart';

import 'fake_tijori_server.dart';

const _deliveryId = '0123456789abcdef0123456789abcdef';
const _fileId = 'fedcba9876543210fedcba9876543210';

Future<(AppState, FakeTijoriServer)> _signedUp() async {
  final crypto = CryptoService();
  final server = FakeTijoriServer(
      friendPublicKey: base64Encode(
          (await (await crypto.generateKeyPair()).extractPublicKey()).bytes));
  final app = AppState(
    api: ApiClient(baseUrl: 'http://test', client: server.client),
    crypto: crypto,
    store: SecureStore(),
  );
  var session = await app.startSignup(
    displayName: 'Riya',
    email: 'riya@example.com',
    mobile: '+919800000000',
    password: 'Correct-Horse-Battery-42',
  );
  session = await app.verifySignupCode(session, 'email', '123456');
  session = await app.verifySignupCode(session, 'mobile', '654321');
  await app.completeSignup(session);
  await app.createFamily('Kapoor');
  return (app, server);
}

/// What a partner sends: one detail and one PDF, sealed with a key of its
/// own (envelope v2, bound to this delivery).
Future<InboxItem> _delivery(AppState app, FakeTijoriServer server,
    {bool withFileContent = true}) async {
  final crypto = app.crypto;
  final partner = await crypto.generateKeyPair();
  final me = SimplePublicKey(
      base64Decode((await app.store.readAccountPublicKey())!),
      type: KeyPairType.x25519);
  Future<SealedBytes> seal(List<int> data, String context) =>
      crypto.encryptBytes(
          data: data,
          context: context,
          recipientPublicKey: me,
          senderKeyPair: partner);

  final field = await seal(utf8.encode('123456789012345'),
      SealContext.deliveryField(_deliveryId, 'Acknowledgement no.'));
  final name = await seal(utf8.encode('ITR-V.pdf'),
      SealContext.deliveryFile(_deliveryId, _fileId, 'name'));
  final content = await seal(utf8.encode('%PDF-1.4 itr'),
      SealContext.deliveryFile(_deliveryId, _fileId, 'content'));
  if (withFileContent) {
    server.deliveryFiles['$_deliveryId/$_fileId'] = content.toJson();
  }
  return InboxItem(
    id: _deliveryId,
    partnerName: 'ABC & Co.',
    partnerKind: 'ca',
    category: 'insurance',
    subtype: '',
    title: 'ITR acknowledgement',
    createdAt: DateTime(2026, 12, 1),
    expiresAt: DateTime(2026, 12, 31),
    fields: [
      EncryptedField(
        fieldKey: 'Acknowledgement no.',
        ciphertext: field.ciphertext,
        nonce: field.nonce,
        wrappedDek: field.wrappedDek,
        keyVersion: 2,
      ),
    ],
    partnerCategories: const ['insurance'],
    connected: true,
    files: [
      DeliveryFile(
        id: _fileId,
        kind: 'document',
        mimeType: 'application/pdf',
        sizeBytes: 12,
        name: name,
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('the connect notice has the fingerprint the server knows', () async {
    // backend/app/services/consent_ledger.py NOTICES["partner_connect"]
    expect(await noticeHash(partnerConnectNotice),
        'eec0be0ee84b88ae4196fab6a9bbf4e0dcc8a38e9516c68618be383d5a8d0ead');
  });

  test('approving saves details and files as my own, then closes it',
      () async {
    final (app, server) = await _signedUp();
    final item = await _delivery(app, server);

    expect(await app.openDeliveryFields(item.fields, deliveryId: item.id),
        {'Acknowledgement no.': '123456789012345'});
    expect(await app.openDeliveryFileName(item, item.files.single), 'ITR-V.pdf');

    final record = await app.acceptDelivery(item, categoryId: 'insurance');

    // The detail is now my own v2 value, bound to the new record.
    expect(await app.decryptRecord(record),
        {'Acknowledgement no.': '123456789012345'});
    expect(base64Decode(record.fields.single.wrappedDek)[0], 2);

    // The file was re-sealed on the phone and uploaded as a normal file.
    final files = await app.loadAttachments(record.id, record: record);
    expect(files.single.name, 'ITR-V.pdf');
    expect(utf8.decode(await app.downloadAttachment(files.single)),
        '%PDF-1.4 itr');
    final uploaded = server.attachments.values.single;
    expect((uploaded['content'] as Map)['ciphertext'],
        isNot(server.deliveryFiles['$_deliveryId/$_fileId']!['ciphertext']));

    expect(server.inboxAccepts.single,
        {'family_id': 'f1', 'record_id': record.id});
  });

  test('a file that fails leaves nothing half-saved', () async {
    final (app, server) = await _signedUp();
    final item = await _delivery(app, server, withFileContent: false);

    await expectLater(app.acceptDelivery(item), throwsA(anything));
    expect(server.inboxAccepts, isEmpty);
    expect(server.deletedRecords, hasLength(1));
  });

  test('connection answers carry the notice version and fingerprint',
      () async {
    final (app, server) = await _signedUp();
    server.partnerConnections.add({
      'id': 'pc1',
      'partner_id': 'p1',
      'partner_name': 'ABC & Co.',
      'partner_kind': 'ca',
      'categories': ['tax', 'investments'],
      'status': 'pending',
      'requested_at': '2026-12-01T10:00:00Z',
      'decided_at': null,
    });

    final list = await app.loadPartnerConnections();
    expect(list.single.isPending, isTrue);
    expect(list.single.kindLabel, 'Chartered accountant');

    final after = await app.decidePartnerConnection('pc1', 'accept');
    expect(after.isActive, isTrue);
    final (id, action, body) = server.partnerDecisions.single;
    expect((id, action), ('pc1', 'accept'));
    expect(body, {
      'notice_version': partnerConnectNoticeVersion,
      'notice_hash':
          'eec0be0ee84b88ae4196fab6a9bbf4e0dcc8a38e9516c68618be383d5a8d0ead',
    });
  });
}
