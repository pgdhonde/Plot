// In-app update: required below the server's minimum build, optional when
// Google Play (Android) or the server (iPhone) knows a newer one. Offline
// nothing is shown or blocked; the website never asks.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/app_store_page.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/core/update_service.dart';
import 'package:tijori/screens/update_required_screen.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/update_prompts.dart';

class FakePlay implements PlayUpdater {
  FakePlay({this.info});

  PlayUpdateInfo? info;
  int checks = 0;
  bool accept = true;
  bool immediateOk = true;
  int immediate = 0;
  int completed = 0;
  Completer<void>? download;

  @override
  Future<PlayUpdateInfo?> check() async {
    checks++;
    return info;
  }

  @override
  Future<bool> startFlexible() async {
    download = Completer<void>();
    await download!.future;
    return accept;
  }

  @override
  Future<void> completeFlexible() async => completed++;

  @override
  Future<bool> performImmediate() async {
    immediate++;
    return immediateOk;
  }
}

Map<String, dynamic> _versions(
        {int androidMin = 0, int iosMin = 0, int iosLatest = 0, String storeId = ''}) =>
    {
      'android': {'min': androidMin},
      'ios': {'min': iosMin, 'latest': iosLatest, 'store_id': storeId},
    };

UpdateService _service({
  UpdatePlatform platform = UpdatePlatform.android,
  int build = 37,
  Map<String, dynamic>? answer,
  bool offline = false,
  FakePlay? play,
  SecureStore? store,
  DateTime Function()? clock,
  void Function()? onRequest,
}) =>
    UpdateService(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((req) async {
          onRequest?.call();
          if (offline) throw http.ClientException('offline');
          expect(req.url.path, '/api/v1/app/version');
          return http.Response(jsonEncode(answer ?? _versions()), 200);
        }),
      ),
      store: store ?? SecureStore(MemorySecureStorage()),
      platform: platform,
      build: build,
      play: play,
      clock: clock,
    );

