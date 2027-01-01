// ADR-017 slice 3: sharing with a firm (a fresh copy encrypted on this
// phone to the firm's pinned key) and answering a firm's requests.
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
import 'package:tijori/models/consent_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/models/partner_models.dart';
import 'package:tijori/screens/partner_request_review_screen.dart';
import 'package:tijori/screens/partner_share_screen.dart';
import 'package:tijori/screens/partners_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

// The server's fingerprint (NOTICES["partner_share"] in
// backend/app/services/consent_ledger.py).
const _serverShareNoticeHash =
    '7350de16d9648ed0c7557c38637a88d6ef49eb5cec4516a5360c956245c813d2';

final _crypto = CryptoService();
final _x25519 = X25519();

void main() {
  late List<(String, String, Map<String, dynamic>)> calls;
  late SimpleKeyPair firm;
  late String firmPub;
  late String keyStatus;
  late List<Map<String, dynamic>> requests;
  late SimpleKeyPair customerPair;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    calls = [];
    firm = await _x25519.newKeyPair();
    firmPub = base64Encode((await firm.extractPublicKey()).bytes);
    keyStatus = 'confirmed';
    requests = [];
  });

  Map<String, dynamic> shareJson(String id, {String status = 'active'}) => {
        'id': id,
        'partner_id': 'p1',
        'partner_name': 'ABC & Co.',
        'category': 'tax',
        'purpose': 'itr_filing',
        'access_days': 30,
        'request_id': null,
        'field_count': 1,
        'files_expected': 0,
        'files_received': 0,
        'status': status,
        'created_at': '2026-12-10T10:00:00Z',
        'expires_at': '2027-01-09T10:00:00Z',
        'ended_at': null,
        'access_log': [
          {'action': 'opened', 'file_id': null, 'at': '2026-12-11T09:00:00Z'},
        ],
      };

  Future<AppState> state() async {
    final client = MockClient((req) async {
      final path = req.url.path.replaceFirst('/api/v1', '');
      final body = req.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(req.body) as Map<String, dynamic>;
      calls.add((req.method, path, body));
      if (path == '/partners/p1/key') {
        return http.Response(
            jsonEncode({
              'partner_id': 'p1',
              'public_key': firmPub,
              'key_version': 1,
              'status': keyStatus,
            }),
            200);
      }
      if (path == '/me/partner-shares' && req.method == 'POST') {
        return http.Response(jsonEncode(shareJson(body['id'] as String,
            status: (body['files_expected'] as int) > 0 ? 'uploading' : 'active')), 201);
      }
      if (path.startsWith('/me/partner-shares/') && path.endsWith('/files')) {
        return http.Response(jsonEncode(shareJson(path.split('/')[2])), 201);
      }
      if (path.endsWith('/revoke')) {
        return http.Response(
            jsonEncode(shareJson(path.split('/')[2], status: 'revoked')), 200);
      }
      if (path == '/me/partner-shares') {
        return http.Response(jsonEncode([shareJson('s1')]), 200);
      }
      if (path == '/me/partner-requests') {
        return http.Response(jsonEncode(requests), 200);
      }
      if (path.endsWith('/decline')) {
        return http.Response(jsonEncode(requests.first), 200);
      }
      if (path == '/me/tijori-id') {
        return http.Response(jsonEncode({'tijori_id': 'TJ-ABCDE-12345'}), 200);
      }
      if (path == '/inbox') return http.Response('[]', 200);
      if (path == '/partners/connections') {
        return http.Response(
            jsonEncode([
              {
                'id': 'pc1',
                'partner_id': 'p1',
                'partner_name': 'ABC & Co.',
                'partner_kind': 'ca',
                'categories': ['tax'],
                'status': 'active',
                'requested_at': '2026-12-01T10:00:00Z',
                'decided_at': '2026-12-01T11:00:00Z',
              },
            ]),
            200);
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

  /// A value the firm seals to the customer (as partner_send.py does).
  Future<Map<String, dynamic>> sealToCustomer(
      AppState s, String text, String context, SimplePublicKey customer) async {
    final eph = await _x25519.newKeyPair();
    return (await _crypto.encryptBytes(
      data: utf8.encode(text),
      context: context,
      recipientPublicKey: customer,
      senderKeyPair: eph,
    ))
        .toJson();
  }

  test('the notice matches the server fingerprint', () async {
    expect(await noticeHash(partnerShareNotice), _serverShareNoticeHash);
    final shown = partnerShareNoticeFor('ABC & Co.', 'filing income tax', '9 Jan 2027');
    expect(shown, startsWith(
        "You're sharing these items with ABC & Co. for filing income tax until 9 Jan 2027."));
    expect(shown, contains('ABC & Co. can download copies.'));
    expect(shown, isNot(contains('[')));
  });

  test('contexts are the ones the server and partners use', () {
    const id = '0123456789abcdef0123456789abcdef';
    expect(SealContext.shareField(id, 'PAN number'), 'shr:$id|fld:PAN%20number');
    expect(SealContext.shareFile(id, 'f1', 'content'), 'shr:$id|file:f1|content');
    expect(SealContext.shareNote(id), 'shr:$id|note');
    expect(SealContext.requestItemName('r1', '2'), 'req:r1|item:2|name');
  });

  test('sharing encrypts a fresh copy only the firm can open', () async {
    final s = await state();
    final key = await s.loadFirmKey('p1');
    await s.shareWithPartner(
      firmKey: key,
      category: 'tax',
      purpose: 'itr_filing',
      fields: {'PAN': 'ABCDE1234F'},
      files: const [
        PartnerShareFileInput(
            name: 'form16.pdf', mimeType: 'application/pdf', bytes: [1, 2, 3]),
      ],
      note: 'For FY 2025-26',
    );
    final create = calls.firstWhere((c) => c.$2 == '/me/partner-shares');
    final body = create.$3;
    final shareId = body['id'] as String;
    expect(body['firm_public_key'], firmPub);
    expect(body['firm_key_version'], 1);
    expect(body['access_days'], 30);
    expect(body['notice_version'], partnerShareNoticeVersion);
    expect(body['notice_hash'], _serverShareNoticeHash);
    expect(jsonEncode(body), isNot(contains('ABCDE1234F')));

    final customer = await customerPair.extractPublicKey();
    Future<String> open(Map<String, dynamic> sealed, String context) async =>
        utf8.decode(await _crypto.decryptBytes(
          sealed: SealedBytes.fromJson(sealed),
          context: context,
          recipientKeyPair: firm,
          senders: [customer],
        ));
    final field = (body['fields'] as List).single as Map<String, dynamic>;
    expect(field['field_key'], 'PAN');
    expect(await open(field, SealContext.shareField(shareId, 'PAN')), 'ABCDE1234F');
    expect(await open(body['note'] as Map<String, dynamic>, SealContext.shareNote(shareId)),
        'For FY 2025-26');
    // Bound to this share: it doesn't open anywhere else.
    expect(() => open(field, SealContext.shareField('other', 'PAN')), throwsA(anything));

    final upload = calls.firstWhere((c) => c.$2.endsWith('/files')).$3;
    final fileId = upload['id'] as String;
    expect(await open(upload['name'] as Map<String, dynamic>,
        SealContext.shareFile(shareId, fileId, 'name')), 'form16.pdf');
    final content = await _crypto.decryptBytes(
      sealed: SealedBytes.fromJson(upload['content'] as Map<String, dynamic>),
      context: SealContext.shareFile(shareId, fileId, 'content'),
      recipientKeyPair: firm,
      senders: [customer],
    );
    expect(content, [1, 2, 3]);
    // The firm's key is pinned on this phone now.
    expect(await s.checkFirmKey(key), FirmKeyCheck.ready);
  });

  test('a changed firm key stops sharing until the customer accepts it', () async {
    final s = await state();
    final first = await s.loadFirmKey('p1');
    await s.shareWithPartner(
        firmKey: first, category: 'tax', purpose: 'kyc', fields: {'PAN': 'X'});
    final other = await _x25519.newKeyPair();
    final changed = FirmKey(
      partnerId: 'p1',
      publicKey: base64Encode((await other.extractPublicKey()).bytes),
      version: 2,
      status: 'confirmed',
    );
    expect(await s.checkFirmKey(changed), FirmKeyCheck.changed);
    calls.clear();
    await expectLater(
      s.shareWithPartner(
          firmKey: changed, category: 'tax', purpose: 'kyc', fields: {'PAN': 'X'}),
      throwsStateError,
    );
    expect(calls, isEmpty);
    await s.acceptFirmKey(changed);
    expect(await s.checkFirmKey(changed), FirmKeyCheck.ready);
  });

  test('an unconfirmed firm key is not ready', () async {
    keyStatus = 'unconfirmed';
    final s = await state();
    expect(await s.checkFirmKey(await s.loadFirmKey('p1')), FirmKeyCheck.notReady);
  });

  test('requests are opened on this phone', () async {
    final s = await state();
    final me = await customerPair.extractPublicKey();
    requests = [
      {
        'id': 'r1',
        'partner_id': 'p1',
        'partner_name': 'ABC & Co.',
        'partner_kind': 'ca',
        'purpose': 'itr_filing',
        'due_date': '2026-12-31',
        'status': 'open',
        'created_at': '2026-12-10T10:00:00Z',
        'reason': await sealToCustomer(s, 'Filing for FY 2025-26',
            SealContext.requestReason('r1'), me),
        'for_person': null,
        'items': [
          {
            'id': '1',
            'category_code': '0019',
            'subtype_code': '0019-00002',
            'category': 'tax',
            'subtype': 'Form 16 / 16A',
            'name': await sealToCustomer(s, 'Form 16 from Infosys',
                SealContext.requestItemName('r1', '1'), me),
            'status': 'open',
          },
          {
            'id': '2',
            'category_code': '0019',
            'subtype_code': '0019-00001',
            'category': 'tax',
            'subtype': 'Income Tax Return (ITR)',
            // Sealed for another place: shown by its sub-type instead.
            'name': await sealToCustomer(s, 'moved', SealContext.requestItemName('r9', '2'), me),
            'status': 'declined',
          },
        ],
      },
    ];
    final r = (await s.loadPartnerRequests()).single;
    expect(r.reason, 'Filing for FY 2025-26');
    expect(r.items.map((i) => i.name), ['Form 16 from Infosys', 'Income Tax Return (ITR)']);
    expect(r.isOpen, isTrue);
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

  testWidgets('Shared lists the access log and stops a share with the notice',
      (tester) async {
    final s = await tester.runAsync(state);
    await pump(tester, s!, const PartnersScreen(initialTab: 3));
    expect(find.byKey(const ValueKey('partner-share-s1')), findsOneWidget);
    expect(find.textContaining('Opened'), findsOneWidget);
    await tester.tap(find.text('Stop sharing'));
    await tester.pumpAndSettle();
    expect(find.textContaining("can't be deleted"), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Stop sharing'));
    await tester.pumpAndSettle();
    final revoke = calls.firstWhere((c) => c.$2 == '/me/partner-shares/s1/revoke');
    expect(revoke.$3['notice_version'], partnerShareNoticeVersion);
  });

  Map<String, dynamic> requestJson({int items = 1}) => {
        'id': 'r1',
        'partner_id': 'p1',
        'partner_name': 'ABC & Co.',
        'partner_kind': 'ca',
        'purpose': 'kyc',
        'due_date': '2026-12-31',
        'status': 'open',
        'created_at': '2026-12-10T10:00:00Z',
        'reason': null,
        'for_person': null,
        'items': [
          for (var i = 1; i <= items; i++)
            {
              'id': '$i',
              'category_code': '0019',
              'subtype_code': '0019-0000$i',
              'category': 'tax',
              'subtype': i == 1 ? 'Form 16 / 16A' : 'Income Tax Return (ITR)',
              'name': {'ciphertext': 'AA==', 'nonce': 'AA==', 'wrapped_dek': 'AA=='},
              'status': 'open',
            },
        ],
      };

  PartnerRequestInfo requestInfo() => PartnerRequestInfo(
        id: 'r1',
        partnerId: 'p1',
        partnerName: 'ABC & Co.',
        partnerKind: 'ca',
        purpose: 'kyc',
        dueDate: DateTime.utc(2026, 12, 31),
        status: 'open',
        createdAt: DateTime.utc(2026, 12, 10),
        reason: 'For your KYC update',
        items: const [
          PartnerRequestItem(
              id: '1', category: 'tax', subtype: 'Form 16 / 16A',
              name: 'Form 16 from Infosys', status: 'open'),
          PartnerRequestItem(
              id: '2', category: 'tax', subtype: 'Income Tax Return (ITR)',
              name: 'ITR for FY 2025-26', status: 'open'),
        ],
      );

  FilledButton submitButton(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(const ValueKey('request-submit')));

  Future<void> showField(WidgetTester tester, Finder f) async {
    await tester.scrollUntilVisible(f, 200,
        scrollable: find.descendant(
            of: find.byType(PartnerRequestReviewScreen),
            matching: find.byType(Scrollable)).first);
    await tester.pumpAndSettle();
  }

  testWidgets('Requests: each item opens its own review, no one-tap Share',
      (tester) async {
    final s = await tester.runAsync(state);
    requests = [requestJson(items: 2)];
    await pump(tester, s!, const PartnersScreen(initialTab: 2));
    expect(find.text('Form 16 / 16A'), findsOneWidget);
    expect(find.byKey(const ValueKey('tab-count-Requests')), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Share'), findsNothing);
    expect(find.text('Decline all'), findsOneWidget);
    expect(find.text('Review & respond'), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('partner-request-review-r1-2')));
    await tester.pumpAndSettle();
    expect(find.text('Review partner document request'), findsOneWidget);
    expect(find.text('Pending your response'), findsOneWidget);
    expect(find.text('Income Tax Return (ITR)'), findsWidgets);
    expect(find.text('Digital Privacy Notice'), findsOneWidget);
    expect(find.textContaining('A request alone gives ABC & Co. nothing'),
        findsOneWidget);
    // Upload is the default answer for a ready firm.
    await showField(tester, find.byKey(const ValueKey('request-choose-file')));
    expect(find.text('Upload a document for this request'), findsOneWidget);
    expect(find.byKey(const ValueKey('request-choose-file')), findsOneWidget);
  });

  testWidgets('Review: decline needs the tick, then declines only that item',
      (tester) async {
    final s = await tester.runAsync(state);
    requests = [requestJson(items: 2)];
    await pump(tester, s!, const PartnersScreen(initialTab: 2));
    await tester.tap(find.byKey(const ValueKey('partner-request-review-r1-2')));
    await tester.pumpAndSettle();
    expect(submitButton(tester).onPressed, isNull); // no file chosen yet

    await showField(tester, find.byKey(const ValueKey('request-response')));
    await tester.tap(find.byKey(const ValueKey('request-response')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Decline this request').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('request-note')), findsNothing);
    expect(submitButton(tester).onPressed, isNull); // not ticked
    await showField(tester, find.byKey(const ValueKey('request-read')));
    await tester.tap(find.byKey(const ValueKey('request-read')));
    await tester.pumpAndSettle();
    expect(submitButton(tester).onPressed, isNotNull);

    await tester.tap(find.byKey(const ValueKey('request-submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('partner-request-confirm')), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Decline'));
    await tester.pumpAndSettle();
    final decline =
        calls.firstWhere((c) => c.$2 == '/me/partner-requests/r1/decline');
    expect(decline.$3['item_ids'], ['2']);
    expect(calls.where((c) => c.$2 == '/me/partner-shares' && c.$1 == 'POST'),
        isEmpty);
    expect(find.text('Review partner document request'), findsNothing);
  });

  testWidgets('Review: a firm not set up can still be declined', (tester) async {
    keyStatus = 'unconfirmed';
    final s = await tester.runAsync(state);
    final r = requestInfo();
    await pump(tester, s!,
        PartnerRequestReviewScreen(request: r, item: r.items.first, categories: const ['tax']));
    expect(find.byKey(const ValueKey('request-firm-not-ready')), findsOneWidget);
    expect(find.text('Form 16 from Infosys'), findsOneWidget);
    await showField(tester, find.text('For your KYC update'));
    expect(find.text('For your KYC update'), findsOneWidget); // specific reason
    // Decline is chosen; sharing answers are greyed out.
    await showField(tester, find.byKey(const ValueKey('request-response')));
    expect(find.text('Decline this request'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('request-response')));
    await tester.pumpAndSettle();
    final upload = tester.widget<DropdownMenuItem<Object>>(find
        .ancestor(
            of: find.text('Upload a document for this request').last,
            matching: find.byWidgetPredicate((w) => w is DropdownMenuItem))
        .first);
    expect(upload.enabled, isFalse);
  });

  testWidgets('Share screen: a firm without a confirmed key', (tester) async {
    keyStatus = 'unconfirmed';
    final s = await tester.runAsync(state);
    await pump(tester, s!,
        const PartnerShareScreen(partnerId: 'p1', partnerName: 'ABC & Co.', categories: ['tax']));
    expect(find.byKey(const ValueKey('firm-not-ready')), findsOneWidget);
    expect(find.byKey(const ValueKey('share-review-button')), findsNothing);
  });

  testWidgets('Share screen: nothing chosen, nothing to share', (tester) async {
    final s = await tester.runAsync(state);
    await pump(tester, s!,
        const PartnerShareScreen(partnerId: 'p1', partnerName: 'ABC & Co.', categories: ['tax']));
    expect(find.text('Choose something to share'), findsOneWidget);
    final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('share-review-button')));
    expect(button.onPressed, isNull);
    // A fixed 30 days: no period to choose.
    expect(find.byKey(const ValueKey('share-days')), findsNothing);
    expect(find.text('30 days'), findsNothing);
  });

  testWidgets('Share screen: a ticked record goes whole, no detail choice',
      (tester) async {
    final s = await tester.runAsync(state);
    s!.records = [
      Record(
        id: 'r9',
        familyId: 'f1',
        category: 'tax',
        subtype: '',
        title: 'ITR 2025',
        ownerUserId: '',
        fields: [
          for (final k in ['PAN', 'Acknowledgement'])
            EncryptedField(
                fieldKey: k,
                ciphertext: 'x',
                nonce: 'n',
                wrappedDek: 'w',
                keyVersion: 1),
        ],
      ),
    ];
    await pump(tester, s,
        const PartnerShareScreen(partnerId: 'p1', partnerName: 'ABC & Co.', categories: ['tax']));
    // The record is one tick box; its details are not offered one by one.
    expect(find.byType(CheckboxListTile), findsOneWidget);
    expect(find.textContaining('2 details'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('share-record-r9')));
    await tester.pumpAndSettle();
    expect(find.text('Review and share (1)'), findsOneWidget);
  });
}
