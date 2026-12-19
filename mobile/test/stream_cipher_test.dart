import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/stream_cipher.dart';

/// Tijori stream v1 (ADR-023). The app must give exactly the bytes of the
/// Python reference (backend/tools/stream_v1.py), checked with the shared
/// test values, and must refuse every kind of tampering.
void main() {
  final vectors = jsonDecode(
    File('../backend/tests/fixtures/stream_v1_vectors.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  List<int> hex(String s) => [
        for (var i = 0; i < s.length; i += 2)
          int.parse(s.substring(i, i + 2), radix: 16)
      ];
  String toHex(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  Uint8List plain(int n) =>
      Uint8List.fromList([for (var i = 0; i < n; i++) (i * 7 + 3) & 0xFF]);

  final dek = SecretKey(hex(vectors['dek'] as String));
  final salt = hex(vectors['salt'] as String);
  final prefix = hex(vectors['prefix'] as String);
  final context = vectors['context'] as String;

  Future<(Uint8List, List<Uint8List>)> seal(Uint8List data,
      {List<int>? s, List<int>? p, SecretKey? key, String? ctx}) async {
    final sealer = await StreamSealer.create(
      dek: key ?? dek,
      context: ctx ?? context,
      salt: s ?? CryptoService().randomBytes(32),
      prefix: p ?? CryptoService().randomBytes(7),
    );
    final count = streamChunkCount(data.length);
    final out = <Uint8List>[];
    for (var i = 0; i < count; i++) {
      final start = i * streamChunkSize;
      final end = start + streamPlainChunkLength(data.length, i);
      out.add(await sealer.sealNext(data.sublist(start, end),
          last: i == count - 1));
    }
    return (sealer.header, out);
  }

  Future<Uint8List> open(List<int> header, List<List<int>> chunks,
      {int? count, SecretKey? key, String? ctx}) async {
    final opener = await StreamOpener.create(
        dek: key ?? dek, context: ctx ?? context, header: header);
    final n = count ?? chunks.length;
    final out = BytesBuilder(copy: false);
    for (var i = 0; i < chunks.length; i++) {
      out.add(await opener.openNext(chunks[i], last: i == n - 1));
    }
    opener.ensureFinished();
    return out.takeBytes();
  }

  group('shared test values', () {
    for (final c in (vectors['cases'] as List).cast<Map<String, dynamic>>()) {
      final size = c['size'] as int;
      test('size $size', () async {
        final (header, chunks) =
            await seal(plain(size), s: salt, p: prefix);
        expect(toHex(header), c['header']);
        expect(chunks.map((x) => x.length).toList(), c['chunk_lengths']);
        final hashes = [
          for (final x in chunks) toHex((await Sha256().hash(x)).bytes)
        ];
        expect(hashes, c['chunk_sha256']);
        for (var i = 0; i < chunks.length; i++) {
          expect(streamCipherChunkLength(size, i), chunks[i].length);
        }
        expect(await open(header, chunks), plain(size));
      });
    }
  });

  group('refuses tampering', () {
    late Uint8List header;
    late List<Uint8List> chunks;
    setUpAll(() async {
      (header, chunks) = await seal(plain(2 * streamChunkSize + 5));
    });

    Matcher fails = throwsA(isA<StreamFileException>());

    test('reordered', () async {
      await expectLater(open(header, [chunks[1], chunks[0], chunks[2]]), fails);
    });
    test('repeated', () async {
      await expectLater(open(header, [chunks[0], chunks[0], chunks[2]]), fails);
    });
    test('cut short', () async {
      await expectLater(open(header, chunks.sublist(0, 2), count: 3), fails);
      await expectLater(open(header, chunks.sublist(0, 2)), fails);
    });
    test('false count', () async {
      await expectLater(open(header, chunks, count: 4), fails);
    });
    test('data after the end', () async {
      final opener =
          await StreamOpener.create(dek: dek, context: context, header: header);
      await opener.openNext(chunks[0], last: false);
      await opener.openNext(chunks[1], last: false);
      await opener.openNext(chunks[2], last: true);
      await expectLater(opener.openNext(chunks[2], last: true), fails);
    });
    test('chunk from another file', () async {
      final (_, other) = await seal(plain(2 * streamChunkSize + 5));
      await expectLater(open(header, [chunks[0], other[1], chunks[2]]), fails);
    });
    test('other place (context)', () async {
      await expectLater(
          open(header, chunks, ctx: 'rec:r1|att:a2|content'), fails);
    });
    test('changed header', () async {
      for (final pos in [0, 4, 5, 10, 40]) {
        final bad = Uint8List.fromList(header)..[pos] ^= 1;
        await expectLater(open(bad, chunks), fails, reason: 'byte $pos');
      }
    });
    test('flipped bit', () async {
      final bad = Uint8List.fromList(chunks[1])..[100] ^= 1;
      await expectLater(open(header, [chunks[0], bad, chunks[2]]), fails);
    });
    test('wrong key', () async {
      await expectLater(
          open(header, chunks, key: SecretKey(List.filled(32, 0))), fails);
    });
    test('wrong lengths', () async {
      await expectLater(
          open(header, [chunks[0].sublist(1), chunks[1], chunks[2]]), fails);
      await expectLater(
          open(header, [Uint8List(5), chunks[1], chunks[2]]), fails);
    });
    test('an unfinished file is not complete', () async {
      final opener =
          await StreamOpener.create(dek: dek, context: context, header: header);
      await opener.openNext(chunks[0], last: false);
      expect(opener.ensureFinished, fails);
    });
  });

  test('rechunk cuts any stream into exact pieces', () async {
    Future<List<int>> sizes(int total, int step, int size) async {
      Stream<List<int>> input() async* {
        for (var i = 0; i < total; i += step) {
          yield List.filled(i + step > total ? total - i : step, 1);
        }
      }

      return [await for (final p in rechunk(input(), size)) p.length];
    }

    expect(await sizes(0, 3, 4), [0]);
    expect(await sizes(4, 3, 4), [4]);
    expect(await sizes(8, 3, 4), [4, 4]);
    expect(await sizes(9, 5, 4), [4, 4, 1]);
    expect(await sizes(10, 1, 4), [4, 4, 2]);
    expect(await sizes(10, 100, 4), [4, 4, 2]);
  });

  test('sealer refuses wrong chunk sizes and writing after the end', () async {
    final sealer = await StreamSealer.create(
        dek: dek, context: context, salt: salt, prefix: prefix);
    expect(() => sealer.sealNext(Uint8List(10), last: false),
        throwsArgumentError);
    expect(() => sealer.sealNext(Uint8List(streamChunkSize + 1), last: true),
        throwsArgumentError);
    await sealer.sealNext(Uint8List(3), last: true);
    expect(() => sealer.sealNext(Uint8List(3), last: true), throwsStateError);
  });

  test('wrapped key: only the right reader opens it, at the right place',
      () async {
    final crypto = CryptoService();
    final me = await crypto.generateKeyPair();
    final other = await crypto.generateKeyPair();
    const ctx = 'rec:r9|att:f9|content';
    final started = await crypto.startStreamFile(
      context: ctx,
      recipientPublicKey: await me.extractPublicKey(),
      senderKeyPair: me,
    );
    final ct = await started.sealer.sealNext(utf8.encode('hello'), last: true);
    final opener = await crypto.openStreamFile(
      wrappedDek: started.wrappedDek,
      header: started.sealer.header,
      context: ctx,
      recipientKeyPair: me,
      senders: [await me.extractPublicKey()],
    );
    expect(utf8.decode(await opener.openNext(ct, last: true)), 'hello');
    await expectLater(
      crypto.openStreamFile(
        wrappedDek: started.wrappedDek,
        header: started.sealer.header,
        context: 'rec:r9|att:OTHER|content',
        recipientKeyPair: me,
        senders: [await me.extractPublicKey()],
      ),
      throwsA(anything),
    );
    await expectLater(
      crypto.openStreamFile(
        wrappedDek: started.wrappedDek,
        header: started.sealer.header,
        context: ctx,
        recipientKeyPair: other,
        senders: [await me.extractPublicKey()],
      ),
      throwsA(anything),
    );
  });
}
