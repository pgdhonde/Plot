// ADR-010, Phase 1: "keys never leave the device".
//
// Runs the app's real signup, record, file, sharing and task code against a
// fake server, records everything that leaves the app (every request and every
// log line) and fails if any private key, root key, item key, recovery key,
// typed detail, file content — or the password outside sign-up — appears in
// it, in any encoding.
import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/contact_models.dart';
import 'package:tijori/state/app_state.dart';

import 'fake_tijori_server.dart';
import 'leak_detector.dart';
import 'stored_keys.dart';

const _password = 'Correct-Horse-Battery-42';

/// The details a user types: none may ever be sent in readable form.
const _details = {
  'Insurer': 'HDFC Ergo Optima',
  'Policy reference': 'POL-998877-ZX',
  'Nominee': 'Asha Dhonde',
};
const _edited = 'ICICI Lombard Elevate';
const _taskTitle = 'Renew policy before Diwali';
const _taskNotes = 'Call agent Mehta on 98200 11111';
const _evidence = 'Receipt kept in locker 42';
const _instruction = 'Keep this policy active until 2040';
const _contactPhone = '+91 98111 22222';
const _contactNotes = 'Lives near Kothrud market';
const _fileName = 'Sale deed Wakad.pdf';
const _voiceName = 'Voice note 25 Oct.m4a';

/// Opens a wrapped item key the way the app's envelopes do — the test's own
/// copy of the construction, so if the app's format changes, opening fails
/// and this test says so instead of silently checking nothing.
///   v1: sender (32) | nonce (12) | ct | tag; KEK info "tijori-dek-wrap-v1"
///   v2: 0x02 | same; KEK info "tijori-dek-wrap-v2"; AAD
///       "tijori-v2|wrap|<context>|from:<sender>|to:<recipient>"
/// For v2 the place label isn't in the envelope, so each of [contexts] is
/// tried (made from every ID and field name the app sent).
Future<List<int>?> _unwrapDek(String wrappedB64, SimpleKeyPair keyPair,
    Iterable<String> contexts) async {
  try {
    var raw = base64Decode(wrappedB64);
    final v2 = raw.length == 93 && raw[0] == 2;
    if (v2) raw = raw.sublist(1);
    final senderBytes = raw.sublist(0, 32);
    final sender = SimplePublicKey(senderBytes, type: KeyPairType.x25519);
    final shared = await X25519()
        .sharedSecretKey(keyPair: keyPair, remotePublicKey: sender);
    final kek = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: shared,
      info: utf8.encode(v2 ? 'tijori-dek-wrap-v2' : 'tijori-dek-wrap-v1'),
      nonce: utf8.encode('tijori'),
    );
    final box = SecretBox(
      raw.sublist(44, raw.length - 16),
      nonce: raw.sublist(32, 44),
      mac: Mac(raw.sublist(raw.length - 16)),
    );
    if (!v2) return await AesGcm.with256bits().decrypt(box, secretKey: kek);
    final recipient = base64Encode((await keyPair.extractPublicKey()).bytes);
    for (final context in contexts) {
      try {
        return await AesGcm.with256bits().decrypt(box,
            secretKey: kek,
            aad: utf8.encode('tijori-v2|wrap|$context'
                '|from:${base64Encode(senderBytes)}|to:$recipient'));
      } catch (_) {
        // Not this place.
      }
    }
    return null;
  } catch (_) {
    return null;
  }
}

