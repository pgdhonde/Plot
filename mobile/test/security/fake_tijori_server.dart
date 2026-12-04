import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// One request the app sent.
class RecordedRequest {
  RecordedRequest(this.method, this.path, this.headers, this.body);
  final String method;
  final String path;
  final Map<String, String> headers;
  final String body;

  String get label => '$method $path';

  /// Everything about the request, for scanning.
  String get all => '$label\n${jsonEncode(headers)}\n$body';
}

/// An in-memory stand-in for the Tijori API, just enough for the flows in
/// key_leak_test.dart. It records every request so nothing the app sends can
/// go unchecked, and answers like the real server (ciphertext in, ciphertext
/// out). Unknown writes get 404 so a flow that drifts from the API fails
/// loudly instead of passing silently.
class FakeTijoriServer {
  FakeTijoriServer({required this.friendPublicKey});

  /// The other family member's public key (base64), for sharing and tasks.
  /// A test may change it to play a server that swaps keys.
  String friendPublicKey;
  static const friendEmail = 'asha@example.com';

  final requests = <RecordedRequest>[];
  final unknown = <String>[];

  String? _accountPublicKey;
  final _families = <Map<String, dynamic>>[];
  final _records = <String, Map<String, dynamic>>{};
  final _activities = <String, Map<String, dynamic>>{};
  var _seq = 0;
  String? _backupCodesMade;
  String? _encryptedAccountPrivateKey;
  String? _accountPrivateKeyNonce;

  /// Backup-code copies by lookup ID, as the real server keeps them.
  final _codeCopies = <String, Map<String, dynamic>>{};
  final _usedCodes = <String>{};
  int get _unusedCodes =>
      _codeCopies.keys.where((id) => !_usedCodes.contains(id)).length;

  /// The codes "sent" by email and SMS when recovery starts.
  static const recoveryEmailCode = '111111';
  static const recoveryMobileCode = '222222';
  static const _recoveryToken = 'recovery-token-0123456789abcdef';

  /// Puts a record owned by someone else into the active family, as a
  /// server would list a record shared with me.
  void addRecord(Map<String, dynamic> record) =>
      _records[record['id'] as String] = record;

  /// Attached files by id, as uploaded (sealed name and content), plus
  /// what a test adds for a record shared with me (ADR-013).
  final attachments = <String, Map<String, dynamic>>{};

  /// Shares the app made, as the server stores them.
  final shares = <Map<String, dynamic>>[];

  /// File keys sent for shares after an upload: attachment id → wraps.
  final shareWraps = <String, List<dynamic>>{};

  /// Consent records the app sent, in order.
  final consents = <Map<String, dynamic>>[];

  /// Simulates the consent records being unavailable.
  bool failConsents = false;

  /// Inbox accepts the app sent (ADR-005 F2: the record is made on the
  /// phone; only its ID is sent here).
  final inboxAccepts = <Map<String, dynamic>>[];

  /// ADR-017: sealed content of files partners delivered, by
  /// "<delivery id>/<file id>".
  final deliveryFiles = <String, Map<String, dynamic>>{};

  /// Partner connections as the server lists them, and the answers the app
  /// sent: (connection id, action, body).
  final partnerConnections = <Map<String, dynamic>>[];
  final partnerDecisions = <(String, String, Map<String, dynamic>)>[];

  /// Records the app deleted.
  final deletedRecords = <String>[];

  /// Device-bound sign-in token handed out by setup (ADR-007).
  static const deviceToken = 'device-token-d1';

  /// When set, requests made with [deviceToken] are refused as from a
  /// removed device.
  bool deviceRemoved = false;

  /// The account signing key as published (ADR-007 Part 2); tests may
  /// clear or swap it.
  Map<String, String> signingKey = {};

  /// The stored signed device list: version, payload, signature.
  Map<String, dynamic> signedList = {
    'version': 0,
    'payload': '',
    'signature': ''
  };

  /// Every signed list the app uploaded, in order.
  final signedLists = <Map<String, dynamic>>[];

  /// The account's devices as the server lists them (id → public key).
  final devices = <String, String>{};

  /// The current link session (ADR-007 Part 3), as the server keeps it.
  Map<String, dynamic>? linkSession;

  /// A test may make the typed-code lookup hand out another device key, as
  /// a dishonest server would.
  String? swapLinkKey;

  /// When set, every request is refused as a web sign-in past its 12 hours.
  bool webSessionOver = false;

  /// Browsers trusted with "Trust this browser" (ADR-008).
  final trusted = <String>[];

