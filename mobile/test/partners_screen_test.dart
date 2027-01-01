// ADR-017 slice 1: the Partners screen lists what partners sent and who
// asks to connect; accepting shows the exact notice and records it.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/partner_models.dart';
import 'package:tijori/screens/partners_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

void main() {
  late List<(String, Map<String, dynamic>)> posted;
  late String status;

  AppState state() {
    final client = MockClient((req) async {
      final path = req.url.path.replaceFirst('/api/v1', '');
      Map<String, dynamic> connection() => {
            'id': 'pc1',
            'partner_id': 'p1',
            'partner_name': 'ABC & Co.',
            'partner_kind': 'ca',
            'categories': ['tax'],
            'status': status,
            'requested_at': '2026-12-01T10:00:00Z',
            'decided_at': null,
          };
      if (path == '/me/tijori-id') {
        return http.Response(jsonEncode({'tijori_id': 'TJ-ABCDE-12345'}), 200);
      }
      if (path == '/inbox') {
        final expires = DateTime.now().toUtc().add(const Duration(days: 3, hours: 2));
        return http.Response(
            jsonEncode([
              {
                'id': 'd1',
                'partner_name': 'ABC & Co.',
                'partner_kind': 'ca',
                'category': 'tax',
                'subtype_meta': '',
                'title_meta': 'ITR acknowledgement',
                'status': 'pending',
                'created_at': '2026-12-01T10:00:00Z',
                'expires_at': expires.toIso8601String(),
                'fields': <Object>[],
                'partner_id': 'p1',
                'partner_categories': ['tax'],
                'connected': false,
                'files': <Object>[],
              },
            ]),
            200);
      }
      if (path == '/partners/connections' && req.method == 'GET') {
        return http.Response(jsonEncode([connection()]), 200);
      }
      if (req.method == 'POST' && path.startsWith('/partners/connections/')) {
        posted.add((path, jsonDecode(req.body) as Map<String, dynamic>));
        status = 'active';
        return http.Response(jsonEncode(connection()), 200);
      }
      return http.Response('{"detail":"not found"}', 404);
    });
    return AppState(
      api: ApiClient(baseUrl: 'http://test', client: client),
      crypto: CryptoService(),
      store: SecureStore(),
    );
  }

  Future<void> pump(WidgetTester tester, {int tab = 0}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state(),
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: PartnersScreen(initialTab: tab),
      ),
    ));
    await tester.pumpAndSettle();
  }

  setUp(() {
    posted = [];
    status = 'pending';
  });

  testWidgets('overview counts what is waiting', (tester) async {
    await pump(tester);
    expect(find.text('Documents to approve'), findsOneWidget);
    expect(find.text('Asking to connect'), findsOneWidget);
    expect(find.text('TJ-ABCDE-12345'), findsOneWidget);
  });

  testWidgets('received documents show the deletion date and the choices',
      (tester) async {
    await pump(tester, tab: 1);
    expect(find.text('ITR acknowledgement'), findsOneWidget);
    expect(find.text('Deleted in 3 days if not approved'), findsOneWidget);
    expect(find.text('Not connected · sender not verified'), findsOneWidget);
    expect(find.text('Approve & save'), findsOneWidget);
    expect(find.text('Reject'), findsOneWidget);
  });

  testWidgets('accepting shows the notice and records it', (tester) async {
    await pump(tester, tab: 4);
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(find.text(partnerConnectNotice), findsOneWidget);

    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    final (path, body) = posted.single;
    expect(path, '/partners/connections/pc1/accept');
    expect(body['notice_version'], partnerConnectNoticeVersion);
    expect(body['notice_hash'],
        'eec0be0ee84b88ae4196fab6a9bbf4e0dcc8a38e9516c68618be383d5a8d0ead');
    expect(find.text('Connected'), findsWidgets);
  });

  testWidgets('cancelling the notice changes nothing', (tester) async {
    await pump(tester, tab: 4);
    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(posted, isEmpty);
  });
}
