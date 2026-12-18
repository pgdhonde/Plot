// ADR-017 slice 4: sharing with a firm behind a partner portal. Each value
// is encrypted once on this phone and its key wrapped to each staff member
// the firm assigned to this customer, so each opens it with the key on
// their own device. Step 4: the screens around it.
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/models/partner_models.dart';
import 'package:tijori/screens/partner_request_review_screen.dart';
import 'package:tijori/screens/partner_share_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

final _crypto = CryptoService();
final _x25519 = X25519();

class _Staff {
  _Staff(this.keyId, this.pair, this.pub);
  final String keyId;
  final SimpleKeyPair pair;
  final String pub;

  static Future<_Staff> make(String keyId) async {
    final pair = await _x25519.newKeyPair();
    return _Staff(
        keyId, pair, base64Encode((await pair.extractPublicKey()).bytes));
  }

  Map<String, dynamic> get json =>
      {'key_id': keyId, 'public_key': pub, 'version': 1,
       'first_seen_at': '2026-12-16T10:00:00Z', 'changed_at': null};
}

void main() {
  late List<(String, String, Map<String, dynamic>)> calls;
  late List<_Staff> staff;
  late SimpleKeyPair customerPair;
  var toHead = false; // no staff assigned: the keys are the firm head's

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    calls = [];
    toHead = false;
    staff = [await _Staff.make('asha-1'), await _Staff.make('ravi-1')];
  });

  Map<String, dynamic> shareJson(String id) => {
        'id': id,
        'partner_id': 'f1',
        'partner_name': 'Shah & Co.',
        'category': 'tax',
        'purpose': 'itr_filing',
        'access_days': 30,
        'request_id': null,
        'field_count': 1,
        'files_expected': 1,
        'files_received': 0,
        'status': 'uploading',
        'created_at': '2026-12-16T10:00:00Z',
        'expires_at': '2027-01-15T10:00:00Z',
        'ended_at': null,
        'access_log': const [],
      };

  Future<AppState> state() async {
    final client = MockClient((req) async {
      final path = req.url.path.replaceFirst('/api/v1', '');
      final body = req.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(req.body) as Map<String, dynamic>;
      calls.add((req.method, path, body));
      if (path == '/partners/f1/staff-keys') {
        return http.Response(
            jsonEncode({
              'partner_id': 'f1',
              'to_head': toHead,
              'keys': [
                for (final s in staff) {...s.json, 'is_head': toHead},
              ],
            }),
            200);
      }
      if (path == '/me/partner-shares' && req.method == 'POST') {
        return http.Response(jsonEncode(shareJson(body['id'] as String)), 201);
      }
      if (path.startsWith('/me/partner-shares/') && path.endsWith('/files')) {
        return http.Response(jsonEncode(shareJson(path.split('/')[2])), 201);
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

  test('one DEK, wrapped to each staff key; each opens it, an outsider cannot',
      () async {
    final sender = await _x25519.newKeyPair();
    final readers = {
      for (final s in staff)
        s.keyId: await s.pair.extractPublicKey(),
    };
    const context = 'shr:s1|fld:PAN';
    final sealed = await _crypto.encryptBytesToMany(
      data: utf8.encode('ABCDE1234F'),
      context: context,
      recipients: readers,
      senderKeyPair: sender,
    );
    final senderPub = await sender.extractPublicKey();
    expect(sealed.wraps.keys, ['asha-1', 'ravi-1']);
    for (final s in staff) {
      final raw = base64Decode(sealed.wraps[s.keyId]!);
      expect(raw.length, 93); // 0x02 | sender | nonce | DEK ct | tag
      expect(raw[0], 2);
      expect(raw.sublist(1, 33), senderPub.bytes);
      final clear = await _crypto.decryptBytes(
        sealed: sealed.forReader(s.keyId),
        context: context,
        recipientKeyPair: s.pair,
        senders: [senderPub],
      );
      expect(utf8.decode(clear), 'ABCDE1234F');
    }
    // A wrap is bound to its reader: Ravi can't use Asha's wrap.
    await expectLater(
      _crypto.decryptBytes(
        sealed: sealed.forReader('asha-1'),
        context: context,
        recipientKeyPair: staff[1].pair,
        senders: [senderPub],
      ),
      throwsA(anything),
    );
    // And to its place.
    await expectLater(
      _crypto.decryptBytes(
        sealed: sealed.forReader('asha-1'),
        context: 'shr:s2|fld:PAN',
        recipientKeyPair: staff[0].pair,
        senders: [senderPub],
      ),
      throwsA(anything),
    );
    expect(
      () => _crypto.encryptBytesToMany(
          data: const [1], context: context, recipients: const {},
          senderKeyPair: sender),
      throwsArgumentError,
    );
  });

  test('sharing with a portal firm seals every value to every staff key',
      () async {
    final s = await state();
    final keys = await s.loadStaffKeys('f1');
    expect(await s.checkStaffKeys(keys), FirmKeyCheck.ready);
    await s.shareWithPartner(
      staffKeys: keys,
      category: 'tax',
      purpose: 'itr_filing',
      fields: {'PAN': 'ABCDE1234F'},
      files: const [
        PartnerShareFileInput(
            name: 'form16.pdf', mimeType: 'application/pdf', bytes: [1, 2, 3]),
      ],
      note: 'For FY 2025-26',
    );
    final body = calls.firstWhere((c) => c.$2 == '/me/partner-shares').$3;
    final shareId = body['id'] as String;
    expect(body.containsKey('firm_public_key'), isFalse);
    expect(body['staff_keys'], [
      for (final st in staff) {'key_id': st.keyId, 'public_key': st.pub},
    ]);
    expect(jsonEncode(body), isNot(contains('ABCDE1234F')));

    final customer = await customerPair.extractPublicKey();
    Future<List<int>> open(
        Map<String, dynamic> value, String context, _Staff who) async {
      expect(value.containsKey('wrapped_dek'), isFalse);
      final wraps = {
        for (final w in (value['wraps'] as List).cast<Map<String, dynamic>>())
          w['key_id'] as String: w['wrapped_dek'] as String,
      };
      expect(wraps.keys.toSet(), {'asha-1', 'ravi-1'});
      return _crypto.decryptBytes(
        sealed: SealedBytes(
          ciphertext: value['ciphertext'] as String,
          nonce: value['nonce'] as String,
          wrappedDek: wraps[who.keyId]!,
        ),
        context: context,
        recipientKeyPair: who.pair,
        senders: [customer],
      );
    }

    final field = (body['fields'] as List).single as Map<String, dynamic>;
    final upload = calls.firstWhere((c) => c.$2.endsWith('/files')).$3;
    final fileId = upload['id'] as String;
    for (final who in staff) {
      expect(utf8.decode(await open(
              field, SealContext.shareField(shareId, 'PAN'), who)),
          'ABCDE1234F');
      expect(utf8.decode(await open(body['note'] as Map<String, dynamic>,
              SealContext.shareNote(shareId), who)),
          'For FY 2025-26');
      expect(utf8.decode(await open(upload['name'] as Map<String, dynamic>,
              SealContext.shareFile(shareId, fileId, 'name'), who)),
          'form16.pdf');
      expect(await open(upload['content'] as Map<String, dynamic>,
              SealContext.shareFile(shareId, fileId, 'content'), who),
          [1, 2, 3]);
    }
  });

  test('a changed staff list stops sharing until the customer accepts it',
      () async {
    final s = await state();
    final first = await s.loadStaffKeys('f1');
    await s.shareWithPartner(
        staffKeys: first, category: 'tax', purpose: 'kyc', fields: {'PAN': 'X'});
    // A new staff member's key appears.
    staff.add(await _Staff.make('meera-1'));
    final changed = await s.loadStaffKeys('f1');
    expect(await s.checkStaffKeys(changed), FirmKeyCheck.changed);
    calls.clear();
    await expectLater(
      s.shareWithPartner(
          staffKeys: changed, category: 'tax', purpose: 'kyc',
          fields: {'PAN': 'X'}),
      throwsStateError,
    );
    expect(calls, isEmpty);
    await s.acceptStaffKeys(changed);
    expect(await s.checkStaffKeys(changed), FirmKeyCheck.ready);
  });

  test('a firm with no staff keys is not ready; firm key and staff keys '
      "can't both be given", () async {
    staff = [];
    final s = await state();
    final none = await s.loadStaffKeys('f1');
    expect(await s.checkStaffKeys(none), FirmKeyCheck.notReady);
    await expectLater(
      s.shareWithPartner(
          staffKeys: none, category: 'tax', purpose: 'kyc',
          fields: {'PAN': 'X'}),
      throwsStateError,
    );
    await expectLater(
      s.shareWithPartner(category: 'tax', purpose: 'kyc', fields: {'PAN': 'X'}),
      throwsArgumentError,
    );
    expect(calls.where((c) => c.$2 == '/me/partner-shares'), isEmpty);
  });

  // ---------------------------------------------------------------- step 4

  PartnerConnection connection({
    String via = 'FirmDesk',
    String previousName = '',
    String? renamedAt,
    String decidedAt = '2026-12-01T10:00:00Z',
  }) =>
      PartnerConnection.fromJson({
        'id': 'c1',
        'partner_id': 'f1',
        'partner_name': 'Shah & Co.',
        'partner_kind': 'ca',
        'categories': ['tax'],
        'status': 'active',
        'requested_at': '2026-11-30T10:00:00Z',
        'decided_at': decidedAt,
        'via': via,
        'previous_name': previousName,
        'renamed_at': renamedAt,
      });

  test('the staff change lists who was added, removed or got a new key',
      () async {
    final s = await state();
    await s.acceptStaffKeys(await s.loadStaffKeys('f1'));
    staff = [
      await _Staff.make('asha-1'), // same id, new key
      await _Staff.make('meera-1'),
    ];
    final now = await s.loadStaffKeys('f1');
    final change = await s.staffChange(now);
    expect(change.added, ['meera-1']);
    expect(change.removed, ['ravi-1']);
    expect(change.newKey, ['asha-1']);
    expect(now.keyIds, ['asha-1', 'meera-1']);
    // A portal firm uses its assigned staff, never a firm key.
    final (keys, check) = await s.loadShareKeys('f1', viaPortal: true);
    expect(keys.staff, isNotNull);
    expect(keys.firm, isNull);
    expect(check, FirmKeyCheck.changed);
  });

  test('a name change after connecting is shown once', () async {
    final s = await state();
    final c = connection(
        previousName: 'Shah Associates', renamedAt: '2026-12-12T10:00:00Z');
    expect(c.viaPortal, isTrue);
    expect(c.renamedSinceConnected, isTrue);
    expect(await s.needsRenameNotice(c), isTrue);
    await s.acknowledgeRename(c);
    expect(await s.needsRenameNotice(c), isFalse);
    // Renamed before the customer connected: nothing to tell.
    final before = connection(
        previousName: 'Shah Associates',
        renamedAt: '2026-11-20T10:00:00Z');
    expect(before.renamedSinceConnected, isFalse);
    // A direct firm.
    expect(connection(via: '').viaPortal, isFalse);
  });

  Future<void> pump(WidgetTester tester, AppState s, Widget home) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: s,
      child: MaterialApp(theme: TijoriTheme.build(), home: home),
    ));
    await tester.pumpAndSettle();
  }

  Widget shareScreen(PartnerConnection c) => PartnerShareScreen(
      partnerId: 'f1',
      partnerName: 'Shah & Co.',
      categories: const ['tax'],
      connection: c);

  testWidgets('Share screen: nobody assigned yet', (tester) async {
    staff = [];
    final s = await tester.runAsync(state);
    await pump(tester, s!, shareScreen(connection()));
    expect(find.byKey(const ValueKey('firm-no-staff')), findsOneWidget);
    expect(find.text('Through FirmDesk · Details checked by FirmDesk, not by '
        'Tijori'), findsOneWidget);
    expect(find.byKey(const ValueKey('share-review-button')), findsNothing);
  });

  testWidgets('Share screen: changed staff are shown and must be accepted',
      (tester) async {
    final s = await tester.runAsync(state);
    await tester.runAsync(() async {
      await s!.acceptStaffKeys(await s.loadStaffKeys('f1'));
      staff = [staff[0], await _Staff.make('meera-1')];
    });
    await pump(tester, s!, shareScreen(connection()));
    expect(find.byKey(const ValueKey('firm-key-changed')), findsOneWidget);
    expect(find.text('Who you share with at Shah & Co. has changed'),
        findsOneWidget);
    await tester.tap(find.text('Review the change'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('share-key-change')), findsOneWidget);
    expect(find.textContaining('go only to: asha-1, meera-1'), findsOneWidget);
    expect(find.text('Added: meera-1'), findsOneWidget);
    expect(find.text('Removed: ravi-1 (they get nothing new)'), findsOneWidget);
    await tester.tap(find.text('Accept the change'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('share-review-button')), findsOneWidget);
    final keys = await tester.runAsync(() => s.loadStaffKeys('f1'));
    expect(await tester.runAsync(() => s.checkStaffKeys(keys!)),
        FirmKeyCheck.ready);
  });

  testWidgets('Share screen: a name change is acknowledged before sharing',
      (tester) async {
    final s = await tester.runAsync(state);
    final c = connection(
        previousName: 'Shah Associates', renamedAt: '2026-12-12T10:00:00Z');
    await pump(tester, s!, shareScreen(c));
    expect(find.byKey(const ValueKey('firm-renamed')), findsOneWidget);
    expect(find.textContaining('was called Shah Associates until 12 Dec 2026'),
        findsOneWidget);
    expect(find.byKey(const ValueKey('share-review-button')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('firm-renamed-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('firm-renamed')), findsNothing);
    expect(find.byKey(const ValueKey('share-review-button')), findsOneWidget);
    expect(await tester.runAsync(() => s.needsRenameNotice(c)), isFalse);
  });

  testWidgets('Share screen: the review names the assigned staff',
      (tester) async {
    final s = await tester.runAsync(state);
    s!.records = [
      Record(
        id: 'r9',
        familyId: 'fam',
        category: 'tax',
        subtype: '',
        title: 'ITR 2025',
        ownerUserId: '',
        fields: const [],
      ),
    ];
    await pump(tester, s, shareScreen(connection()));
    await tester.tap(find.byKey(const ValueKey('share-record-r9')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('share-review-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('share-recipients')), findsOneWidget);
    expect(find.text('Goes to 2 staff members at Shah & Co.: asha-1, ravi-1'),
        findsOneWidget);
    expect(find.textContaining('No one else at the firm can open it.'),
        findsOneWidget);
  });

  testWidgets('Request review: through the portal; nobody assigned yet',
      (tester) async {
    staff = [];
    final s = await tester.runAsync(state);
    final r = PartnerRequestInfo(
      id: 'r1',
      partnerId: 'f1',
      partnerName: 'Shah & Co.',
      partnerKind: 'ca',
      via: 'FirmDesk',
      purpose: 'itr_filing',
      dueDate: DateTime(2026, 12, 30),
      status: 'open',
      createdAt: DateTime(2026, 12, 16),
      items: const [
        PartnerRequestItem(
            id: '1',
            category: 'tax',
            subtype: 'Form 16 / 16A',
            name: 'Form 16',
            status: 'open'),
      ],
    );
    await pump(tester, s!,
        PartnerRequestReviewScreen(
            request: r, item: r.items.first, categories: const ['tax']));
    expect(find.byKey(const ValueKey('firm-via')), findsOneWidget);
    expect(find.byKey(const ValueKey('request-firm-no-staff')), findsOneWidget);
  });

  PartnerRequestInfo request() => PartnerRequestInfo(
        id: 'r1',
        partnerId: 'f1',
        partnerName: 'Shah & Co.',
        partnerKind: 'ca',
        via: 'FirmDesk',
        purpose: 'itr_filing',
        dueDate: DateTime(2026, 12, 30),
        status: 'open',
        createdAt: DateTime(2026, 12, 16),
        items: const [
          PartnerRequestItem(
              id: '1',
              category: 'tax',
              subtype: 'Form 16 / 16A',
              name: 'Form 16',
              status: 'open'),
        ],
      );

  // ------------------------------------------------- the firm head (2026-12-18)

  test('sharing with the firm head needs a yes, even the first time; '
      'assigning staff later asks again', () async {
    toHead = true;
    staff = [staff[0]];
    final s = await state();
    final head = await s.loadStaffKeys('f1');
    expect(head.toHead, isTrue);
    expect(head.keys.single.isHead, isTrue);
    expect(await s.checkStaffKeys(head), FirmKeyCheck.changed);
    await s.acceptStaffKeys(head);
    expect(await s.checkStaffKeys(head), FirmKeyCheck.ready);
    // The firm assigns someone: a different recipient, asked again.
    toHead = false;
    staff = [await _Staff.make('ravi-2')];
    final assigned = await s.loadStaffKeys('f1');
    expect(assigned.toHead, isFalse);
    expect(await s.checkStaffKeys(assigned), FirmKeyCheck.changed);
  });

  testWidgets('Share screen: nobody assigned, the firm head after a yes',
      (tester) async {
    toHead = true;
    staff = [staff[0]];
    final s = await tester.runAsync(state);
    s!.records = [
      Record(
        id: 'r9',
        familyId: 'fam',
        category: 'tax',
        subtype: '',
        title: 'ITR 2025',
        ownerUserId: '',
        fields: const [],
      ),
    ];
    await pump(tester, s, shareScreen(connection()));
    expect(find.text("Shah & Co. hasn't assigned anyone to you yet"),
        findsOneWidget);
    expect(find.byKey(const ValueKey('share-review-button')), findsNothing);
    await tester.tap(find.text('Review who gets it'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('share-to-head')), findsOneWidget);
    expect(find.textContaining('go to the firm head (key asha-1)'),
        findsOneWidget);
    await tester.tap(find.text('Share with the firm head'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('share-record-r9')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('share-review-button')));
    await tester.pumpAndSettle();
    expect(find.text('Goes to the firm head at Shah & Co.: asha-1'),
        findsOneWidget);
    expect(find.textContaining('No one is assigned to you yet.'),
        findsOneWidget);
  });

  testWidgets('Request review: nobody assigned, offers the firm head',
      (tester) async {
    toHead = true;
    staff = [staff[0]];
    final s = await tester.runAsync(state);
    final r = request();
    await pump(tester, s!,
        PartnerRequestReviewScreen(
            request: r, item: r.items.first, categories: const ['tax']));
    expect(find.byKey(const ValueKey('request-firm-to-head')), findsOneWidget);
    expect(find.byKey(const ValueKey('request-firm-no-staff')), findsNothing);
    await tester.tap(find.text('Review who gets it'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('share-to-head')), findsOneWidget);
    await tester.tap(find.text('Share with the firm head'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('request-firm-to-head')), findsNothing);
  });
}