  /// Every device enrolment the app sent.
  final enrolments = <Map<String, dynamic>>[];

  /// Simulates the server being unreachable for device enrolment.
  bool failEnrolments = false;

  /// Simulates no internet at all.
  bool offline = false;

  /// The password set at signup, for `/auth/check-password`.
  String? _password;

  String _id(String prefix) => '$prefix${++_seq}';

  /// An expected "404 not found" (as opposed to an endpoint we don't know).
  // Distinct markers: `const Object()` would make them all the same object.
  static final _notFound = Object();
  static final _noContent = Object();
  static final _forbidden = Object();
  static final _conflict = Object();

  http.Client get client => MockClient(_handle);

  Future<http.Response> _handle(http.Request req) async {
    if (offline) throw http.ClientException('offline', req.url);
    final path = req.url.path.replaceFirst('/api/v1', '');
    requests.add(RecordedRequest(req.method, path, req.headers, req.body));
    if (webSessionOver) {
      return http.Response(
          '{"detail":"Your web sign-in has ended. Please sign in again."}', 401);
    }
    if (deviceRemoved &&
        req.headers['Authorization'] == 'Bearer $deviceToken') {
      return http.Response(
          '{"detail":"This device was removed from your account."}', 401);
    }
    final body = req.body.isEmpty ? null : jsonDecode(req.body);
    final result = _route(req.method, path, body);
    if (identical(result, _noContent)) return http.Response('', 204);
    if (identical(result, _conflict)) {
      return http.Response('{"detail":"already set"}', 409);
    }
    if (identical(result, _forbidden)) {
      return http.Response('{"detail":"Incorrect password."}', 403);
    }
    if (identical(result, _notFound)) {
      // A real "not found", as the server would answer.
      return http.Response('{"detail":"not found"}', 404);
    }
    if (result == null) {
      unknown.add('${req.method} $path');
      return http.Response('{"detail":"not found"}', 404);
    }
    return http.Response(jsonEncode(result), 200,
        headers: {'content-type': 'application/json'});
  }