/// Every place label the app could have used, from the IDs and field names
/// in what it sent.
Set<String> _placesFrom(List<RecordedRequest> requests) {
  final ids = <String>{};
  final fieldKeys = <String>{};
  void walk(Object? json) {
    if (json is Map) {
      for (final e in json.entries) {
        final k = e.key.toString();
        if ((k == 'id' || k == 'record_id') && e.value is String) {
          ids.add(e.value as String);
        }
        if (k == 'field_key' && e.value is String) fieldKeys.add(e.value as String);
        if (k == 'recipient_wrapped_deks' && e.value is Map) {
          fieldKeys.addAll((e.value as Map).keys.map((x) => '$x'));
        }
        walk(e.value);
      }
    } else if (json is List) {
      json.forEach(walk);
    }
  }

  for (final r in requests) {
    ids.addAll(r.path.split('/').where((s) => s.isNotEmpty));
    if (r.body.isNotEmpty) walk(jsonDecode(r.body));
  }
  return {
    for (final r in ids) ...[
      for (final f in fieldKeys) SealContext.field(r, f),
      SealContext.instruction(r),
      SealContext.contactDetails(r),
      SealContext.flowAuthority(r),
      for (var n = 0; n < 8; n++) SealContext.flowStep(r, n),
      for (final x in ids)
        for (final part in const ['name', 'content', 'evidence']) ...[
          SealContext.attachment(r, x, part),
          SealContext.activity(r, x, part),
        ],
    ],
  };
}

