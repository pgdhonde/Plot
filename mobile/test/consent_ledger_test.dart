// ADR-015 in the app: notice fingerprints match the server's, every request
// says which build sent it, and "Your consents" saves first.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/app_info.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/consent_models.dart';
import 'package:tijori/screens/your_consents_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

// The server's notice registry (backend/app/services/consent_ledger.py).
// If the Privacy Notice or the share text changes, this fails: give the
// notice a new version and add its fingerprint on the server.
const _serverPrivacyHash =
    '30048fec2f43d5901ad170c217443908d9a9b14a6cf81e3058550e85afc513e0';
const _serverShareHash =
    '73031d6592f3ea612a01393bc0b134d0454085ca4c0e0f26323799e8f043158a';

void main() {
  test('notice fingerprints match the server for these versions', () async {
    expect(consentNoticeVersion, 'privacy-1.3');
    expect(await privacyNoticeHash(), _serverPrivacyHash);
    expect(shareReviewNoticeVersion, 'share-review-1.0');
    expect(await noticeHash(shareReviewNotice), _serverShareHash);
  });

  test('the app version matches pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final version =
        RegExp(r'^version:\s*(\S+)', multiLine: true).firstMatch(pubspec)!;
    expect(appVersion, version.group(1));
  });

  test('every request says which build and platform sent it', () async {
    late http.Request seen;
    final api = ApiClient(
      baseUrl: 'http://test',
      client: MockClient((req) async {
        seen = req;
        return http.Response('[]', 200);
      }),
    );
    await api.get('/consent');
    expect(seen.headers['X-Tijori-App-Version'], appVersion);
    expect(seen.headers['X-Tijori-Channel'], appChannel);
  });

  group('Your consents', () {
    late List<Map<String, dynamic>> posted;
    late String marketing;
    late bool failSaves;

    AppState state() {
      final client = MockClient((req) async {
        final path = req.url.path.replaceFirst('/api/v1', '');
        if (req.method == 'GET' && path == '/consent/status') {
          return http.Response(
              jsonEncode([
                {
                  'purpose_id': 'privacy_notice',
                  'title': 'Privacy Notice',
                  'action': 'granted',
                  'notice_version': 'privacy-1.0',
                  'current_version': 'privacy-1.0',
                  'event_timestamp': '2026-11-02T09:30:00+00:00',
                  'user_can_withdraw': false,
                },
                {
                  'purpose_id': 'marketing_email',
                  'title': 'Product news and offers by email',
                  'action': marketing,
                  'notice_version': 'privacy-1.0',
                  'current_version': 'privacy-1.0',
                  'event_timestamp': '2026-11-02T09:30:00+00:00',
                  'user_can_withdraw': true,
                },
              ]),
              200);
        }
        if (req.method == 'GET' && path == '/consent') {
          return http.Response(
              jsonEncode([
                {
                  'event_id': 'e2',
                  'purpose_id': 'sharing_grant',
                  'action': 'granted',
                  'notice_version': 'share-review-1.0',
                  'affirmative_action': 'tapped_share',
                  'channel': 'android',
                  'data_categories': ['insurance'],
                  'recipient': 'asha@example.com',
                  'event_timestamp': '2026-11-03T10:00:00+00:00',
                },
                {
                  'event_id': 'e1',
                  'purpose_id': 'privacy_notice',
                  'action': 'granted',
                  'notice_version': 'privacy-1.0',
                  'affirmative_action': 'ticked_checkbox',
                  'channel': 'android',
                  'event_timestamp': '2026-11-02T09:30:00+00:00',
                },
              ]),
              200);
        }
        if (req.method == 'POST' && path == '/consent') {
          if (failSaves) return http.Response('{"detail":"down"}', 503);
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          posted.add(body);
          marketing = body['action'] as String;
          return http.Response('{}', 201);
        }
        return http.Response('{"detail":"not found"}', 404);
      });
      return AppState(
        api: ApiClient(baseUrl: 'http://test', client: client),
        crypto: CryptoService(),
        store: SecureStore(),
      );
    }

    Future<void> pump(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 3000);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: state(),
        child: MaterialApp(
          theme: TijoriTheme.build(),
          home: const YourConsentsScreen(),
        ),
      ));
      await tester.pumpAndSettle();
    }

    setUp(() {
      posted = [];
      marketing = 'granted';
      failSaves = false;
    });

    testWidgets('shows status and history', (tester) async {
      await pump(tester);
      expect(find.text('Privacy Notice'), findsOneWidget);
      expect(find.textContaining('delete your account'), findsOneWidget);
      expect(find.text('Shared insurance with asha@example.com'),
          findsOneWidget);
      expect(find.text('Privacy Notice: Agreed'), findsOneWidget);
    });

    testWidgets('turning email offers off records a withdrawal',
        (tester) async {
      await pump(tester);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(posted.single['purpose'], 'marketing_email');
      expect(posted.single['action'], 'withdrawn');
      expect(posted.single['affirmative_action'], 'tapped_toggle');
      expect(posted.single['notice_hash'], _serverPrivacyHash);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    });

    testWidgets('if saving fails, nothing changes', (tester) async {
      await pump(tester);
      failSaves = true;
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(posted, isEmpty);
      expect(find.textContaining("Couldn't save your choice"), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    });
  });
}
