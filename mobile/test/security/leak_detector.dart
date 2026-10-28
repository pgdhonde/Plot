import 'dart:convert';

/// Finds secrets in anything the app sends or prints (ADR-010, Phase 1).
///
/// A secret is caught whether it appears raw, as base64 / base64url (with or
/// without padding), as hex, or **inside** a larger encoded blob: every
/// base64- or hex-looking token is decoded and searched too, so a key that is
/// merely re-encoded or concatenated with other bytes is still found.
class LeakDetector {
  final _byteSecrets = <String, List<int>>{};
  final _textSecrets = <String, String>{};

  /// A binary secret (a key). Searched for in every encoding.
  void addBytes(String label, List<int> bytes) {
    if (bytes.length < 8) {
      throw ArgumentError('$label is too short to search for reliably');
    }
    _byteSecrets[label] = List.unmodifiable(bytes);
  }

  /// A readable secret (a detail the user typed, a code). Case-insensitive.
  void addText(String label, String value) {
    if (value.trim().length < 4) {
      throw ArgumentError('$label is too short to search for reliably');
    }
    _textSecrets[label] = value.toLowerCase();
  }

  int get secretCount => _byteSecrets.length + _textSecrets.length;

  /// Every secret found in [data], described with [where].
  List<String> scan(String where, String data) {
    final found = <String>{};
    final lower = data.toLowerCase();
    final raw = utf8.encode(data);

    for (final e in _textSecrets.entries) {
      if (lower.contains(e.value)) found.add('${e.key} (as text)');
    }
    for (final e in _byteSecrets.entries) {
      final b = e.value;
      if (_containsBytes(raw, b)) found.add('${e.key} (raw)');
      for (final (name, encoded) in _encodings(b)) {
        if (lower.contains(encoded.toLowerCase())) {
          found.add('${e.key} ($name)');
        }
      }
    }
    // Secrets hidden inside larger encoded blobs.
    for (final token in _tokens(data)) {
      final decoded = _decode(token);
      if (decoded == null) continue;
      final decodedText = utf8.decode(decoded, allowMalformed: true);
      for (final e in _byteSecrets.entries) {
        if (_containsBytes(decoded, e.value)) {
          found.add('${e.key} (inside an encoded value)');
        }
      }
      for (final e in _textSecrets.entries) {
        if (decodedText.toLowerCase().contains(e.value)) {
          found.add('${e.key} (inside an encoded value)');
        }
      }
    }
    return [for (final f in found) '$f — $where'];
  }

  static Iterable<(String, String)> _encodings(List<int> b) sync* {
    final b64 = base64Encode(b);
    yield ('base64', b64);
    yield ('base64, no padding', b64.replaceAll('=', ''));
    final b64url = base64UrlEncode(b);
    yield ('base64url', b64url);
    yield ('base64url, no padding', b64url.replaceAll('=', ''));
    yield ('hex', b.map((x) => x.toRadixString(16).padLeft(2, '0')).join());
  }

  static final _tokenPattern = RegExp(r'[A-Za-z0-9+/_\-]{16,}={0,2}');

  static Iterable<String> _tokens(String data) =>
      _tokenPattern.allMatches(data).map((m) => m[0]!);

  static List<int>? _decode(String token) {
    final hex = RegExp(r'^[0-9a-fA-F]+$');
    if (token.length.isEven && hex.hasMatch(token)) {
      return [
        for (var i = 0; i < token.length; i += 2)
          int.parse(token.substring(i, i + 2), radix: 16),
      ];
    }
    var t = token.replaceAll('-', '+').replaceAll('_', '/');
    t = t.replaceAll('=', '');
    while (t.length % 4 != 0) {
      t += '=';
    }
    try {
      return base64Decode(t);
    } on FormatException {
      return null;
    }
  }

  static bool _containsBytes(List<int> haystack, List<int> needle) {
    if (needle.isEmpty || haystack.length < needle.length) return false;
    outer:
    for (var i = 0; i <= haystack.length - needle.length; i++) {
      for (var j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) continue outer;
      }
      return true;
    }
    return false;
  }
}
