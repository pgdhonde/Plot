// ADR-017 slice 2: sender and history in Received documents, reporting a
// firm, the firm directory, Privacy & Consent, and messages and rights
// requests to Tijori.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/support_models.dart';
import 'package:tijori/screens/partners_screen.dart';
import 'package:tijori/screens/privacy_controls_screen.dart';
import 'package:tijori/screens/support_screens.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

void main() {
  late List<(String, String, Map<String, dynamic>?)> requests;
  late bool supportOn;

  Map<String, dynamic> connection() => {
        'id': 'pc1',
        'partner_id': 'p1',
        'partner_name': 'ABC & Co.',
        'partner_kind': 'ca',
        'categories': ['tax'],
        'status': 'active',
        'requested_at': '2026-12-01T10:00:00Z',
        'decided_at': '2026-12-02T10:00:00Z',
        'contacts': {'grievance_contact': 'grievance@abc.example'},
      };

  Map<String, dynamic> thread({String status = 'responded'}) => {
        'id': 't1',
        'reference': 'MSG-ABC234',
        'kind': 'grievance',
        'subject': 'Wrong charge',
        'partner_id': null,
        'partner_name': null,
        'status': status,
        'created_at': '2026-12-03T10:00:00Z',
        'updated_at': '2026-12-04T10:00:00Z',
        'messages': [
          {'sender': 'customer', 'body': 'I was charged twice.',
            'created_at': '2026-12-03T10:00:00Z'},
          {'sender': 'tijori', 'body': 'We have refunded it.',
            'created_at': '2026-12-04T10:00:00Z'},
        ],
      };

  AppState state() {
    final client = MockClient((req) async {
      final path = req.url.path.replaceFirst('/api/v1', '');
      final body = req.body.isEmpty
          ? null
          : jsonDecode(req.body) as Map<String, dynamic>?;
      requests.add((req.method, path, body));
      http.Response ok(Object o, [int code = 200]) =>
          http.Response(jsonEncode(o), code);
      if (path.startsWith('/support') && !supportOn) {
        return http.Response('{"detail":"Not Found"}', 404);
      }
      switch ((req.method, path)) {
        case ('GET', '/me/tijori-id'):
          return ok({'tijori_id': 'TJ-ABCDE-12345'});
        case ('GET', '/inbox'):
          final expires = DateTime.now().toUtc().add(const Duration(days: 10));
          return ok([
            {
              'id': 'd1',
              'partner_name': 'ABC & Co.',
              'partner_kind': 'ca',
              'category': 'tax',
              'subtype_meta': '',
              'title_meta': 'ITR acknowledgement',
              'status': 'pending',
              'created_at': '2026-12-05T10:00:00Z',
              'expires_at': expires.toIso8601String(),
              'fields': <Object>[],
              'partner_id': 'p1',
              'partner_categories': ['tax'],
              'connected': true,
              'files': <Object>[],
              'sent_by': 'Priya S., Tax team',
            },
          ]);
        case ('GET', '/inbox/history'):
          return ok([
            {
              'id': 'd0',
              'partner_name': 'ABC & Co.',
              'partner_kind': 'ca',
              'category': 'tax',
              'title_meta': 'Form 16',
              'sent_by': 'Priya S.',
              'files': 2,
              'status': 'accepted',
              'created_at': '2026-11-01T10:00:00Z',
              'decided_at': '2026-11-02T10:00:00Z',
            },
          ]);
        case ('GET', '/partners/connections'):
          return ok([connection()]);
        case ('GET', '/consent'):
          return ok([
            {
              'event_id': 'e1',
              'purpose_id': 'partner_connection',
              'action': 'granted',
              'event_timestamp': '2026-12-02T10:00:00Z',
              'relationship_id': 'pc1',
            },
            {
              'event_id': 'e0',
              'purpose_id': 'privacy_notice',
              'action': 'granted',
              'event_timestamp': '2026-11-01T10:00:00Z',
            },
          ]);
        case ('POST', '/partners/p1/report'):
          return ok({'id': 'r1', 'blocked': body?['block'] == true}, 201);
        case ('GET', '/support/threads'):
          return ok([thread()]);
        case ('GET', '/support/threads/t1'):
          return ok(thread());
        case ('POST', '/support/threads'):
          return ok(thread(status: 'sent'), 201);
        case ('GET', '/support/rights'):
          return ok(<Object>[]);
        case ('POST', '/support/rights'):
          return ok({
            'id': 'r1',
            'reference': 'DP-XYZ789',
            'right': body!['right'],
            'details': body['details'],
            'status': 'sent',
            'response': '',
            'created_at': '2026-12-05T10:00:00Z',
            'updated_at': '2026-12-05T10:00:00Z',
          }, 201);
      }
      return http.Response('{"detail":"not found"}', 404);
    });
    return AppState(
      api: ApiClient(baseUrl: 'http://test', client: client),
      crypto: CryptoService(),
      store: SecureStore(),
    );
  }

  Future<AppState> pump(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final s = state();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: s,
      child: MaterialApp(theme: TijoriTheme.build(), home: home),
    ));
    await tester.pumpAndSettle();
    return s;
  }

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    requests = [];
    supportOn = true;
  });

  testWidgets('received documents name the sender and show the history',
      (tester) async {
    await pump(tester, const PartnersScreen(initialTab: 1));
    expect(find.text('Priya S., Tax team'), findsOneWidget);
    expect(find.text('Name given by the firm'), findsOneWidget);
    // Several scrollables here (tabs, pages, list): bring it into view.
    await tester.ensureVisible(find.byKey(const ValueKey('delivery-history')));
    await tester.pumpAndSettle();
    expect(find.text('Form 16'), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    expect(find.textContaining('sent by Priya S.'), findsOneWidget);
  });

  testWidgets('report and block a firm', (tester) async {
    await pump(tester, const PartnersScreen(initialTab: 4));
    await tester.tap(find.text('Report').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-dialog')), findsOneWidget);
    // A reason is needed first.
    final send = find.widgetWithText(FilledButton, 'Report');
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    await tester.tap(find.text('Pretending to be someone else'));
    await tester.tap(find.text('Also block ABC & Co.'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Report and block'));
    await tester.pumpAndSettle();

    final (_, _, body) =
        requests.singleWhere((r) => r.$2 == '/partners/p1/report');
    expect(body!['reason'], 'impersonation');
    expect(body['block'], isTrue);
    expect(body['notice_version'], 'partner-connect-1.0');
    expect(body['notice_hash'],
        'eec0be0ee84b88ae4196fab6a9bbf4e0dcc8a38e9516c68618be383d5a8d0ead');
  });

  testWidgets('a report without blocking sends no notice', (tester) async {
    await pump(tester, const PartnersScreen(initialTab: 4));
    await tester.tap(find.text('Report').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spam or unwanted messages'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Report'));
    await tester.pumpAndSettle();
    final (_, _, body) =
        requests.singleWhere((r) => r.$2 == '/partners/p1/report');
    expect(body!['block'], isFalse);
    expect(body.containsKey('notice_version'), isFalse);
  });

  testWidgets('privacy & consent names the firm of each decision',
      (tester) async {
    await pump(tester, const PartnersScreen(initialTab: 5));
    final list = find.byKey(const ValueKey('partner-consents'));
    expect(list, findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('ABC & Co.')),
        findsOneWidget);
    expect(find.descendant(of: list, matching: find.text('Accepted')),
        findsOneWidget);
  });

  testWidgets('contacts & grievance: the firm directory and messages',
      (tester) async {
    await pump(tester, const PartnersScreen(initialTab: 7));
    expect(find.text('Details given by the firm. Tijori has not checked them.'),
        findsOneWidget);
    expect(find.textContaining('grievance@abc.example'), findsOneWidget);
    // One answer from Tijori waiting.
    expect(find.text('Messages to Tijori (1)'), findsOneWidget);
  });

  testWidgets('with messages switched off on the server, no way in',
      (tester) async {
    supportOn = false;
    await pump(tester, const PartnersScreen(initialTab: 7));
    expect(find.byKey(const ValueKey('open-messages')), findsNothing);
    await pump(tester, const PrivacyControlsScreen());
    expect(find.byKey(const ValueKey('privacy-messages')), findsNothing);
    expect(find.byKey(const ValueKey('privacy-your-rights')), findsNothing);
  });

  testWidgets('privacy controls show the way in when on', (tester) async {
    await pump(tester, const PrivacyControlsScreen());
    expect(find.byKey(const ValueKey('privacy-messages')), findsOneWidget);
    expect(find.byKey(const ValueKey('privacy-your-rights')), findsOneWidget);
  });

  testWidgets('a new message warns that Tijori can read it, then sends',
      (tester) async {
    await pump(tester, const NewSupportMessageScreen());
    expect(find.text(supportReadableWarning), findsOneWidget);
    final send = find.widgetWithText(FilledButton, 'Send');
    expect(tester.widget<FilledButton>(send).onPressed, isNull);
    await tester.enterText(
        find.widgetWithText(TextField, 'Subject'), 'Wrong charge');
    await tester.enterText(
        find.widgetWithText(TextField, 'Your message'), 'I was charged twice.');
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pumpAndSettle();
    final (_, _, body) = requests.singleWhere(
        (r) => r.$1 == 'POST' && r.$2 == '/support/threads');
    expect(body, {
      'kind': 'general',
      'subject': 'Wrong charge',
      'body': 'I was charged twice.',
    });
  });

  testWidgets('a thread shows both sides of the conversation', (tester) async {
    await pump(tester, const SupportThreadScreen(threadId: 't1'));
    expect(find.text('I was charged twice.'), findsOneWidget);
    expect(find.text('We have refunded it.'), findsOneWidget);
    expect(find.text(supportReadableWarning), findsOneWidget);
  });

  testWidgets('a nomination is sent as a request', (tester) async {
    await pump(tester, const YourRightsScreen());
    final button = find.byKey(const ValueKey('rights-request-nomination'));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text(supportReadableWarning), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Your request'),
        'My nominee is my sister, Riya.');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Send request'));
    await tester.pumpAndSettle();
    final (_, _, body) = requests.singleWhere(
        (r) => r.$1 == 'POST' && r.$2 == '/support/rights');
    expect(body, {'right': 'nomination', 'details': 'My nominee is my sister, Riya.'});
  });
}
