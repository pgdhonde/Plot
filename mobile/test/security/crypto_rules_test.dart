// ADR-010, Phase 1 #2: crypto rules, checked on every build.
//
// CodeQL cannot read Dart, so these rules read the app's source directly.
//
// R1  No logging of key material.
// R2  The crypto code cannot talk to the outside (network, files, storage).
// R3  Raw key bytes are extracted only in approved files.
// R4  The encryption format cannot change silently: the functions that define
//     it are fingerprinted in envelope_fingerprint.json. To change them on
//     purpose, bump the envelope version and regenerate the fingerprint:
//
//       UPDATE_ENVELOPE_FINGERPRINT=1 ENVELOPE_VERSION=<n> \
//         flutter test test/security/crypto_rules_test.dart
//
//     and update the ADR that describes the format.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

const _cryptoFile = 'lib/core/crypto_service.dart';
const _fingerprintFile = 'test/security/envelope_fingerprint.json';

/// Whole files in the encryption format too (ADR-008: the browser's storage
/// lock lives in JavaScript), fingerprinted as "file:<path>".
const _fingerprintedFiles = ['web/tijori_keys.js'];

/// R3: the only files allowed to pull raw bytes out of a key.
const _keyExtractionAllowed = {
  'lib/core/crypto_service.dart',
  'lib/state/app_state.dart',
  'lib/core/secure_store.dart',
};

/// R4: the functions that define the encrypted formats and key sizes.
const _envelopeFunctions = [
  'randomBytes',
  'generateKeyPair',
  'generateUserRootKey',
  'generateRecoveryKey',
  'recoveryKeyToString',
  'recoveryKeyFromString',
  'encryptSecret',
  'decryptSecret',
  'wrapSecretForRecipient',
  'unwrapSecretForRecipient',
  '_deriveDeviceWrapKey',
  'encryptField',
  'decryptField',
  'encryptBytes',
  'decryptBytes',
  'rewrapDekForRecipient',
  '_wrapDek',
  '_unwrapDek',
  'deriveLegacyPasswordKek',
  // Envelope v2 (ADR-005 F2), envelope version 3. openUnverifiedDelivery
  // also opens v2 partner deliveries bound to their delivery and file
  // (ADR-017), envelope version 8.
  'openUnverifiedDelivery',
  '_dataAad',
  '_wrapAad',
  '_openData',
  '_wrapDekV1',
  '_openWrapV1',
  '_sameBytes',
  '_deriveDekWrapKey',
  // Signing key and device list (ADR-007 Part 2), envelope version 4.
  'generateSigningKeyPair',
  'signingKeyPairFromSeed',
  '_signingKeyAad',
  'lockSigningKey',
  'unlockSigningKey',
  'deviceListPayload',
  '_deviceListMessage',
  'signDeviceList',
  'verifyDeviceList',
  // Linking a device (ADR-007 Part 3), envelope version 5.
  'linkCode',
  // Confirming family members (ADR-007 Part 4), envelope version 6.
  'confirmPictureIndexes',
  // Backup codes (ADR-006), envelope version 2.
  'generateBackupCode',
  'normalizeBackupCode',
  '_backupCodeHkdf',
  'backupCodeLookupId',
  '_backupCodeAad',
  'lockRootKeyWithBackupCode',
  'unlockRootKeyWithBackupCode',
];

// ---------------------------------------------------------------------------
// Rules (pure functions, so each can be checked against planted examples)
// ---------------------------------------------------------------------------

final _logCall = RegExp(r'(debugPrint|(?<![.\w])print|developer\.log|\blog)\(');
final _keyWord = RegExp(
  r'(key|urk|dek|private|secret|recovery|wrapped|seed|mnemonic|passphrase)',
  caseSensitive: false,
);

/// R1: log lines that mention key material.
List<String> loggingViolations(Map<String, String> files) => [
      for (final f in files.entries)
        for (final (i, line) in const LineSplitter().convert(f.value).indexed)
          if (_logCall.hasMatch(line) &&
              _keyWord
                  .hasMatch(line.substring(_logCall.firstMatch(line)!.start)))
            '${f.key}:${i + 1}: ${line.trim()}',
    ];

const _forbiddenInCrypto = [
  'package:http/',
  'dart:io',
  'api_client',
  'flutter_secure_storage',
  'path_provider',
  'shared_preferences',
  'package:flutter/',
];

/// R2: imports that would let the crypto code reach the outside world.
List<String> cryptoImportViolations(String source) => [
      for (final line in const LineSplitter().convert(source))
        if (line.trimLeft().startsWith('import ') &&
            _forbiddenInCrypto.any(line.contains))
          line.trim(),
    ];