  Object? _route(String method, String path, dynamic body) {
    final seg = path.split('/').where((s) => s.isNotEmpty).toList();
    Map<String, dynamic> b() => (body as Map).cast<String, dynamic>();

    switch ((method, path)) {
      // --- Signup -------------------------------------------------------
      case ('POST', '/auth/signup/start'):
        _password = b()['password'] as String;
        return {
          'signup_id': 's1',
          'email': b()['email'],
          'mobile': b()['mobile'],
          'email_verified': false,
          'mobile_verified': false,
        };
      case ('POST', '/auth/signup/verify-email'):
      case ('POST', '/auth/signup/verify-mobile'):
        return {'email_verified': true, 'mobile_verified': true};
      case ('POST', '/auth/signup/complete'):
        // ADR-015: the consents are saved with the account, or neither.
        final sent = b()['consents'] as List?;
        if (sent != null && failConsents) return null;
        for (final c in sent ?? const []) {
          consents.add((c as Map).cast<String, dynamic>());
        }
        return {'access_token': 'access-token', 'refresh_token': 'refresh'};
      case ('POST', '/consent'):
        if (failConsents) return null;
        consents.add(b());
        return {'id': _id('c'), 'purpose': b()['purpose'], 'action': b()['action']};
      case ('GET', '/auth/me'):
        return {
          'id': 'u1',
          'display_name': 'Pournima',
          'email': 'p@example.com'
        };
      case ('GET', '/crypto/profile'):
        // No profile before key setup: the real server answers 404.
        return _accountPublicKey == null
            ? _notFound
            : {
                'account_public_key': _accountPublicKey,
                'encrypted_account_private_key': _encryptedAccountPrivateKey,
                'private_key_nonce': _accountPrivateKeyNonce,
                'signing_public_key': signingKey['public_key'] ?? '',
                'encrypted_signing_private_key':
                    signingKey['encrypted_private_key'] ?? '',
                'signing_private_key_nonce': signingKey['nonce'] ?? '',
              };
      case ('PUT', '/crypto/signing-key'):
        if (signingKey.isNotEmpty) return _conflict;
        signingKey = b().cast<String, String>();
        return _noContent;
      case ('GET', '/devices/signed-list'):
        return signedList;
      case ('PUT', '/devices/signed-list'):
        signedList = {
          'version': b()['version'],
          'payload': b()['payload'],
          'signature': b()['signature'],
        };
        signedLists.add(signedList);
        return signedList;
      case ('GET', '/devices'):
        return {
          'devices': [
            for (final e in devices.entries)
              {
                'id': e.key,
                'device_name': e.key == 'd1' ? 'This phone' : 'Device ${e.key}',
                'device_public_key': e.value,
                'status': 'active',
                'this_device': e.key == 'd1',
              },
          ],
        };
      case ('GET', '/activities/assigned'):
        return <Object>[];
      case ('GET', '/crypto/recovery-codes/status'):
        return {
          'total': _codeCopies.length,
          'unused': _unusedCodes,
          'created_at': _backupCodesMade,
        };
      case ('PUT', '/crypto/recovery-codes'):
        _codeCopies
          ..clear()
          ..addAll({
            for (final c in (b()['codes'] as List).cast<Map>())
              c['lookup_id'] as String: c.cast<String, dynamic>(),
          });
        _usedCodes.clear();
        _backupCodesMade = DateTime.utc(2026, 10, 26).toIso8601String();
        return {
          'total': _codeCopies.length,
          'unused': _unusedCodes,
          'created_at': _backupCodesMade,
        };

      // --- Recovery on a new device (ADR-006) ----------------------------
      case ('POST', '/auth/login'):
        return {'access_token': 'access-token-2', 'refresh_token': 'refresh'};
      case ('POST', '/auth/check-password'):
        // 204 No Content on success, like the real server.
        return b()['password'] == _password ? _noContent : _forbidden;
      case ('POST', final p)
          when p.startsWith('/inbox/') && p.endsWith('/accept'):
        inboxAccepts.add(b());
        return _records[b()['record_id']] ?? <String, dynamic>{};
      case ('GET', final p)
          when p.startsWith('/inbox/') && p.endsWith('/content'):
        // /inbox/<delivery>/files/<file>/content
        final content = deliveryFiles['${seg[1]}/${seg[3]}'];
        return content == null ? _notFound : {'id': seg[3], 'content': content};
      case ('GET', '/partners/connections'):
        return partnerConnections;
      case ('POST', final p) when p.startsWith('/partners/connections/'):
        final (id, action) = (seg[2], seg[3]);
        partnerDecisions.add((id, action, b()));
        final c = partnerConnections.firstWhere((c) => c['id'] == id);
        c['status'] = switch (action) {
          'accept' => 'active',
          'decline' => 'declined',
          'block' => 'blocked',
          _ => 'disconnected',
        };
        return c;
      case ('DELETE', final p) when p.startsWith('/records/'):
        deletedRecords.add(seg[1]);
        _records.remove(seg[1]);
        return _noContent;
      case ('POST', '/devices/link-sessions'):
        linkSession = {
          'session_id': 'ls1',
          'device_id': b()['device_id'],
          'device_name': b()['device_name'],
          'device_public_key': b()['device_public_key'],
          'status': 'pending',
        };
        return {
          'session_id': 'ls1',
          'code': 'K7QF-2M9D',
          'expires_at': DateTime.now()
              .toUtc()
              .add(const Duration(minutes: 5))
              .toIso8601String(),
        };
      case ('GET', '/devices/link-sessions/lookup'):
        final ls = linkSession;
        if (ls == null) return _notFound;
        return {
          'session_id': ls['session_id'],
          'device_id': ls['device_id'],
          'device_name': ls['device_name'],
          'device_public_key': swapLinkKey ?? ls['device_public_key'],
        };
      case ('POST', '/devices/link-sessions/ls1/approve'):
        final ls = linkSession!;
        ls['status'] = 'approved';
        ls['sealed'] = b()['sealed'];
        devices[ls['device_id'] as String] = ls['device_public_key'] as String;
        return {'device_id': ls['device_id']};
      case ('GET', '/devices/link-sessions/ls1'):
        final ls = linkSession!;
        if (ls['status'] != 'approved') return {'status': ls['status']};
        ls['status'] = 'collected';
        return {
          'status': 'approved',
          'device_id': ls['device_id'],
          'sealed': ls.remove('sealed'),
          'access_token': 'linked-device-token',
          'refresh_token': 'linked-device-refresh',
        };
      case ('POST', final p)
          when p.startsWith('/devices/') && p.endsWith('/trust'):
        trusted.add(p.split('/')[2]);
        return {'status': 'trusted'};
      case ('POST', final p) when p.endsWith('/confirm-request'):
        return _noContent;
      case ('POST', '/recovery/start'):
        return {
          'recovery_id': 'rc1',
          'email_hint': 'p…@example.com',
          'mobile_hint': '…0000',
        };
      case ('POST', '/recovery/verify'):
        final ok = b()['email_otp'] == recoveryEmailCode &&
            b()['mobile_otp'] == recoveryMobileCode;
        return ok
            ? {'recovery_token': _recoveryToken, 'expires_in': 600}
            : _notFound;
      case ('POST', '/recovery/package'):
        final id = b()['lookup_id'] as String;
        final copy = _codeCopies[id];
        if (b()['recovery_token'] != _recoveryToken ||
            copy == null ||
            _usedCodes.contains(id)) {
          return _notFound;
        }
        return {
          'wrapped_urk': copy['wrapped_urk'],
          'nonce': copy['nonce'],
          'account_public_key': _accountPublicKey,
          'encrypted_account_private_key': _encryptedAccountPrivateKey,
          'private_key_nonce': _accountPrivateKeyNonce,
        };
      case ('POST', '/devices/enroll'):
        if (failEnrolments) return _notFound;
        enrolments.add(b());
        devices['d2'] = b()['device_public_key'] as String;
        _usedCodes.add(b()['lookup_id'] as String);
        return {'device_id': 'd2', 'status': 'enrolled'};
      case ('POST', '/crypto/setup'):
        _accountPublicKey = b()['account_public_key'] as String;
        devices['d1'] = b()['device_public_key'] as String;
        _encryptedAccountPrivateKey =
            b()['encrypted_account_private_key'] as String;
        _accountPrivateKeyNonce = b()['private_key_nonce'] as String;
        return {
          'device_id': 'd1',
          'status': 'created',
          'access_token': deviceToken,
          'refresh_token': 'device-refresh-d1',
        };
      case ('GET', '/categories'):
        return {
          'pillars': ['Wealth & assets'],
          'count': 1,
          'categories': [
            {
              'id': 'insurance',
              'name': 'Insurance',
              'icon': 'shield',
              'pillar': 'Wealth & assets',
              'types': ['Health'],
              'fields': ['Insurer', 'Policy reference', 'Nominee'],
              'actions': <String>[],
              'related': <String>[],
            },
          ],
        };

      // --- Families -----------------------------------------------------
      case ('GET', '/families'):
        return _families;
      case ('POST', '/families'):
        final f = {
          'id': 'f1',
          'name_meta': b()['name_meta'],
          'region': 'IN',
          'role': 'owner',
        };
        _families.add(f);
        return f;

      // --- Records ------------------------------------------------------
      case ('POST', '/records'):
        // The phone makes the ID (ADR-005 F2).
        final id = (b()['id'] as String?) ?? _id('r');
        final r = {
          'id': id,
          'family_id': b()['family_id'],
          'category': b()['category'],
          'subtype_meta': b()['subtype_meta'] ?? '',
          'title_meta': b()['title_meta'] ?? '',
          'owner_user_id': 'u1',
          'owner_name': '',
          'owner_public_key': _accountPublicKey,
          'fields': b()['fields'] ?? <Object>[],
        };
        _records[id] = r;
        return r;
      case ('POST', '/shares'):
        final grant = {
          'id': _id('g'),
          'record_id': b()['record_id'],
          'recipient_email': b()['recipient_email'],
          'recipient_user_id': 'u2',
          'recipient_public_key': friendPublicKey,
          'field_scope': b()['field_scope'],
          'attachment_scope': b()['attachment_scope'] ?? <Object>[],
          'recipient_attachment_wraps':
              b()['recipient_attachment_wraps'] ?? <String, Object>{},
          'expires_at': null,
        };
        shares.add(grant);
        return grant;
    }

    // --- One file ----------------------------------------------------------
    if (seg.length >= 2 && seg[0] == 'attachments') {
      final a = attachments[seg[1]];
      if (a == null) return _notFound;
      final rest = seg.skip(2).join('/');
      switch ((method, rest)) {
        case ('GET', 'content'):
          return {'id': a['id'], 'content': a['content'], 'key_version': 1};
        case ('POST', 'share-wraps'):
          shareWraps[a['id'] as String] = b()['wraps'] as List;
          return _noContent;
      }
      return null;
    }

    // --- Family-scoped lists ---------------------------------------------
    if (method == 'GET' && seg.length >= 3 && seg[0] == 'families') {
      final what = seg[2];
      if (what == 'records') return _records.values.toList();
      if (what == 'contacts') {
        return [
          {
            'id': 'c1',
            'email': friendEmail,
            'name': 'Asha',
            'relation': 'family',
            'relationship': 'Sister',
            'user_id': 'u2',
            'account_public_key': friendPublicKey,
            'status': 'active',
            'details': null,
          },
        ];
      }
      return <Object>[]; // links, activities, flows, instructions, checkins…
    }
    if (method == 'PUT' &&
        seg.length == 5 &&
        seg[0] == 'families' &&
        seg[2] == 'contacts' &&
        seg[4] == 'details') {
      return {
        'id': seg[3],
        'email': friendEmail,
        'name': 'Asha',
        'relation': 'family',
        'relationship': 'Sister',
        'user_id': 'u2',
        'account_public_key': friendPublicKey,
        'status': 'active',
        'details': b()['details'],
      };
    }

    // --- One record --------------------------------------------------------
    if (seg.length >= 2 && seg[0] == 'records') {
      final rec = _records[seg[1]];
      if (rec == null) return null;
      final rest = seg.skip(2).join('/');
      switch ((method, rest)) {
        case ('GET', ''):
          return rec;
        case ('POST', 'fields'):
          final fields = [
            for (final f in rec['fields'] as List)
              if (!(b()['remove_field_keys'] as List)
                      .contains(f['field_key']) &&
                  !(b()['fields'] as List)
                      .any((n) => n['field_key'] == f['field_key']))
                f,
            ...b()['fields'] as List,
          ];
          rec['fields'] = fields;
          return rec;
        case ('GET', 'shares'):
          return [
            for (final s in shares)
              if (s['record_id'] == rec['id']) s,
          ];
        case ('GET', 'attachments'):
          return [
            for (final a in attachments.values)
              if (a['record_id'] == rec['id'])
                {
                  ...a,
                  'content_wrapped_dek':
                      (a['content'] as Map)['wrapped_dek'],
                },
          ];
        case ('POST', 'attachments'):
          final a = {
            'id': (b()['id'] as String?) ?? _id('a'),
            'record_id': rec['id'],
            'kind': b()['kind'],
            'mime_type': b()['mime_type'],
            'size_bytes': b()['size_bytes'],
            'name': b()['name'],
            'content': b()['content'],
            'created_at': '2026-10-25T10:00:00Z',
          };
          attachments[a['id'] as String] = a;
          return {
            ...a,
            'content_wrapped_dek': (b()['content'] as Map)['wrapped_dek'],
          };
        case ('POST', 'share-recipient'):
          return {
            'email': friendEmail,
            'public_key': friendPublicKey,
            'user_id': 'u2',
          };
        case ('POST', 'activities'):
          final id = (b()['id'] as String?) ?? _id('t');
          final a = {
            'id': id,
            'record_id': rec['id'],
            'kind': b()['kind'],
            'priority': b()['priority'],
            'due': b()['due'],
            'status': 'Open',
            'stage': 'planned',
            'content': b()['content'],
            'mine': true,
            'owner_user_id': 'u1',
            'owner_public_key': _accountPublicKey,
          };
          _activities[id] = a;
          return a;
        case ('PUT', 'instruction'):
          return {
            'id': 'i1',
            'record_id': rec['id'],
            'content': b()['content'],
            'review_on': b()['review_on'],
          };
      }
      return null;
    }

    // --- One task ----------------------------------------------------------
    if (seg.length >= 2 && seg[0] == 'activities') {
      final act = _activities[seg[1]];
      if (act == null) return null;
      final rest = seg.skip(2).join('/');
      switch ((method, rest)) {
        case ('PATCH', ''):
          final patch = Map<String, dynamic>.of(b());
          // Like the real server: evidence comes back as the caller's own
          // envelope (one wrapped key), not the per-person wraps it was sent
          // with.
          final evidence = patch.remove('evidence');
          if (evidence is Map) {
            act['evidence'] = {
              'ciphertext': evidence['ciphertext'],
              'nonce': evidence['nonce'],
              'wrapped_dek': (evidence['wraps'] as Map)['u1'],
            };
          }
          act.addAll(patch);
          return act;
        case ('POST', 'assignee-lookup'):
          return {'email': friendEmail, 'public_key': friendPublicKey};
        case ('PUT', 'assignee'):
          act['assignee_user_id'] = 'u2';
          act['assignee_email'] = friendEmail;
          act['assignee_public_key'] = friendPublicKey;
          act['stage'] = 'assigned';
          return act;
      }
      return null;
    }

    if (method == 'GET') return <Object>[]; // any other list the app loads
    return null;
  }
}
