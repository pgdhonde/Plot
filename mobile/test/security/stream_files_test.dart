// ADR-023 through the app's real code: a file is encrypted in chunks on the
// phone, uploaded chunk by chunk (only ciphertext leaves), and opens only
// when every chunk checks out in order and the file ends where it should.
import 'dart:convert';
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
import 'package:tijori/models/partner_models.dart';
import 'package:tijori/screens/partner_share_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/widgets/attachment_picker.dart';
import 'package:tijori/widgets/picked_upload.dart';

import 'fake_tijori_server.dart';

const _mb = 1 << 20;

/// The chunked-file endpoints in front of [FakeTijoriServer] (which answers
/// everything else), behaving like the real server.
class _StreamServer {
  _StreamServer(this.server);
  final FakeTijoriServer server;

  /// 404 on start, as with TIJORI_STREAM_FILES off.
  bool off = false;

  /// The next chunk uploads fail with a server error.
  int failPuts = 0;

  /// A chunk upload refused (400) at this index.
  int? refuseAt;

  final sessions = <String, Map<String, dynamic>>{};
  final chunks = <String, List<Uint8List?>>{}; // attachment id -> chunks
  final cancelled = <String>[];

  /// The bodies of upload starts, as sent.
  final starts = <String>[];

  /// What a dishonest server does on download.
  bool swapFirstTwo = false;
  int? fakeCount;

  var _n = 0;

  http.Client get client => MockClient(_handle);

  Future<http.Response> _handle(http.Request req) async {
    final path = req.url.path.replaceFirst('/api/v1', '');
    final seg = path.split('/').where((s) => s.isNotEmpty).toList();
    http.Response json(Object body, [int status = 200]) =>
        http.Response(jsonEncode(body), status,
            headers: {'content-type': 'application/json'});

    if (req.method == 'POST' &&
        seg.length == 4 &&
        seg[0] == 'records' &&
        seg[2] == 'attachments' &&
        seg[3] == 'uploads') {
      if (off) return json({'detail': 'not found'}, 404);
      starts.add(req.body);
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      final id = 'u${++_n}';
      final size = b['size_bytes'] as int;
      sessions[id] = {...b, 'record_id': seg[1]};
      chunks[b['id'] as String] =
          List.filled(streamChunkCount(size), null, growable: false);
      return json({
        'upload_id': id,
        'attachment_id': b['id'],
        'chunk_size': _mb,
        'chunk_count': streamChunkCount(size),
        'received': <int>[],
        'expires_at': '2026-12-20T00:00:00Z',
      }, 201);
    }
    if (seg.length >= 3 && seg[0] == 'attachments' && seg[1] == 'uploads') {
      final s = sessions[seg[2]];
      if (s == null) return json({'detail': 'not found'}, 404);
      final att = s['id'] as String;
      final size = s['size_bytes'] as int;
      if (req.method == 'PUT' && seg.length == 5 && seg[3] == 'chunks') {
        final i = int.parse(seg[4]);
        if (failPuts > 0) {
          failPuts--;
          return json({'detail': 'busy'}, 503);
        }
        if (refuseAt == i) return json({'detail': 'wrong chunk length'}, 422);
        expect(req.headers['content-type'], 'application/octet-stream');
        expect(req.bodyBytes.length, streamCipherChunkLength(size, i));
        chunks[att]![i] = Uint8List.fromList(req.bodyBytes);
        return http.Response('', 204);
      }
      if (req.method == 'POST' && seg.length == 4 && seg[3] == 'complete') {
        if (chunks[att]!.any((c) => c == null)) {
          return json({'detail': 'missing chunks'}, 409);
        }
        final out = {
          'id': att,
          'record_id': s['record_id'],
          'kind': s['kind'],
          'mime_type': s['mime_type'],
          'size_bytes': size,
          'name': s['name'],
          // So the fake server lists it, with the content key.
          'content': {'wrapped_dek': s['content_wrapped_dek']},
          'created_at': '2026-12-19T10:00:00Z',
          'key_version': 2,
          'content_format': 'stream-v1',
          'chunk_size': _mb,
          'chunk_count': streamChunkCount(size),
          'stream_header': s['stream_header'],
        };
        server.attachments[att] = out;
        sessions.remove(seg[2]);
        return json({...out, 'content_wrapped_dek': s['content_wrapped_dek']},
            201);
      }
      if (req.method == 'DELETE' && seg.length == 3) {
        cancelled.add(seg[2]);
        sessions.remove(seg[2]);
        return http.Response('', 204);
      }
    }
    if (seg.length >= 3 &&
        seg[0] == 'attachments' &&
        chunks.containsKey(seg[1]) &&
        server.attachments.containsKey(seg[1])) {
      final a = server.attachments[seg[1]]!;
      final stored = chunks[seg[1]]!;
      if (req.method == 'GET' && seg[2] == 'content') {
        return json({
          'id': a['id'],
          'content': null,
          'key_version': 2,
          'content_format': 'stream-v1',
          'content_wrapped_dek': (a['content'] as Map)['wrapped_dek'],
          'chunk_size': _mb,
          'chunk_count': fakeCount ?? stored.length,
          'stream_header': a['stream_header'],
        });
      }
      if (req.method == 'GET' && seg[2] == 'chunks') {
        var i = int.parse(seg[3]);
        if (swapFirstTwo && i < 2) i = 1 - i;
        if (i >= stored.length) return json({'detail': 'not found'}, 404);
        return http.Response.bytes(stored[i]!, 200);
      }
    }
    // Everything else: the usual fake server.
    final forwarded = http.Request(req.method, req.url)
      ..headers.addAll(req.headers)
      ..bodyBytes = req.bodyBytes;
    return http.Response.fromStream(await server.client.send(forwarded));
  }
}