Future<void> _pump(WidgetTester tester, Widget home) => tester.pumpWidget(
    MaterialApp(theme: TijoriTheme.build(), home: home));

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() => debugOpenAppStorePage = null);

  group('checking', () {
    test('below the minimum build, an update is required', () async {
      final s = _service(answer: _versions(androidMin: 38), play: FakePlay());
      await s.check();
      expect(s.required, isTrue);
      expect(s.stage, UpdateStage.none);
    });

    test('at the minimum, nothing is required', () async {
      final s = _service(answer: _versions(androidMin: 37));
      await s.check();
      expect(s.required, isFalse);
    });

    test('offline or an odd answer: nothing shown, nothing blocked', () async {
      final s = _service(offline: true, play: FakePlay(
          info: const PlayUpdateInfo(available: true, versionCode: 40)));
      await s.check();
      expect(s.required, isFalse);
      expect(s.stage, UpdateStage.none);
    });

    test('the website never asks', () async {
      var asked = false;
      final s = _service(platform: UpdatePlatform.none, onRequest: () => asked = true);
      await s.check();
      expect(asked, isFalse);
      expect(s.required, isFalse);
    });

    test('Android: offered when Google Play has a newer version', () async {
      final play = FakePlay(info: const PlayUpdateInfo(available: true, versionCode: 38));
      final s = _service(play: play);
      await s.check();
      expect(s.stage, UpdateStage.offered);
      expect(s.latestBuild, 38);
    });

    test('Android: nothing when Google Play has nothing newer or can\'t tell', () async {
      for (final info in [const PlayUpdateInfo(available: false), null]) {
        final s = _service(play: FakePlay(info: info));
        await s.check();
        expect(s.stage, UpdateStage.none);
      }
    });

    test('iPhone: offered when the server knows a newer build', () async {
      final s = _service(
          platform: UpdatePlatform.ios,
          build: 35,
          answer: _versions(iosLatest: 36, storeId: '6700000001'));
      await s.check();
      expect(s.stage, UpdateStage.offered);
      expect(s.iosStoreId, '6700000001');
    });

    test('a store number that isn\'t digits is ignored', () async {
      final s = _service(
          platform: UpdatePlatform.ios,
          build: 35,
          answer: _versions(iosLatest: 36, storeId: 'https://evil.example'));
      await s.check();
      expect(s.iosStoreId, '');
    });

    test('"Not now" keeps quiet for 3 days', () async {
      var now = DateTime(2027, 1, 1, 10);
      final store = SecureStore(MemorySecureStorage());
      final play = FakePlay(info: const PlayUpdateInfo(available: true, versionCode: 38));
      UpdateService make() => _service(play: play, store: store, clock: () => now);

      final first = make();
      await first.check();
      expect(first.stage, UpdateStage.offered);
      await first.notNow();
      expect(first.stage, UpdateStage.none);

      now = now.add(const Duration(days: 2));
      final later = make();
      await later.check();
      expect(later.stage, UpdateStage.none);

      now = now.add(const Duration(days: 2));
      final afterThree = make();
      await afterThree.check();
      expect(afterThree.stage, UpdateStage.offered);
    });

    test('checks at most once a day', () async {
      var requests = 0;
      var now = DateTime(2027, 1, 1, 10);
      final s = _service(clock: () => now, onRequest: () => requests++);
      await s.checkIfDue();
      await s.checkIfDue();
      expect(requests, 1);
      now = now.add(const Duration(hours: 25));
      await s.checkIfDue();
      expect(requests, 2);
    });
  });

  group('screens', () {
    testWidgets('Android: Update, downloading, then Restart', (tester) async {
      final play = FakePlay(info: const PlayUpdateInfo(available: true, versionCode: 38));
      final s = _service(play: play);
      await tester.runAsync(s.check);
      await _pump(
        tester,
        UpdateBarLayer(
          updates: s,
          child: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showUpdateOffer(context, s),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update-offer-android')), findsOneWidget);
      expect(find.text('Version 38'), findsOneWidget);

      await tester.tap(find.byKey(const Key('update-start')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('update-downloading')), findsOneWidget);

      play.download!.complete();
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('update-ready')), findsOneWidget);
      await tester.tap(find.byKey(const Key('update-restart')));
      await tester.pump();
      expect(play.completed, 1);
    });

    testWidgets('Android: saying no to Google Play hides the bar', (tester) async {
      final play = FakePlay(info: const PlayUpdateInfo(available: true))..accept = false;
      final s = _service(play: play);
      await tester.runAsync(s.check);
      await _pump(tester, UpdateBarLayer(updates: s, child: const Scaffold()));
      unawaited(s.startDownload());
      await tester.pump();
      expect(find.byKey(const Key('update-downloading')), findsOneWidget);
      play.download!.complete();
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('update-downloading')), findsNothing);
      expect(find.byKey(const Key('update-ready')), findsNothing);
    });

    testWidgets('iPhone: the alert opens the App Store page', (tester) async {
      String? opened;
      debugOpenAppStorePage = (id) => opened = id;
      final s = _service(
          platform: UpdatePlatform.ios,
          build: 35,
          answer: _versions(iosLatest: 36, storeId: '6700000001'));
      await tester.runAsync(s.check);
      await _pump(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showUpdateOffer(context, s),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update-offer-ios')), findsOneWidget);
      await tester.tap(find.byKey(const Key('update-open-store')));
      await tester.pumpAndSettle();
      expect(opened, '6700000001');
      expect(s.stage, UpdateStage.none);
    });

    testWidgets('required on Android: Update now runs Google Play\'s update',
        (tester) async {
      final play = FakePlay();
      final s = _service(answer: _versions(androidMin: 40), play: play);
      await tester.runAsync(s.check);
      await _pump(tester, UpdateRequiredScreen(updates: s));
      expect(find.byKey(const Key('update-required-title')), findsOneWidget);
      await tester.tap(find.byKey(const Key('update-now')));
      await tester.pumpAndSettle();
      expect(play.immediate, 1);
      expect(find.byKey(const Key('update-required-note')), findsNothing);

      play.immediateOk = false;
      await tester.tap(find.byKey(const Key('update-now')));
      await tester.pumpAndSettle();
      expect(find.textContaining('update Tijori from Google Play'), findsOneWidget);
    });

    testWidgets('required on iPhone without a store number: words, no button',
        (tester) async {
      final s = _service(
          platform: UpdatePlatform.ios, build: 35, answer: _versions(iosMin: 36));
      await tester.runAsync(s.check);
      await _pump(tester, UpdateRequiredScreen(updates: s));
      expect(find.byKey(const Key('update-now')), findsNothing);
      expect(find.text('Update Tijori from the App Store.'), findsOneWidget);
    });

    testWidgets('the required screen can\'t be left with back', (tester) async {
      final s = _service(answer: _versions(androidMin: 40), play: FakePlay());
      await tester.runAsync(s.check);
      await _pump(tester, UpdateRequiredScreen(updates: s));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('update-required-title')), findsOneWidget);
    });
  });
}
