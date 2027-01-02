// ADR-023 Addendum A2: a file over 10 MB shared with a firm goes in chunks.
// The phone opens the customer's file piece by piece, seals each piece again
// under the share's own context with a fresh key, and wraps that key to the
// firm (or to each assigned staff member). Only the firm can open it.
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
import 'package:tijori/models/attachment_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/models/partner_models.dart';
import 'package:tijori/screens/partner_share_screen.dart';
import 'package:tijori/state/app_state.dart';

final _crypto = CryptoService();
final _x25519 = X25519();
const _mb = 1 << 20;

Uint8List _data(int size) =>
    Uint8List.fromList([for (var i = 0; i < size; i++) (i * 31 + 7) & 0xff]);

/// The customer's file, handed over in pieces of [piece] bytes (the vault
/// gives 1 MiB pieces; odd sizes check the phone cuts them again).
Future<void> Function(Future<void> Function(Uint8List)) _reader(
        Uint8List data, int piece) =>
    (sink) async {
      for (var i = 0; i < data.length; i += piece) {
        await sink(Uint8List.sublistView(
            data, i, i + piece > data.length ? data.length : i + piece));
      }
    };

void main() {
  late List<(String, String)> calls;
  late Map<String, Map<String, dynamic>> started;
  late Map<String, Map<int, Uint8List>> chunks;
  late SimpleKeyPair firm;
  late String firmPub;
  late List<String> formats;
  late int startStatus;
  late int failChunkOnce;
  late SimpleKeyPair customerPair;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    calls = [];
    started = {};
    chunks = {};
    firm = await _x25519.newKeyPair();
    firmPub = base64Encode((await firm.extractPublicKey()).bytes);
    formats = ['whole-v1', 'stream-v1'];
    startStatus = 201;
    failChunkOnce = -1;
  });

  Map<String, dynamic> shareJson(String id, {String status = 'active'}) => {
        'id': id,
        'partner_id': 'p1',
        'partner_name': 'ABC & Co.',
        'category': 'loans',
        'purpose': 'loan_application',
        'access_days': 30,
        'request_id': null,
        'field_count': 0,
        'files_expected': 1,
        'files_received': status == 'active' ? 1 : 0,
        'status': status,
        'created_at': '2026-12-21T10:00:00Z',
        'expires_at': '2027-01-20T10:00:00Z',
        'ended_at': null,
        'access_log': const [],
      };

  Future<AppState> state() async {
    final client = MockClient((req) async {
      final path = req.url.path.replaceFirst('/api/v1', '');
      calls.add((req.method, path));
      final parts = path.split('/');
      if (path == '/partners/p1/key') {
        return http.Response(
            jsonEncode({
              'partner_id': 'p1',
              'public_key': firmPub,
              'key_version': 1,
              'status': 'confirmed',
              'file_formats': formats,
            }),
            200);
      }
      if (path == '/me/partner-shares' && req.method == 'POST') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
            jsonEncode(shareJson(body['id'] as String, status: 'uploading')), 201);
      }
      if (path.endsWith('/files/uploads') && req.method == 'POST') {
        if (startStatus != 201) {
          return http.Response('{"detail":"no"}', startStatus);
        }
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        started[body['id'] as String] = body;
        return http.Response(
            jsonEncode({
              'file_id': body['id'],
              'chunk_size': _mb,
              'chunk_count': streamChunkCount(body['size_bytes'] as int),
              'received': const [],
              'complete': false,
            }),
            201);
      }
      // /me/partner-shares/<share>/files/<file>/chunks/<n>
      if (parts.length == 8 && parts[6] == 'chunks' && req.method == 'PUT') {
        if (int.parse(parts[7]) == failChunkOnce) {
          failChunkOnce = -1; // a server hiccup, once
          return http.Response('{"detail":"busy"}', 503);
        }
        (chunks[parts[5]] ??= {})[int.parse(parts[7])] = req.bodyBytes;
        return http.Response('', 204);
      }
      if (path.endsWith('/complete') && req.method == 'POST') {
        return http.Response(jsonEncode(shareJson(parts[3])), 200);
      }
      return http.Response('{"detail":"not found"}', 404);
    });
    final s = AppState(
      api: ApiClient(baseUrl: 'http://test', client: client),
      crypto: _crypto,
      store: SecureStore(),
    );
    customerPair = await _x25519.newKeyPair();
    await s.debugUseAccountKey(customerPair);
    return s;
  }

  /// What the firm does: open the file key with its private key, then each
  /// chunk in order.
  Future<Uint8List> firmOpens(String shareId, String fileId) async {
    final body = started[fileId]!;
    final context = SealContext.shareFile(shareId, fileId, 'content');
    final opener = await _crypto.openStreamFile(
      wrappedDek: (body['content_key'] as Map)['wrapped_dek'] as String,
      header: base64Decode(body['stream_header'] as String),
      context: context,
      recipientKeyPair: firm,
      senders: [await customerPair.extractPublicKey()],
    );
    final got = chunks[fileId]!;
    final out = BytesBuilder();
    for (var i = 0; i < got.length; i++) {
      out.add(await opener.openNext(got[i]!, last: i == got.length - 1));
    }
    opener.ensureFinished();
    return out.takeBytes();
  }

  test('the firm says whether it reads chunked files', () {
    expect(FirmKey.fromJson({'partner_id': 'p', 'status': 'confirmed'}).acceptsStream,
        isFalse);
    expect(
        FirmKey.fromJson({
          'partner_id': 'p',
          'status': 'confirmed',
          'file_formats': ['whole-v1', 'stream-v1'],
        }).acceptsStream,
        isTrue);
    expect(
        StaffKeys.fromJson({
          'partner_id': 'p',
          'keys': const [],
          'file_formats': ['whole-v1', 'stream-v1'],
        }).acceptsStream,
        isTrue);
  });

  test('a large file is re-sealed in chunks only the firm can open', () async {
    final s = await state();
    final key = await s.loadFirmKey('p1');
    final data = _data(2 * _mb + 4321);
    final info = await s.shareWithPartner(
      firmKey: key,
      category: 'loans',
      purpose: 'loan_application',
      fields: const {},
      files: [
        PartnerShareFileInput.chunked(
          name: 'sale-deed.pdf',
          mimeType: 'application/pdf',
          sizeBytes: data.length,
          // Pieces that don't line up with 1 MiB: the phone cuts again.
          read: _reader(data, 300 * 1024),
        ),
      ],
    );
    expect(info.status, 'active');
    final shareId = calls
        .firstWhere((c) => c.$2.endsWith('/files/uploads'))
        .$2
        .split('/')[3];
    final fileId = started.keys.single;
    final body = started[fileId]!;
    expect(body['size_bytes'], data.length);
    expect(body['chunk_size'], _mb);
    expect(chunks[fileId]!.keys.toList()..sort(), [0, 1, 2]);
    expect(chunks[fileId]![0]!.length, _mb + 16);
    expect(await firmOpens(shareId, fileId), data);

    // The name is sealed to the firm under the share's context, too.
    final name = await _crypto.decryptBytes(
      sealed: SealedBytes.fromJson(body['name'] as Map<String, dynamic>),
      context: SealContext.shareFile(shareId, fileId, 'name'),
      recipientKeyPair: firm,
      senders: [await customerPair.extractPublicKey()],
    );
    expect(utf8.decode(name), 'sale-deed.pdf');
    // Finished once, after the last chunk.
    expect(calls.last, ('POST', '/me/partner-shares/$shareId/files/$fileId/complete'));
    // No whole-file upload for it.
    expect(calls.where((c) => c.$2.endsWith('/files')), isEmpty);
  });

  // The progress panel (large file progress): callbacks only report.
  group('progress', () {
    Future<void> share(AppState s, Uint8List data,
        {void Function(PartnerShareFileInput, double)? onFileProgress,
        void Function(int)? onRetry}) async {
      await s.shareWithPartner(
        firmKey: await s.loadFirmKey('p1'),
        category: 'loans',
        purpose: 'loan_application',
        fields: const {'PAN': 'ABCDE1234F'},
        files: [
          PartnerShareFileInput.chunked(
              name: 'deed.pdf',
              mimeType: 'application/pdf',
              sizeBytes: data.length,
              read: _reader(data, _mb)),
        ],
        onFileProgress: onFileProgress,
        onRetry: onRetry,
      );
    }

    test('goes up with each piece and ends at 100%', () async {
      final s = await state();
      final seen = <double>[];
      await share(s, _data(3 * _mb + 10),
          onFileProgress: (f, done) => seen.add(done));
      expect(seen, [0.25, 0.5, 0.75, 1.0]);
    });

    test('a server hiccup is reported, then the piece goes', () async {
      failChunkOnce = 1;
      final s = await state();
      final retries = <int>[];
      final seen = <double>[];
      final data = _data(2 * _mb + 10);
      await share(s, data,
          onFileProgress: (f, done) => seen.add(done), onRetry: retries.add);
      expect(retries, [1]); // first wait: 1 second
      expect(seen, [1 / 3, 2 / 3, 1.0]);
      final fileId = started.keys.single;
      final shareId = calls
          .firstWhere((c) => c.$2.endsWith('/files/uploads'))
          .$2
          .split('/')[3];
      expect(await firmOpens(shareId, fileId), data);
    });

    test('the same requests with and without progress', () async {
      // Ids are new each time: compare the requests with them taken out.
      final ids = RegExp(r'[0-9a-f]{8}-[0-9a-f-]{27,}|[0-9a-f]{32}');
      List<(String, String)> shape() => [
            for (final c in calls) (c.$1, c.$2.replaceAll(ids, '<id>')),
          ];
      List<int> sizes() => [
            for (final file in chunks.values)
              for (final i in (file.keys.toList()..sort())) file[i]!.length,
          ];
      final data = _data(2 * _mb + 77);

      await share(await state(), data);
      final withoutCalls = shape();
      final withoutSizes = sizes();

      calls.clear();
      chunks.clear();
      started.clear();
      await share(await state(), data,
          onFileProgress: (_, __) {}, onRetry: (_) {});
      expect(shape(), withoutCalls);
      expect(sizes(), withoutSizes);
      expect(withoutCalls.where((c) => c.$1 == 'PUT'), hasLength(3));
    });
  });

  test('moved to another file, the chunks do not open', () async {
    final s = await state();
    final key = await s.loadFirmKey('p1');
    final data = _data(_mb + 5);
    await s.shareWithPartner(
      firmKey: key,
      category: 'loans',
      purpose: 'loan_application',
      fields: const {},
      files: [
        PartnerShareFileInput.chunked(
            name: 'a.pdf',
            mimeType: 'application/pdf',
            sizeBytes: data.length,
            read: _reader(data, _mb)),
      ],
    );
    final fileId = started.keys.single;
    final shareId = calls
        .firstWhere((c) => c.$2.endsWith('/files/uploads'))
        .$2
        .split('/')[3];
    final body = started[fileId]!;
    await expectLater(
      _crypto.openStreamFile(
        wrappedDek: (body['content_key'] as Map)['wrapped_dek'] as String,
        header: base64Decode(body['stream_header'] as String),
        context: SealContext.shareFile(shareId, 'another-file', 'content'),
        recipientKeyPair: firm,
        senders: [await customerPair.extractPublicKey()],
      ),
      throwsA(anything),
    );
  });

  test('a file that changes while it is read is not finished', () async {
    final s = await state();
    final key = await s.loadFirmKey('p1');
    final data = _data(_mb + 5);
    await expectLater(
      s.shareWithPartner(
        firmKey: key,
        category: 'loans',
        purpose: 'loan_application',
        fields: const {},
        files: [
          PartnerShareFileInput.chunked(
              name: 'a.pdf',
              mimeType: 'application/pdf',
              sizeBytes: data.length + 10, // says more than it gives
              read: _reader(data, _mb)),
        ],
      ),
      throwsStateError,
    );
    expect(calls.where((c) => c.$2.endsWith('/complete')), isEmpty);
  });

  test('a firm the server says cannot take it: nothing is sent', () async {
    startStatus = 409;
    final s = await state();
    final key = await s.loadFirmKey('p1');
    final data = _data(_mb + 5);
    await expectLater(
      s.shareWithPartner(
        firmKey: key,
        category: 'loans',
        purpose: 'loan_application',
        fields: const {},
        files: [
          PartnerShareFileInput.chunked(
              name: 'deed.pdf',
              mimeType: 'application/pdf',
              sizeBytes: data.length,
              read: _reader(data, _mb)),
        ],
      ),
      throwsA(isA<PartnerFileTooLarge>()
          .having((e) => e.name, 'name', 'deed.pdf')),
    );
    expect(calls.where((c) => c.$1 == 'PUT'), isEmpty);
  });

  test('each staff member opens their own wrap of the file key', () async {
    final staff = {
      'priya': await _x25519.newKeyPair(),
      'ravi': await _x25519.newKeyPair(),
    };
    final sender = await _x25519.newKeyPair();
    const context = 'shr:s1|file:f1|content';
    final started = await _crypto.startStreamFileToMany(
      context: context,
      recipients: {
        for (final e in staff.entries) e.key: await e.value.extractPublicKey(),
      },
      senderKeyPair: sender,
    );
    final data = _data(1000);
    final sealed = await started.sealer.sealNext(data, last: true);
    expect(started.wraps.keys, ['priya', 'ravi']);
    for (final e in staff.entries) {
      final opener = await _crypto.openStreamFile(
        wrappedDek: started.wraps[e.key]!,
        header: started.sealer.header,
        context: context,
        recipientKeyPair: e.value,
        senders: [await sender.extractPublicKey()],
      );
      expect(await opener.openNext(sealed, last: true), data);
    }
    // Priya's wrap doesn't open for Ravi.
    await expectLater(
      _crypto.openStreamFile(
        wrappedDek: started.wraps['priya']!,
        header: started.sealer.header,
        context: context,
        recipientKeyPair: staff['ravi']!,
        senders: [await sender.extractPublicKey()],
      ),
      throwsA(anything),
    );
  });

  group('choosing what goes', () {
    PartnerShareSelection selection(AttachmentItem a) {
      final record = Record(
        id: 'r1',
        familyId: 'f1',
        category: 'loans',
        subtype: 'Home loan',
        title: 'Home loan',
        ownerUserId: 'me',
        fields: [],
      );
      return PartnerShareSelection(category: 'loans')
        ..records['r1'] = record
        ..files['r1'] = [a];
    }

    final big = AttachmentItem(
      id: 'a1',
      recordId: 'r1',
      name: 'statement.pdf',
      kind: 'document',
      mimeType: 'application/pdf',
      sizeBytes: 30 * _mb,
      createdAt: DateTime(2026, 12, 1),
      contentFormat: 'stream-v1',
      chunkCount: 30,
    );

    test('a large file is refused for a firm that does not read chunks',
        () async {
      final s = await state();
      await expectLater(openPartnerShare(s, selection(big)),
          throwsA(isA<PartnerFileTooLarge>()));
    });

    test('a large file goes in chunks to a firm that reads them', () async {
      final s = await state();
      final (_, files) =
          await openPartnerShare(s, selection(big), acceptsStream: true);
      expect(files.single.isChunked, isTrue);
      expect(files.single.sizeBytes, 30 * _mb);
      expect(files.single.name, 'statement.pdf');
      // Nothing was downloaded yet: it is read while it is sent.
      expect(calls.where((c) => c.$2.contains('/attachments/')), isEmpty);
    });
  });


  // The large shared file test values published in PARTNER_API.md ("Large
  // files"), made by backend/tools/partner_send.py share_test_values(). The
  // app must make the same chunks and open them with the firm test key.
  group('large files, published test values', () {
    final v = jsonDecode(File('../backend/tests/fixtures/stream_v1_share_vectors.json')
        .readAsStringSync()) as Map<String, dynamic>;
    List<int> hex(String h) =>
        [for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)];
    Uint8List plain(int n) =>
        Uint8List.fromList([for (var i = 0; i < n; i++) (i * 7 + 3) & 0xff]);
    Future<String> sha(List<int> b) async =>
        hex2((await Sha256().hash(b)).bytes);
    final firm = SimpleKeyPairData(
      hex(v['firm_private_key_hex'] as String),
      publicKey: SimplePublicKey(base64Decode(v['firm_public_key'] as String),
          type: KeyPairType.x25519),
      type: KeyPairType.x25519,
    );
    final customer = SimplePublicKey(
        base64Decode(v['customer_public_key'] as String),
        type: KeyPairType.x25519);
    final context = v['context'] as String;
    final header = base64Decode(v['stream_header'] as String);

    test('the app names the place the same way', () {
      expect(SealContext.shareFile(v['share_id'] as String, v['file_id'] as String,
          'content'), context);
    });

    for (final c in (v['cases'] as List).cast<Map<String, dynamic>>()) {
      test('size ${c['size']}: same chunks, and the firm key opens them', () async {
        final size = c['size'] as int;
        final sealer = await StreamSealer.create(
          dek: SecretKey(hex(v['dek_hex'] as String)),
          context: context,
          salt: List.filled(32, 0x0c),
          prefix: List.filled(7, 0x0d),
        );
        expect(sealer.header, header);
        final data = plain(size);
        final count = c['chunk_count'] as int;
        final sealed = <Uint8List>[
          for (var i = 0; i < count; i++)
            await sealer.sealNext(
                Uint8List.sublistView(data, i * _mb,
                    (i + 1) * _mb > size ? size : (i + 1) * _mb),
                last: i == count - 1),
        ];
        expect([for (final s in sealed) await sha(s)], c['chunk_sha256']);
        if (c['chunks_b64'] != null) {
          expect([for (final s in sealed) base64Encode(s)], c['chunks_b64']);
        }
        final opener = await _crypto.openStreamFile(
          wrappedDek: (v['content_key'] as Map)['wrapped_dek'] as String,
          header: header,
          context: context,
          recipientKeyPair: firm,
          senders: [customer],
        );
        final out = BytesBuilder();
        for (var i = 0; i < count; i++) {
          out.add(await opener.openNext(sealed[i], last: i == count - 1));
        }
        opener.ensureFinished();
        expect(await sha(out.takeBytes()), c['plain_sha256']);
      });
    }

    test('the key does not open for another file', () async {
      await expectLater(
        _crypto.openStreamFile(
          wrappedDek: (v['content_key'] as Map)['wrapped_dek'] as String,
          header: header,
          context: context.replaceFirst('0123456789abcdef', 'ffffffffffffffff'),
          recipientKeyPair: firm,
          senders: [customer],
        ),
        throwsA(anything),
      );
    });
  });
}

String hex2(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