Future<(AppState, _StreamServer)> _signedUp() async {
  final (app, s, _) = await _signedUpWithAsha();
  return (app, s);
}

/// Also returns Asha's key pair: the person records are shared with.
Future<(AppState, _StreamServer, SimpleKeyPair)> _signedUpWithAsha() async {
  final crypto = CryptoService();
  final asha = await crypto.generateKeyPair();
  final server = FakeTijoriServer(
      friendPublicKey: base64Encode((await asha.extractPublicKey()).bytes));
  final streams = _StreamServer(server);
  final app = AppState(
    api: ApiClient(baseUrl: 'http://test', client: streams.client),
    crypto: crypto,
    store: SecureStore(),
  );
  var session = await app.startSignup(
    displayName: 'Pournima',
    email: 'p@example.com',
    mobile: '+919800000000',
    password: 'Correct-Horse-Battery-42',
  );
  session = await app.verifySignupCode(session, 'email', '123456');
  session = await app.verifySignupCode(session, 'mobile', '654321');
  await app.completeSignup(session);
  await app.createFamily('Dhonde');
  return (app, streams, asha);
}

/// What Asha's phone does with a shared stream file: unwrap the key the
/// owner wrapped for her, then open every chunk in order.
Future<Uint8List> _ashaOpensStream(AppState app, SimpleKeyPair asha,
    _StreamServer s, String recordId, String attId, String wrapped) async {
  final owner = SimplePublicKey(
      base64Decode((await app.store.readAccountPublicKey())!),
      type: KeyPairType.x25519);
  final a = s.server.attachments[attId]!;
  final opener = await app.crypto.openStreamFile(
    wrappedDek: wrapped,
    header: base64Decode(a['stream_header'] as String),
    context: SealContext.attachment(recordId, attId, 'content'),
    recipientKeyPair: asha,
    senders: [owner],
  );
  final chunks = s.chunks[attId]!;
  final out = BytesBuilder();
  for (var i = 0; i < chunks.length; i++) {
    out.add(await opener.openNext(chunks[i]!, last: i == chunks.length - 1));
  }
  opener.ensureFinished();
  return out.takeBytes();
}

