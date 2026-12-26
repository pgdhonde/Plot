// ADR-023 Addendum B through the app's real code: a firm sends a large file
// into the inbox in chunks. The phone opens it chunk by chunk with the
// account key, refuses it if any chunk fails, and on approval re-seals it
// chunk by chunk under the new record with a fresh key (the whole file is
// never in memory). Approval stops before anything is made when the files
// don't fit in the plan.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/core/stream_cipher.dart';
import 'package:tijori/models/inbox_models.dart';
import 'package:tijori/state/app_state.dart';

import 'security/fake_tijori_server.dart';

const _mb = 1 << 20;
const _deliveryId = '0123456789abcdef0123456789abcdef';
const _fileId = 'fedcba9876543210fedcba9876543210';

Uint8List _data(int n) =>
    Uint8List.fromList([for (var i = 0; i < n; i++) (i * 31 + 7) & 0xFF]);

String _hex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// The inbox chunk downloads, the record chunk uploads and /plan in front of
/// [FakeTijoriServer] (which answers everything else).
class _Server {
  _Server(this.server);
  final FakeTijoriServer server;

  /// Delivered chunks, by "<delivery>/<file>".
  final delivered = <String, List<Uint8List>>{};

  /// GET /plan; null answers 404 (no plans on the server).
  Map<String, dynamic>? plan;

  final calls = <(String, String)>[];
  final starts = <Map<String, dynamic>>[];
  final uploaded = <String, List<Uint8List?>>{}; // attachment id -> chunks
  final _sessions = <String, Map<String, dynamic>>{};
  var _n = 0;

  http.Client get client => MockClient(_handle);

  Future<http.Response> _handle(http.Request req) async {
    final path = req.url.path.replaceFirst('/api/v1', '');
    final seg = path.split('/').where((s) => s.isNotEmpty).toList();
    calls.add((req.method, path));
    http.Response json(Object body, [int status = 200]) =>
        http.Response(jsonEncode(body), status,
            headers: {'content-type': 'application/json'});

    if (req.method == 'GET' && path == '/plan') {
      return plan == null ? json({'detail': 'not found'}, 404) : json(plan!);
    }
    // /inbox/<delivery>/files/<file>/chunks/<n>
    if (req.method == 'GET' &&
        seg.length == 6 &&
        seg[0] == 'inbox' &&
        seg[4] == 'chunks') {
      final got = delivered['${seg[1]}/${seg[3]}'];
      final i = int.parse(seg[5]);
      if (got == null || i >= got.length) return json({'detail': 'nf'}, 404);
      return http.Response.bytes(got[i], 200);
    }
    if (req.method == 'POST' &&
        seg.length == 4 &&
        seg[0] == 'records' &&
        seg[3] == 'uploads') {
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      starts.add(b);
      final id = 'u${++_n}';
      final size = b['size_bytes'] as int;
      _sessions[id] = {...b, 'record_id': seg[1]};
      uploaded[b['id'] as String] = List.filled(streamChunkCount(size), null);
      return json({
        'upload_id': id,
        'attachment_id': b['id'],
        'chunk_size': _mb,
        'chunk_count': streamChunkCount(size),
        'received': <int>[],
        'expires_at': '2026-12-27T00:00:00Z',
      }, 201);
    }
    if (seg.length >= 3 && seg[0] == 'attachments' && seg[1] == 'uploads') {
      final s = _sessions[seg[2]];
      if (s == null) return json({'detail': 'not found'}, 404);
      final att = s['id'] as String;
      final size = s['size_bytes'] as int;
      if (req.method == 'PUT' && seg.length == 5) {
        final i = int.parse(seg[4]);
        expect(req.bodyBytes.length, streamCipherChunkLength(size, i));
        uploaded[att]![i] = Uint8List.fromList(req.bodyBytes);
        return http.Response('', 204);
      }
      if (req.method == 'POST' && seg.length == 4) {
        if (uploaded[att]!.any((c) => c == null)) {
          return json({'detail': 'missing chunks'}, 409);
        }
        final out = {
          'id': att,
          'record_id': s['record_id'],
          'kind': s['kind'],
          'mime_type': s['mime_type'],
          'size_bytes': size,
          'name': s['name'],
          'content': {'wrapped_dek': s['content_wrapped_dek']},
          'created_at': '2026-12-26T10:00:00Z',
          'key_version': 2,
          'content_format': 'stream-v1',
          'chunk_size': _mb,
          'chunk_count': streamChunkCount(size),
          'stream_header': s['stream_header'],
        };
        server.attachments[att] = out;
        _sessions.remove(seg[2]);
        return json(
            {...out, 'content_wrapped_dek': s['content_wrapped_dek']}, 201);
      }
      if (req.method == 'DELETE') {
        _sessions.remove(seg[2]);
        return http.Response('', 204);
      }
    }
    // Reading the record's new chunked file back.
    if (req.method == 'GET' &&
        seg.length >= 3 &&
        seg[0] == 'attachments' &&
        uploaded.containsKey(seg[1])) {
      final a = server.attachments[seg[1]]!;
      final stored = uploaded[seg[1]]!;
      if (seg[2] == 'content') {
        return json({
          'id': a['id'],
          'content': null,
          'key_version': 2,
          'content_format': 'stream-v1',
          'content_wrapped_dek': (a['content'] as Map)['wrapped_dek'],
          'chunk_size': _mb,
          'chunk_count': stored.length,
          'stream_header': a['stream_header'],
        });
      }
      if (seg[2] == 'chunks') {
        return http.Response.bytes(stored[int.parse(seg[3])]!, 200);
      }
    }
    final forwarded = http.Request(req.method, req.url)
      ..headers.addAll(req.headers)
      ..bodyBytes = req.bodyBytes;
    return http.Response.fromStream(await server.client.send(forwarded));
  }
}

