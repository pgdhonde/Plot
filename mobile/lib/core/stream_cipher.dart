import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// "Tijori stream v1" (ADR-023): a file encrypted in 1 MiB chunks.
///
/// This is the STREAM construction over AES-256-GCM with an HKDF file key
/// (the design behind Google Tink's AES-GCM-HKDF streaming AEAD). Do not
/// change any byte of it: files already stored must keep opening, and the
/// partner reference (backend/tools/stream_v1.py) must give the same bytes.
///
///   header (45)  "TJS1" | 0x01 | log2(chunk size) = 20 | salt[32] | prefix[7]
///   file key     HKDF-SHA256(ikm = DEK, salt = salt,
///                            info = "tijori-stream-v1|" + context), 32 bytes
///   chunk i      nonce = prefix | uint32_be(i) | last (0x01 final, 0x00 else)
///                ct_i  = AES-256-GCM(file key, nonce, chunk_i, aad = header)
///
/// Every chunk except the last holds exactly [streamChunkSize] bytes; an
/// empty file is one empty final chunk. A file is complete only when the
/// final chunk opens with the last flag: never show, save or share a file
/// that has not been opened to the end.
const int streamChunkSize = 1 << 20;
const int streamChunkLog2 = 20;
const int streamHeaderLength = 45;
const int streamTagLength = 16;
const List<int> _magic = [0x54, 0x4A, 0x53, 0x31]; // "TJS1"
const int _version = 1;
const int _saltLength = 32;
const int _prefixLength = 7;
const int _maxChunks = 0xFFFFFFFF;

/// How many chunks a file of [size] bytes takes (at least one).
int streamChunkCount(int size) {
  if (size < 0) throw ArgumentError.value(size, 'size');
  return size == 0 ? 1 : (size + streamChunkSize - 1) ~/ streamChunkSize;
}

/// Plain bytes in chunk [index] of a file of [size] bytes.
int streamPlainChunkLength(int size, int index) {
  final count = streamChunkCount(size);
  if (index < 0 || index >= count) throw RangeError.index(index, count);
  return index < count - 1 ? streamChunkSize : size - index * streamChunkSize;
}

/// Encrypted bytes in chunk [index] of a file of [size] bytes.
int streamCipherChunkLength(int size, int index) =>
    streamPlainChunkLength(size, index) + streamTagLength;

/// Cuts [input] (a file being read, in pieces of any size) into pieces of
/// exactly [size] bytes; the last may be shorter. An empty input gives one
/// empty piece, matching an empty file's single empty chunk.
Stream<Uint8List> rechunk(Stream<List<int>> input, [int size = streamChunkSize]) async* {
  final buffer = BytesBuilder(copy: false);
  var any = false;
  await for (final part in input) {
    var offset = 0;
    while (offset < part.length) {
      final take = (size - buffer.length).clamp(0, part.length - offset);
      buffer.add(part.sublist(offset, offset + take));
      offset += take;
      if (buffer.length == size) {
        any = true;
        yield buffer.takeBytes();
      }
    }
  }
  if (buffer.length > 0 || !any) yield buffer.takeBytes();
}

/// The server doesn't take chunked files for this record (switched off, or
/// not for its category). Nothing was uploaded; a file up to 10 MB can go up
/// whole instead.
class StreamFilesUnavailable implements Exception {
  const StreamFilesUnavailable();
}

/// The chunks could not be opened: tampered, reordered, cut short, or not
/// this file. Nothing from a file that throws this may be shown.
class StreamFileException implements Exception {
  const StreamFileException(this.message);
  final String message;

  @override
  String toString() => 'StreamFileException: $message';
}

final AesGcm _aead = AesGcm.with256bits();

Uint8List _buildHeader(List<int> salt, List<int> prefix) => Uint8List.fromList(
    [..._magic, _version, streamChunkLog2, ...salt, ...prefix]);

Future<SecretKey> _fileKey(SecretKey dek, List<int> salt, String context) =>
    Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: dek,
      nonce: salt,
      info: utf8.encode('tijori-stream-v1|$context'),
    );

Uint8List _nonce(List<int> prefix, int index, bool last) {
  final n = Uint8List(12)..setRange(0, _prefixLength, prefix);
  ByteData.sublistView(n).setUint32(_prefixLength, index, Endian.big);
  n[11] = last ? 1 : 0;
  return n;
}