final _keyExtraction = RegExp(r'extractPrivateKeyBytes\(|\.extractBytes\(');

/// R3: raw key extraction outside the approved files.
List<String> keyExtractionViolations(Map<String, String> files) => [
      for (final f in files.entries)
        if (!_keyExtractionAllowed.contains(f.key))
          for (final (i, line) in const LineSplitter().convert(f.value).indexed)
            if (_keyExtraction.hasMatch(line))
              '${f.key}:${i + 1}: ${line.trim()}',
    ];

/// R4: one member's source, from its declaration to its closing brace (or
/// the end of an `=>` body), without comments and **without any whitespace**,
/// so reformatting (re-indenting, joining or splitting lines) never trips
/// the check — only a change to the code itself does.
String? memberSource(String source, String name) {
  final lines = const LineSplitter().convert(source);
  // A declaration starts at the member indent with its type or modifier —
  // never an indented call site like "        await name(".
  // Parentheses are allowed for record types, e.g. "Future<(SecretKey, int)>".
  final decl =
      RegExp(r'^  [A-Za-z_][\w<>?, ()]*\b' + RegExp.escape(name) + r'\(');
  final start = lines.indexWhere(decl.hasMatch);
  if (start < 0) return null;
  // Block body or `=>` body? Decided by what follows the parameter list —
  // not by an `=>` that merely appears inside the body.
  final rest = lines.skip(start).join('\n');
  final opener =
      RegExp(r'\)\s*(async\*?\s*|sync\*\s*)?(\{|=>)').firstMatch(rest);
  final arrow = opener != null && opener[2] == '=>';
  final body = <String>[];
  for (var i = start; i < lines.length; i++) {
    final line = lines[i];
    body.add(line);
    // dart format closes a class member with "  }" on its own line.
    if (!arrow && i > start && RegExp(r'^  }\s*$').hasMatch(line)) break;
    if (arrow && line.trimRight().endsWith(';')) break;
  }
  return body
      .map((l) => l.replaceFirst(RegExp(r'//.*$'), ''))
      .join()
      .replaceAll(RegExp(r'\s+'), '');
}