PickedAttachment _picked(Uint8List data, {required bool large}) =>
    PickedAttachment(
      bytes: large ? Uint8List(0) : data,
      name: 'scan.pdf',
      mimeType: 'application/pdf',
      path: null,
      ownsPath: false,
      viaFilePicker: false,
      size: data.length,
      reader: large ? _reader(data) : null,
    );

Uint8List _data(int n) =>
    Uint8List.fromList([for (var i = 0; i < n; i++) (i * 31 + 7) & 0xFF]);

/// Read in uneven pieces, like a real file stream.
Stream<List<int>> Function() _reader(Uint8List data) => () async* {
      const step = 300000;
      for (var i = 0; i < data.length; i += step) {
        yield data.sublist(i, i + step > data.length ? data.length : i + step);
      }
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<String> bankRecord(AppState app) async => (await app.createRecord(
        categoryId: 'bank',
        subtype: 'Savings account',
        title: 'HDFC savings',
        fieldValues: const {},
      ))
          .id;

  test('a file goes up in chunks and comes back only whole', () async {
    final (app, s) = await _signedUp();
    final rec = await bankRecord(app);
    final data = _data(2 * _mb + 12345);
    final progress = <double>[];
    final item = await app.uploadStreamAttachment(
      recordId: rec,
      size: data.length,
      open: _reader(data),
      fileName: 'statement-march.pdf',
      mimeType: 'application/pdf',
      onProgress: progress.add,
    );
    expect(item.isStream, isTrue);
    expect(item.name, 'statement-march.pdf');
    expect(progress.last, 1.0);

    // Only ciphertext left the phone: no chunk holds a run of the file.
    final stored = s.chunks[item.id]!;
    expect(stored.length, 3);
    for (final c in stored) {
      expect(String.fromCharCodes(c!).contains(String.fromCharCodes(data.sublist(0, 32))),
          isFalse);
    }
    expect(s.starts.single.contains('statement-march'), isFalse);
    expect(s.server.requests.any((r) => r.body.contains('statement-march')),
        isFalse);

    final listed = await app.loadAttachments(rec);
    expect(listed.single.isStream, isTrue);
    expect(await app.downloadAttachment(listed.single), data);
  });

  test('empty and exactly-one-chunk files', () async {
    final (app, s) = await _signedUp();
    final rec = await bankRecord(app);
    for (final n in [0, _mb]) {
      final data = _data(n);
      final item = await app.uploadStreamAttachment(
        recordId: rec,
        size: n,
        open: _reader(data),
        fileName: 'f$n.pdf',
        mimeType: 'application/pdf',
      );
      expect(s.chunks[item.id]!.length, 1);
      expect(await app.downloadAttachment(item), data);
    }
  });

  test('a dropped chunk is sent again; the upload carries on', () async {
    final (app, s) = await _signedUp();
    final rec = await bankRecord(app);
    final data = _data(_mb + 10);
    s.failPuts = 1;
    final item = await app.uploadStreamAttachment(
      recordId: rec,
      size: data.length,
      open: _reader(data),
      fileName: 'a.pdf',
      mimeType: 'application/pdf',
    );
    expect(await app.downloadAttachment(item), data);
  });

  test('a refused chunk cancels the upload', () async {
    final (app, s) = await _signedUp();
    final rec = await bankRecord(app);
    s.refuseAt = 1;
    await expectLater(
      app.uploadStreamAttachment(
        recordId: rec,
        size: 2 * _mb,
        open: _reader(_data(2 * _mb)),
        fileName: 'a.pdf',
        mimeType: 'application/pdf',
      ),
      throwsA(isA<ApiException>()),
    );
    expect(s.cancelled, hasLength(1));
  });

  test('server switched off: nothing is uploaded', () async {
    final (app, s) = await _signedUp();
    final rec = await bankRecord(app);
    s.off = true;
    await expectLater(
      app.uploadStreamAttachment(
        recordId: rec,
        size: 5,
        open: _reader(_data(5)),
        fileName: 'a.pdf',
        mimeType: 'application/pdf',
      ),
      throwsA(isA<StreamFilesUnavailable>()),
    );
    expect(s.chunks, isEmpty);
  });

  test('the file must be as long as it said', () async {
    final (app, s) = await _signedUp();
    final rec = await bankRecord(app);
    await expectLater(
      app.uploadStreamAttachment(
        recordId: rec,
        size: _mb + 5,
        open: _reader(_data(_mb + 6)),
        fileName: 'a.pdf',
        mimeType: 'application/pdf',
      ),
      throwsA(anything),
    );
    expect(s.cancelled, hasLength(1));
  });

  group('a dishonest server is caught', () {
    test('swapped chunks', () async {
      final (app, s) = await _signedUp();
      final rec = await bankRecord(app);
      final item = await app.uploadStreamAttachment(
        recordId: rec,
        size: 2 * _mb + 3,
        open: _reader(_data(2 * _mb + 3)),
        fileName: 'a.pdf',
        mimeType: 'application/pdf',
      );
      s.swapFirstTwo = true;
      await expectLater(
          app.downloadAttachment(item), throwsA(isA<StreamFileException>()));
    });

    test('a shortened or lengthened chunk count', () async {
      final (app, s) = await _signedUp();
      final rec = await bankRecord(app);
      final item = await app.uploadStreamAttachment(
        recordId: rec,
        size: 2 * _mb + 3,
        open: _reader(_data(2 * _mb + 3)),
        fileName: 'a.pdf',
        mimeType: 'application/pdf',
      );
      s.fakeCount = 2;
      await expectLater(
          app.downloadAttachment(item), throwsA(isA<StreamFileException>()));
      s.fakeCount = 4;
      await expectLater(app.downloadAttachment(item), throwsA(anything));
    });

    test('nothing is handed over past a bad chunk', () async {
      final (app, s) = await _signedUp();
      final rec = await bankRecord(app);
      final item = await app.uploadStreamAttachment(
        recordId: rec,
        size: 3 * _mb,
        open: _reader(_data(3 * _mb)),
        fileName: 'a.pdf',
        mimeType: 'application/pdf',
      );
      s.chunks[item.id]![1]![50] ^= 1;
      final got = <Uint8List>[];
      await expectLater(
        app.downloadStreamAttachment(item, (p) async => got.add(p)),
        throwsA(isA<StreamFileException>()),
      );
      // The caller throws away what it got; chunk 1 itself never arrived.
      expect(got, hasLength(1));
    });
  });

  test('the key is wrapped like whole files, so the owner reads it', () async {
    final (app, s) = await _signedUp();
    final rec = await bankRecord(app);
    final item = await app.uploadStreamAttachment(
      recordId: rec,
      size: 10,
      open: _reader(_data(10)),
      fileName: 'a.pdf',
      mimeType: 'application/pdf',
    );
    final body = jsonDecode(s.starts.last) as Map<String, dynamic>;
    // A v2 wrap (version byte 2), and no key material in the clear.
    expect(base64Decode(body['content_wrapped_dek'] as String)[0], 2);
    expect(base64Decode(body['stream_header'] as String).length, 45);
    expect(item.contentWrappedDek, body['content_wrapped_dek']);
    final pub = SimplePublicKey(
        base64Decode((await app.store.readAccountPublicKey())!),
        type: KeyPairType.x25519);
    expect(pub.bytes, hasLength(32));
  });

  group('sharing (ADR-013)', () {
    test('sharing a record later gives her its chunked file', () async {
      final (app, s, asha) = await _signedUpWithAsha();
      final record = await app.createRecord(
        categoryId: 'property',
        subtype: 'Flat',
        title: 'Pune flat',
        fieldValues: const {'Address': 'Baner'},
      );
      final data = _data(_mb + 12345);
      final item = await app.uploadStreamAttachment(
        recordId: record.id,
        size: data.length,
        open: _reader(data),
        fileName: 'deed.pdf',
        mimeType: 'application/pdf',
      );
      await app.shareRecord(
        record: record,
        email: FakeTijoriServer.friendEmail,
        fieldKeys: const ['Address'],
        files: [item],
      );
      final grant = s.server.shares.single;
      expect(grant['attachment_scope'], [item.id]);
      final wrap = (grant['recipient_attachment_wraps'] as Map)[item.id] as Map;
      expect(
          await _ashaOpensStream(app, asha, s, record.id, item.id,
              wrap['content_wrapped_dek'] as String),
          data);
    });

    test('a chunked file added later is shared with people who have access',
        () async {
      final (app, s, asha) = await _signedUpWithAsha();
      final record = await app.createRecord(
        categoryId: 'health',
        subtype: 'Report',
        title: 'MRI',
        fieldValues: const {},
      );
      await app.shareRecord(
        record: record,
        email: FakeTijoriServer.friendEmail,
        fieldKeys: const [],
        files: const [],
      );
      final data = _data(2 * _mb);
      final item = await app.uploadStreamAttachment(
        recordId: record.id,
        size: data.length,
        open: _reader(data),
        fileName: 'mri.pdf',
        mimeType: 'application/pdf',
      );
      expect(app.lastFileShareProblem, isNull);
      final sent = s.server.shareWraps[item.id]!.single as Map;
      expect(sent['grant_id'], s.server.shares.single['id']);
      expect(
          await _ashaOpensStream(app, asha, s, record.id, item.id,
              sent['content_wrapped_dek'] as String),
          data);
    });

    test("her key can't open someone else's file", () async {
      final (app, s, _) = await _signedUpWithAsha();
      final record = await app.createRecord(
          categoryId: 'bank', subtype: '', title: 'x', fieldValues: const {});
      final data = _data(100);
      final item = await app.uploadStreamAttachment(
        recordId: record.id,
        size: data.length,
        open: _reader(data),
        fileName: 'a.pdf',
        mimeType: 'application/pdf',
      );
      final stranger = await app.crypto.generateKeyPair();
      // The owner's own wrap, not one made for her: refused.
      await expectLater(
          _ashaOpensStream(app, stranger, s, record.id, item.id,
              item.contentWrappedDek),
          throwsA(anything));
    });
  });

  group('one upload path for every screen', () {
    test('every category goes up in chunks when they are on', () async {
      final (app, s) = await _signedUp();
      app.streamFilesOverride = true;
      for (final category in ['property', 'health', 'recipes']) {
        final rec = (await app.createRecord(
                categoryId: category,
                subtype: '',
                title: category,
                fieldValues: const {}))
            .id;
        final data = _data(_mb + 1);
        final item = await uploadPicked(app,
            recordId: rec,
            category: category,
            picked: _picked(data, large: true));
        expect(item.isStream, isTrue, reason: category);
        expect(await app.downloadAttachment(item), data);
      }
      expect(s.starts, hasLength(3));
    });

    test('server says no: a small file goes up whole, a large one is refused',
        () async {
      final (app, s) = await _signedUp();
      app.streamFilesOverride = true;
      s.off = true;
      final rec = await bankRecord(app);
      final small = await uploadPicked(app,
          recordId: rec,
          category: 'bank',
          picked: _picked(_data(5000), large: false));
      expect(small.isStream, isFalse);
      expect(await app.downloadAttachment(small), _data(5000));
      await expectLater(
          uploadPicked(app,
              recordId: rec,
              category: 'bank',
              picked: _picked(_data(11 * _mb), large: true)),
          throwsA(isA<FileTooLargeHere>()));
    });

    test('switched off in the build: whole files, as before', () async {
      final (app, s) = await _signedUp();
      app.streamFilesOverride = false;
      final rec = await bankRecord(app);
      final item = await uploadPicked(app,
          recordId: rec,
          category: 'bank',
          picked: _picked(_data(3000), large: false));
      expect(item.isStream, isFalse);
      expect(s.starts, isEmpty);
      expect(attachMaxBytesFor(app, 'bank'), 10 * _mb);
      app.streamFilesOverride = true;
      expect(attachMaxBytesFor(app, 'property'), 200 * _mb);
    });
  });

  // ADR-023 Addendum A2: a file picked right on the share screen (or when
  // answering a firm's request), not one already in the vault.
  group('a new file picked while sharing with a firm', () {
    ShareKeys firm({required bool stream}) => ShareKeys.firm(FirmKey(
          partnerId: 'p1',
          publicKey: 'x',
          version: 1,
          status: 'confirmed',
          fileFormats: stream ? const ['whole-v1', 'stream-v1'] : const ['whole-v1'],
        ));

    test('the size offered follows the firm and the build', () async {
      final (app, _) = await _signedUp();
      app.streamFilesOverride = true;
      expect(newShareFileMaxBytes(app, 'bank', firm(stream: true)), 200 * _mb);
      expect(newShareFileMaxBytes(app, 'bank', firm(stream: false)), 10 * _mb);
      expect(newShareFileMaxBytes(app, 'bank', null), 10 * _mb);
      app.streamFilesOverride = false;
      expect(newShareFileMaxBytes(app, 'bank', firm(stream: true)), 10 * _mb);
    });

    test('a large one is saved in chunks, then sent from this device', () async {
      final (app, s) = await _signedUp();
      app.streamFilesOverride = true;
      final data = _data(2 * _mb + 777);
      final sel = PartnerShareSelection(category: 'bank')
        ..newFiles.add(_picked(data, large: true));
      final (_, files) = await openPartnerShare(app, sel, acceptsStream: true);

      // Saved to the vault in chunks, and it opens there.
      expect(s.starts, hasLength(1));
      final attId = s.chunks.keys.single;
      final saved = app.records.last;
      final items = await app.loadAttachments(saved.id, record: saved);
      expect(items.single.id, attId);
      expect(await app.downloadAttachment(items.single), data);

      // Handed to the share as a chunked file read again from the device.
      final f = files.single;
      expect(f.isChunked, isTrue);
      expect(f.sizeBytes, data.length);
      final out = BytesBuilder();
      var pieces = 0;
      await f.read!((piece) async {
        expect(piece.length, lessThanOrEqualTo(_mb));
        pieces++;
        out.add(piece);
      });
      expect(out.takeBytes(), data);
      expect(pieces, streamChunkCount(data.length));
    });

    test('a large one for a firm that reads only whole files: nothing saved',
        () async {
      final (app, s) = await _signedUp();
      app.streamFilesOverride = true;
      final before = app.records.length;
      final sel = PartnerShareSelection(category: 'bank')
        ..newFiles.add(_picked(_data(11 * _mb), large: true));
      await expectLater(openPartnerShare(app, sel, acceptsStream: false),
          throwsA(isA<PartnerFileTooLarge>()));
      expect(app.records.length, before);
      expect(s.starts, isEmpty);
    });

    test('a small one still goes whole', () async {
      final (app, s) = await _signedUp();
      app.streamFilesOverride = false;
      final sel = PartnerShareSelection(category: 'bank')
        ..newFiles.add(_picked(_data(4000), large: false));
      final (_, files) = await openPartnerShare(app, sel, acceptsStream: true);
      expect(files.single.isChunked, isFalse);
      expect(files.single.bytes, _data(4000));
      expect(s.starts, isEmpty);
    });
  });
}