Future<(AppState, _Server)> _signedUp() async {
  final crypto = CryptoService();
  final server = FakeTijoriServer(
      friendPublicKey: base64Encode(
          (await (await crypto.generateKeyPair()).extractPublicKey()).bytes));
  final s = _Server(server);
  final app = AppState(
    api: ApiClient(baseUrl: 'http://test', client: s.client),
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
  return (app, s);
}

/// What the firm does: a fresh file key, the file sealed in chunks under
/// this delivery's context, the key wrapped (v2) to the customer with a
/// one-time key of its own. [swap] sends chunks 0 and 1 swapped.
Future<InboxItem> _delivery(AppState app, _Server s, Uint8List data,
    {bool swap = false}) async {
  final crypto = app.crypto;
  final firm = await crypto.generateKeyPair();
  final me = SimplePublicKey(
      base64Decode((await app.store.readAccountPublicKey())!),
      type: KeyPairType.x25519);
  final name = await crypto.encryptBytes(
      data: utf8.encode('sale-deed.pdf'),
      context: SealContext.deliveryFile(_deliveryId, _fileId, 'name'),
      recipientPublicKey: me,
      senderKeyPair: firm);
  final started = await crypto.startStreamFile(
      context: SealContext.deliveryFile(_deliveryId, _fileId, 'content'),
      recipientPublicKey: me,
      senderKeyPair: firm);
  final count = streamChunkCount(data.length);
  final chunks = <Uint8List>[
    for (var i = 0; i < count; i++)
      await started.sealer.sealNext(
          Uint8List.sublistView(data, i * _mb,
              (i + 1) * _mb > data.length ? data.length : (i + 1) * _mb),
          last: i == count - 1),
  ];
  if (swap) {
    final first = chunks[0];
    chunks[0] = chunks[1];
    chunks[1] = first;
  }
  s.delivered['$_deliveryId/$_fileId'] = chunks;
  return InboxItem.fromJson({
    'id': _deliveryId,
    'partner_name': 'ABC Builders',
    'partner_kind': 'builder',
    'category': 'insurance',
    'subtype_meta': '',
    'title_meta': 'Flat handover',
    'status': 'pending',
    'created_at': '2026-12-26T10:00:00Z',
    'expires_at': '2027-01-25T10:00:00Z',
    'fields': const [],
    'partner_id': 'p1',
    'partner_categories': const ['insurance'],
    'connected': true,
    'files': [
      {
        'id': _fileId,
        'kind': 'document',
        'mime_type': 'application/pdf',
        'size_bytes': data.length,
        'name': name.toJson(),
        'content_format': 'stream-v1',
        'chunk_size': _mb,
        'chunk_count': count,
        'stream_header': base64Encode(started.sealer.header),
        'content_wrapped_dek': started.wrappedDek,
      },
    ],
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('the inbox reads a chunked file and opens it chunk by chunk', () async {
    final (app, s) = await _signedUp();
    final data = _data(2 * _mb + 777);
    final item = await _delivery(app, s, data);
    final file = item.files.single;
    expect(file.isStream, isTrue);
    expect(file.chunkCount, 3);

    final pieces = <int>[];
    final progress = <double>[];
    await app.downloadDeliveryStream(item, file, (p) async => pieces.add(p.length),
        onProgress: progress.add);
    expect(pieces, [_mb, _mb, 777]);
    expect(progress.last, 1.0);
    expect(await app.downloadDeliveryFile(item, file), data);
    // Never the whole-file content route for it.
    expect(s.calls.where((c) => c.$2.endsWith('/content')), isEmpty);
  });

  test('chunks in the wrong order are refused', () async {
    final (app, s) = await _signedUp();
    final item = await _delivery(app, s, _data(2 * _mb + 1), swap: true);
    await expectLater(
        app.downloadDeliveryFile(item, item.files.single), throwsA(anything));
  });

  test('a shortened chunk count is refused', () async {
    final (app, s) = await _signedUp();
    final item = await _delivery(app, s, _data(2 * _mb + 1));
    final f = item.files.single;
    final short = DeliveryFile(
      id: f.id,
      kind: f.kind,
      mimeType: f.mimeType,
      sizeBytes: f.sizeBytes,
      name: f.name,
      contentFormat: f.contentFormat,
      chunkCount: 2,
      streamHeader: f.streamHeader,
      contentWrappedDek: f.contentWrappedDek,
    );
    await expectLater(app.downloadDeliveryFile(item, short), throwsA(anything));
  });

  test('approving re-seals a large file chunk by chunk under the record',
      () async {
    final (app, s) = await _signedUp();
    final data = _data(_mb * 10 + 4096); // over the 10 MB whole-file limit
    final item = await _delivery(app, s, data);

    final record = await app.acceptDelivery(item, categoryId: 'insurance');

    final start = s.starts.single;
    expect(start['size_bytes'], data.length);
    expect(start['chunk_size'], _mb);
    final att = start['id'] as String;
    // New chunks, under the record's context with a new key: none is the
    // firm's chunk, and the record file opens to the same bytes.
    final firm = s.delivered['$_deliveryId/$_fileId']!;
    final mine = s.uploaded[att]!.cast<Uint8List>();
    expect(mine.length, firm.length);
    for (var i = 0; i < mine.length; i++) {
      expect(_hex(mine[i]), isNot(_hex(firm[i])));
    }
    expect(start['content_wrapped_dek'], isNot(item.files.single.contentWrappedDek));
    final files = await app.loadAttachments(record.id, record: record);
    expect(files.single.name, 'sale-deed.pdf');
    final back = BytesBuilder();
    await app.downloadStreamAttachment(files.single, (p) async => back.add(p));
    expect(back.takeBytes(), data);
    expect(s.server.inboxAccepts.single,
        {'family_id': 'f1', 'record_id': record.id});
    // No whole-file upload for it.
    expect(s.calls.where((c) => c == ('POST', '/records/${record.id}/attachments')),
        isEmpty);
  });

  test('a tampered large file leaves nothing half-saved', () async {
    final (app, s) = await _signedUp();
    final item = await _delivery(app, s, _data(_mb * 10 + 1), swap: true);
    await expectLater(app.acceptDelivery(item), throwsA(anything));
    expect(s.server.inboxAccepts, isEmpty);
    expect(s.server.deletedRecords, hasLength(1));
  });

  test('approval stops before anything is made when the plan has no room',
      () async {
    final (app, s) = await _signedUp();
    final item = await _delivery(app, s, _data(2 * _mb));
    s.plan = {
      'enforced': true,
      'plan': 'base',
      'state': 'active',
      'usage': {'storage_bytes': 99 * _mb},
    };
    await expectLater(app.acceptDelivery(item),
        throwsA(isA<DeliveryNoRoom>().having((e) => e.message, 'message',
            contains('100 MB'))));
    expect(s.calls.where((c) => c.$1 == 'POST' && c.$2 == '/records'), isEmpty);
    expect(s.server.inboxAccepts, isEmpty);

    // A plan without files at all.
    s.plan = {'enforced': true, 'plan': 'free', 'state': 'active', 'usage': {}};
    await expectLater(app.acceptDelivery(item),
        throwsA(isA<DeliveryNoRoom>().having((e) => e.message, 'message',
            contains("doesn't include files"))));
  });

  // The large delivered file test values published in PARTNER_API.md
  // ("Large deliveries"), made by backend/tools/partner_send.py
  // delivery_test_values(). The app must open them with the customer test
  // key, and refuse the published failing cases.
  group('large deliveries, published test values', () {
    final v = jsonDecode(
            File('../backend/tests/fixtures/stream_v1_delivery_vectors.json')
                .readAsStringSync()) as Map<String, dynamic>;
    List<int> hex(String h) => [
          for (var i = 0; i < h.length; i += 2)
            int.parse(h.substring(i, i + 2), radix: 16)
        ];
    Uint8List plain(int n) =>
        Uint8List.fromList([for (var i = 0; i < n; i++) (i * 7 + 3) & 0xff]);
    Future<String> sha(List<int> b) async => _hex((await Sha256().hash(b)).bytes);
    final customer = SimpleKeyPairData(
      hex(v['customer_private_key_hex'] as String),
      publicKey: SimplePublicKey(
          base64Decode(v['customer_public_key'] as String),
          type: KeyPairType.x25519),
      type: KeyPairType.x25519,
    );
    final context = v['context'] as String;
    final header = base64Decode(v['stream_header'] as String);
    final crypto = CryptoService();

    Future<List<Uint8List>> sealed(int size) async {
      final sealer = await StreamSealer.create(
        dek: SecretKey(hex(v['dek_hex'] as String)),
        context: context,
        salt: List.filled(32, 0x0c),
        prefix: List.filled(7, 0x0d),
      );
      final data = plain(size);
      final count = streamChunkCount(size);
      return [
        for (var i = 0; i < count; i++)
          await sealer.sealNext(
              Uint8List.sublistView(
                  data, i * _mb, (i + 1) * _mb > size ? size : (i + 1) * _mb),
              last: i == count - 1),
      ];
    }

    Future<StreamOpener> opener([String? ctx]) =>
        crypto.openUnverifiedDeliveryStream(
          wrappedDek: v['content_wrapped_dek'] as String,
          header: header,
          context: ctx ?? context,
          recipientKeyPair: customer,
        );

    test('the app names the place the same way', () {
      expect(
          SealContext.deliveryFile(
              v['delivery_id'] as String, v['file_id'] as String, 'content'),
          context);
    });

    for (final c in (v['cases'] as List).cast<Map<String, dynamic>>()) {
      test('size ${c['size']}: the customer key opens it', () async {
        final chunks = await sealed(c['size'] as int);
        expect([for (final x in chunks) await sha(x)], c['chunk_sha256']);
        final o = await opener();
        final out = BytesBuilder();
        for (var i = 0; i < chunks.length; i++) {
          out.add(await o.openNext(chunks[i], last: i == chunks.length - 1));
        }
        o.ensureFinished();
        expect(await sha(out.takeBytes()), c['plain_sha256']);
      });
    }

    test('every published failing case fails', () async {
      final big = (v['cases'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((c) => (c['chunk_count'] as int) > 2);
      final chunks = await sealed(big['size'] as int);
      Future<void> open(List<Uint8List> cs, {int? count}) async {
        final o = await opener();
        final n = count ?? cs.length;
        for (var i = 0; i < cs.length; i++) {
          await o.openNext(cs[i], last: i == n - 1);
        }
        o.ensureFinished();
      }

      // Chunks 0 and 1 swapped.
      await expectLater(
          open([chunks[1], chunks[0], ...chunks.skip(2)]), throwsA(anything));
      // The last chunk left out.
      await expectLater(
          open(chunks.sublist(0, chunks.length - 1), count: chunks.length),
          throwsA(anything));
      // Another file id: the key doesn't open.
      await expectLater(
          opener(context.replaceFirst('0123456789abcdef', 'ffffffffffffffff')),
          throwsA(anything));
      // The last chunk opened without the last flag.
      await expectLater(open(chunks, count: chunks.length + 1), throwsA(anything));
      expect((v['must_fail'] as List).length, 4);
    });
  });
}