Future<Map<String, String>> envelopeFingerprints(String source) async {
  final out = <String, String>{};
  for (final name in _envelopeFunctions) {
    final src = memberSource(source, name);
    if (src == null) {
      out[name] = 'MISSING';
      continue;
    }
    // Captured whole: a block ends with "}", an `=>` body with ";".
    if (!src.endsWith('}') && !src.endsWith(';')) {
      out[name] = 'INCOMPLETE';
      continue;
    }
    final hash = await Sha256().hash(utf8.encode(src));
    out[name] =
        hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
  for (final path in _fingerprintedFiles) {
    final file = File(path);
    if (!file.existsSync()) {
      out['file:$path'] = 'MISSING';
      continue;
    }
    // Like functions: comments and whitespace don't count.
    final code = const LineSplitter()
        .convert(file.readAsStringSync())
        .map((l) => l.replaceFirst(RegExp(r'^\s*//.*$'), ''))
        .join()
        .replaceAll(RegExp(r'\s+'), '');
    final hash = await Sha256().hash(utf8.encode(code));
    out['file:$path'] =
        hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
  return out;
}

Map<String, String> _libSources() => {
      for (final f in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart')))
        f.path.replaceAll(r'\', '/'): f.readAsStringSync(),
    };

void main() {
  group('crypto rules', () {
    test('R1: no logging of key material', () {
      expect(loggingViolations(_libSources()), isEmpty,
          reason: 'never log keys, even while debugging');
    });

    test('R2: the crypto code cannot reach the network, files or storage', () {
      expect(
          cryptoImportViolations(File(_cryptoFile).readAsStringSync()), isEmpty,
          reason: '$_cryptoFile must only compute');
    });

    test('R3: raw key bytes are extracted only in approved files', () {
      expect(keyExtractionViolations(_libSources()), isEmpty,
          reason: 'approved files: $_keyExtractionAllowed — adding one needs '
              'security review (ADR-010)');
    });

    test('R4: the encryption format does not change silently', () async {
      final current =
          await envelopeFingerprints(File(_cryptoFile).readAsStringSync());
      expect(
          current.entries
              .where((e) => e.value == 'MISSING' || e.value == 'INCOMPLETE')
              .map((e) => e.key),
          isEmpty,
          reason: 'a fingerprinted function was renamed or removed — update '
              '_envelopeFunctions with security review');

      final file = File(_fingerprintFile);
      final env = Platform.environment;
      if (env['UPDATE_ENVELOPE_FINGERPRINT'] == '1') {
        final previous = file.existsSync()
            ? (jsonDecode(file.readAsStringSync())['envelope_version'] as int)
            : 0;
        final version = int.tryParse(env['ENVELOPE_VERSION'] ?? '');
        if (version == null || version <= previous) {
          fail('set ENVELOPE_VERSION to a number above $previous');
        }
        file.writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
          'envelope_version': version,
          'note': 'Regenerate only with a reviewed envelope version bump '
              '(see crypto_rules_test.dart).',
          'functions': current,
        }));
        return;
      }

      expect(file.existsSync(), isTrue, reason: '$_fingerprintFile is missing');
      final saved = (jsonDecode(file.readAsStringSync())['functions'] as Map)
          .cast<String, String>();
      final changed = [
        for (final name in current.keys)
          if (saved[name] != current[name]) name,
      ];
      expect(changed, isEmpty,
          reason: 'the encryption format code changed: $changed. If this is '
              'intended, bump the envelope version, regenerate '
              '$_fingerprintFile (see the top of this file) and update the ADR. '
              'This needs security review.');
    });
  });

  group('the rules catch planted problems', () {
    test('R1', () {
      expect(
          loggingViolations({
            'a.dart': "debugPrint('urk: \$urk');\nprint(privateKeyB64);",
            'b.dart': "debugPrint('Share failed: \$e');",
          }),
          hasLength(2));
    });

    test('R2', () {
      expect(
          cryptoImportViolations("import 'dart:convert';\n"
              "import 'package:http/http.dart' as http;\n"
              "import 'dart:io';"),
          hasLength(2));
    });

    test('R3', () {
      expect(
          keyExtractionViolations({
            'lib/widgets/x.dart': 'final b = await key.extractBytes();',
            'lib/core/crypto_service.dart': 'await k.extractPrivateKeyBytes();',
          }),
          hasLength(1));
    });

    test('R4', () async {
      const before = '''
class C {
  Future<String> _wrapDek({required int a}) async {
    // HKDF info
    return 'tijori-dek-wrap-v1';
  }
}
''';
      final reformatted = before.replaceAll('    return', '      return  ');
      final changed = before.replaceAll('v1', 'v2');
      String? f(String s) => memberSource(s, '_wrapDek');
      expect(f(before), isNotNull);
      expect(f(reformatted), f(before), reason: 'formatting is ignored');

      // Joining split lines (what dart format does) is not a change either.
      const split = '''
class C {
  Future<String> _wrapDek({required int a}) async {
    final x = value
        .replaceAll('-', '')
        .trim();
    return x;
  }
}
''';
      final joined = split.replaceAll(
          "value\n        .replaceAll('-', '')\n        .trim();",
          "value.replaceAll('-', '').trim();");
      expect(joined, isNot(split));
      expect(f(joined), f(split), reason: 'line joining is ignored');

      // An indented call site is never mistaken for the declaration.
      const callFirst = '''
class C {
  Future<void> user() async {
    final k =
        await _wrapDek(a: 1);
  }

  Future<String> _wrapDek({required int a}) async {
    return 'tijori-dek-wrap-v1';
  }
}
''';
      expect(f(callFirst), contains('tijori-dek-wrap-v1'),
          reason: 'the declaration, not the call, is fingerprinted');
      expect(f(callFirst), isNot(contains('user')));
      expect(f(changed), isNot(f(before)), reason: 'a real change is caught');

      // An `=>` inside a block body must not cut the fingerprint short.
      const block = '''
class C {
  Uint8List randomBytes(int length) {
    final list = List<int>.generate(length, (_) => next());
    final extra = 1;
    return Uint8List.fromList(list);
  }

  void other() {}
}
''';
      final laterChange = block.replaceAll('extra = 1', 'extra = 2');
      String? g(String s) => memberSource(s, 'randomBytes');
      expect(g(laterChange), isNot(g(block)),
          reason: 'a change after an inner => is still caught');
      expect(g(block), isNot(contains('other')),
          reason: 'the next member is not included');

      // A real `=>` member ends at its semicolon.
      const arrow = '''
class C {
  Future<SimpleKeyPair> generateKeyPair() => _kem.newKeyPair();
  int next() => 4;
}
''';
      expect(memberSource(arrow, 'generateKeyPair'), isNot(contains('next')));
    });
  });
}