/// Every wrapped item key in a request body, wherever it sits.
Iterable<String> _wrappedKeys(Object? json) sync* {
  if (json is Map) {
    for (final e in json.entries) {
      final k = e.key.toString();
      final v = e.value;
      if (v is String &&
          v.isNotEmpty &&
          (k == 'wrapped_dek' || k.endsWith('_wrapped_dek'))) {
        yield v;
      } else if ((k == 'wraps' || k == 'recipient_wrapped_deks') && v is Map) {
        for (final w in v.values) {
          if (w is String && w.isNotEmpty) yield w;
        }
      } else {
        yield* _wrappedKeys(v);
      }
    }
  } else if (json is List) {
    for (final x in json) {
      yield* _wrappedKeys(x);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('the leak detector catches a key however it is encoded', () {
    final key = List<int>.generate(32, (i) => (i * 37 + 11) % 256);
    final detector = LeakDetector()
      ..addBytes('root key', key)
      ..addText('typed detail', 'HDFC Ergo Optima');

    expect(detector.scan('a', 'nothing secret here'), isEmpty);
    expect(
        detector.scan('b', jsonEncode({'k': base64Encode(key)})), isNotEmpty);
    expect(detector.scan('c', base64UrlEncode(key).replaceAll('=', '')),
        isNotEmpty);
    expect(
        detector.scan(
            'd', key.map((b) => b.toRadixString(16).padLeft(2, '0')).join()),
        isNotEmpty);
    // Hidden inside a bigger blob, at an offset that breaks base64 alignment.
    final blob = base64Encode([7, ...key, 9, 9]);
    expect(detector.scan('e', '{"x":"$blob"}'), isNotEmpty);
    expect(detector.scan('f', 'insurer: hdfc ergo optima'), isNotEmpty);
    expect(detector.scan('g', base64Encode(utf8.encode('HDFC Ergo Optima'))),
        isNotEmpty);
  });

  test('no key, typed detail or file ever leaves the app', () async {
    final crypto = CryptoService();
    final friend = await crypto.generateKeyPair();
    final friendPublic = await friend.extractPublicKey();
    final server =
        FakeTijoriServer(friendPublicKey: base64Encode(friendPublic.bytes));
    final store = SecureStore();
    final state = AppState(
      api: ApiClient(baseUrl: 'http://test', client: server.client),
      crypto: crypto,
      store: store,
    );

    final logs = <String>[];
    var backupCodes = <String>[];
    final originalDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => logs.add('$message');
    addTearDown(() => debugPrint = originalDebugPrint);

    final document = Uint8List.fromList(
        utf8.encode('%PDF-1.7 Sale deed of flat B-1203 Wakad, Pune') +
            List<int>.generate(512, (i) => (i * 31 + 7) % 256));
    final voice = Uint8List.fromList(
        List<int>.generate(2048, (i) => (i * 13 + 101) % 256));

    await runZoned(
      () async {
        // 1. Sign-up and key setup.
        var session = await state.startSignup(
          displayName: 'Pournima',
          email: 'p@example.com',
          mobile: '+919800000000',
          password: _password,
        );
        session = await state.verifySignupCode(session, 'email', '123456');
        session = await state.verifySignupCode(session, 'mobile', '654321');
        await state.completeSignup(session);
        expect(state.error, isNull, reason: 'sign-up failed: ${state.error}');
        expect(state.authenticated, isTrue);

        // 2. A family and a record with private details.
        await state.createFamily('Dhonde');
        final record = await state.createRecord(
          categoryId: 'insurance',
          subtype: 'Health',
          title: 'Home cover',
          fieldValues: _details,
        );

        // 3. Editing a detail.
        await state.editRecord(record: record, changed: {'Insurer': _edited});

        // 4. A document and a voice note.
        await state.uploadAttachment(
          recordId: record.id,
          bytes: document,
          fileName: _fileName,
          mimeType: 'application/pdf',
        );
        await state.uploadAttachment(
          recordId: record.id,
          bytes: voice,
          fileName: _voiceName,
          mimeType: 'audio/mp4',
          kind: 'audio',
        );

        // 5. Sharing with a family member.
        await state.shareRecord(
          record: record,
          email: FakeTijoriServer.friendEmail,
          fieldKeys: const ['Insurer', 'Nominee'],
        );

        // 6. A task: evidence, then assigned to the family member.
        var task = await state.createActivity(
          recordId: record.id,
          kind: 'Task',
          title: _taskTitle,
          notes: _taskNotes,
        );
        task = await state.saveEvidence(task, _evidence);
        await state.assignTask(task, FakeTijoriServer.friendEmail);

        // 7. The family instruction and a person's private details.
        await state.saveInstruction(
            recordId: record.id, instruction: _instruction);
        await state.loadContacts();
        await state.saveContactDetails(
          'c1',
          const ContactDetails(phone: _contactPhone, notes: _contactNotes),
        );

        // 8. The Emergency Kit: 10 backup codes (ADR-006).
        expect(state.needsEmergencyKit, isTrue);
        backupCodes = await state.createBackupCodes(_password);
        expect(state.needsEmergencyKit, isFalse);
      },
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => logs.add(line),
      ),
    );

    expect(server.unknown, isEmpty,
        reason: 'the app called endpoints the fake server does not know — '
            'update fake_tijori_server.dart: ${server.unknown}');

    // --- The secrets this run created -------------------------------------
    final detector = LeakDetector();
    final urk = await openStoredRootKey(store, crypto);
    detector.addBytes('root key (URK)', urk);
    detector.addBytes('device private key',
        base64Decode((await store.readDevicePrivateKey())!));
    final accountPrivate = await crypto.decryptSecret(
      wrappingKey: SecretKey(urk),
      ciphertext: (await store.readAccountEncryptedPrivateKey())!,
      nonce: (await store.readAccountPrivateKeyNonce())!,
    );
    detector.addBytes('account private key', accountPrivate);
    // The account signing key (ADR-007): only its locked copy may leave.
    expect(server.signingKey['encrypted_private_key'], isNotNull);
    detector.addBytes(
        'signing key',
        await crypto.unlockSigningKey(
          rootKey: SecretKey(urk),
          ciphertext: server.signingKey['encrypted_private_key']!,
          nonce: server.signingKey['nonce']!,
          userId: 'u1',
        ));
    final recovery = state.recoveryKeyForBackup;
    if (recovery != null) {
      detector.addText('recovery key (as shown)', recovery);
      // Rebuilt by position: every 9th character is a separator. The app's
      // recoveryKeyFromString strips every "-", but "-" is also part of the
      // base64url alphabet, so it fails for about half of all keys (reported;
      // ADR-006 replaces this key with backup codes).
      final b64 = StringBuffer();
      for (var i = 0; i < recovery.length; i++) {
        if (i % 9 != 8) b64.write(recovery[i]);
      }
      detector.addBytes(
          'recovery key', base64Url.decode(base64Url.normalize('$b64')));
    }

    // Every item key the app wrapped, opened with the owner's or the family
    // member's private key.
    final accountKeyPair = await X25519().newKeyPairFromSeed(accountPrivate);
    var itemKeys = 0;
    final unopened = <String>[];
    final places = _placesFrom(server.requests);
    for (final r in server.requests) {
      if (r.body.isEmpty) continue;
      for (final wrapped in _wrappedKeys(jsonDecode(r.body))) {
        final dek = await _unwrapDek(wrapped, accountKeyPair, places) ??
            await _unwrapDek(wrapped, friend, places);
        if (dek == null) {
          unopened.add(r.label);
        } else {
          detector.addBytes('item key #${++itemKeys} (from ${r.label})', dek);
        }
      }
    }
    expect(unopened, isEmpty,
        reason: 'wrapped keys the test could not open — has the envelope '
            'format changed? Update _unwrapDek: $unopened');
    // Fields, edit, 2 files × (name + content), share, task, evidence,
    // assignment, instruction, contact details.
    expect(itemKeys, greaterThanOrEqualTo(14),
        reason: 'too few item keys found; the test is not checking enough');

    // Backup codes, as shown and as typed (no dashes).
    expect(backupCodes, hasLength(10));
    for (final (i, code) in backupCodes.indexed) {
      detector
        ..addText('backup code ${i + 1}', code)
        ..addText('backup code ${i + 1} (typed)', code.replaceAll('-', ''));
    }

    // Typed details and file contents.
    for (final e in _details.entries) {
      detector.addText('detail "${e.key}"', e.value);
    }
    detector
      ..addText('edited detail', _edited)
      ..addText('task title', _taskTitle)
      ..addText('task notes', _taskNotes)
      ..addText('evidence note', _evidence)
      ..addText('instruction', _instruction)
      ..addText('contact phone', _contactPhone)
      ..addText('contact notes', _contactNotes)
      ..addText('file name', _fileName)
      ..addText('voice note name', _voiceName)
      ..addText('document text', 'Sale deed of flat B-1203')
      ..addBytes('document content', document.sublist(60, 160))
      ..addBytes('voice note content', voice.sublist(100, 200));

    // --- ADR-005 F3: neither the root key nor the account private key is
    // kept in readable form on the device.
    expect(await store.readUserRootKey(), isNull);
    final atRest = LeakDetector()
      ..addBytes('root key (URK)', urk)
      ..addBytes('account private key', accountPrivate);
    final storedLeaks = [
      for (final (i, e) in (await storedEntries()).indexed)
        ...atRest.scan('stored entry $i', e),
    ];
    expect(storedLeaks, isEmpty, reason: storedLeaks.join('\n'));

    // --- Scan everything that left the app ---------------------------------
    final leaks = <String>[
      for (final r in server.requests) ...detector.scan(r.label, r.all),
      for (final (i, line) in logs.indexed)
        ...detector.scan('log line $i', line),
    ];
    // The password may go only to sign-up / sign-in, and nowhere else.
    for (final r in server.requests) {
      if (r.all.contains(_password) &&
          r.path != '/auth/signup/start' &&
          r.path != '/auth/login' &&
          // The server checks it before replacing the backup codes.
          r.path != '/crypto/recovery-codes' &&
          r.path != '/auth/register') {
        leaks.add('password — ${r.label}');
      }
    }
    for (final line in logs) {
      if (line.contains(_password)) leaks.add('password — a log line');
    }

    expect(leaks, isEmpty,
        reason: 'secrets left the app (${detector.secretCount} secrets '
            'checked across ${server.requests.length} requests and '
            '${logs.length} log lines)');
  });
}