/// Encrypts one file, chunk by chunk, in order.
class StreamSealer {
  StreamSealer._(this.header, this._key, this._prefix);

  /// [salt] (32) and [prefix] (7) must be fresh random bytes for every file;
  /// they are parameters only so tests can use fixed values.
  static Future<StreamSealer> create({
    required SecretKey dek,
    required String context,
    required List<int> salt,
    required List<int> prefix,
  }) async {
    if (salt.length != _saltLength || prefix.length != _prefixLength) {
      throw ArgumentError('salt must be 32 bytes and prefix 7 bytes');
    }
    return StreamSealer._(
      _buildHeader(salt, prefix),
      await _fileKey(dek, salt, context),
      Uint8List.fromList(prefix),
    );
  }

  /// The 45-byte header; stored with the file and bound into every chunk.
  final Uint8List header;
  final SecretKey _key;
  final Uint8List _prefix;
  int _next = 0;
  bool _finished = false;

  int get chunksSealed => _next;
  bool get finished => _finished;

  /// Seals the next chunk. Every chunk but the last must be exactly
  /// [streamChunkSize] bytes; [last] marks the final one.
  Future<Uint8List> sealNext(List<int> chunk, {required bool last}) async {
    if (_finished) throw StateError('The file is already finished');
    if (last ? chunk.length > streamChunkSize : chunk.length != streamChunkSize) {
      throw ArgumentError('Wrong chunk length ${chunk.length}');
    }
    if (_next > _maxChunks) throw StateError('File too large');
    final box = await _aead.encrypt(
      chunk,
      secretKey: _key,
      nonce: _nonce(_prefix, _next, last),
      aad: header,
    );
    _next++;
    _finished = last;
    return Uint8List.fromList([...box.cipherText, ...box.mac.bytes]);
  }
}

/// Opens one file, chunk by chunk, in order.
class StreamOpener {
  StreamOpener._(this._header, this._key, this._prefix);

  static Future<StreamOpener> create({
    required SecretKey dek,
    required String context,
    required List<int> header,
  }) async {
    if (header.length != streamHeaderLength ||
        header[0] != _magic[0] ||
        header[1] != _magic[1] ||
        header[2] != _magic[2] ||
        header[3] != _magic[3]) {
      throw const StreamFileException('Not a Tijori stream file');
    }
    if (header[4] != _version || header[5] != streamChunkLog2) {
      throw const StreamFileException('Unsupported stream format');
    }
    final salt = header.sublist(6, 6 + _saltLength);
    final prefix = header.sublist(6 + _saltLength);
    return StreamOpener._(
      Uint8List.fromList(header),
      await _fileKey(dek, salt, context),
      Uint8List.fromList(prefix),
    );
  }

  final Uint8List _header;
  final SecretKey _key;
  final Uint8List _prefix;
  int _next = 0;
  bool _finished = false;

  int get chunksOpened => _next;

  /// True only after the final chunk opened with its last flag.
  bool get finished => _finished;

  /// Opens the next chunk. [last] says whether the caller expects it to be
  /// the final one; a chunk sealed with the other flag fails to open, so a
  /// shortened or lengthened file is caught.
  Future<Uint8List> openNext(List<int> chunk, {required bool last}) async {
    if (_finished) {
      throw const StreamFileException('Data after the end of the file');
    }
    if (chunk.length < streamTagLength ||
        chunk.length > streamChunkSize + streamTagLength) {
      throw const StreamFileException('Wrong chunk length');
    }
    if (_next > _maxChunks) throw const StreamFileException('Too many chunks');
    final List<int> clear;
    try {
      clear = await _aead.decrypt(
        SecretBox(
          chunk.sublist(0, chunk.length - streamTagLength),
          nonce: _nonce(_prefix, _next, last),
          mac: Mac(chunk.sublist(chunk.length - streamTagLength)),
        ),
        secretKey: _key,
        aad: _header,
      );
    } on SecretBoxAuthenticationError {
      throw const StreamFileException('A chunk failed to verify');
    }
    if (!last && clear.length != streamChunkSize) {
      throw const StreamFileException('Wrong chunk length');
    }
    _next++;
    _finished = last;
    return Uint8List.fromList(clear);
  }

  /// Throws unless the whole file has been opened.
  void ensureFinished() {
    if (!_finished) throw const StreamFileException('The file is incomplete');
  }
}
