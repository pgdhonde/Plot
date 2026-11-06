import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/door_sounds.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/core/vault_doors.dart';
import 'package:tijori/screens/more_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/vault_doors_layer.dart';

/// Sounds played, by name (nothing really plays in tests).
final _played = <String>[];

DoorSounds _sounds() => DoorSounds(play: (asset) async {
      _played.add(asset.split('/').last.replaceAll('.wav', ''));
    });

AppState _state({int loginStatus = 401}) => AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          if (r.url.path.endsWith('/auth/login')) {
            return http.Response(
                '{"detail": "Wrong email or password."}', loginStatus);
          }
          return http.Response('{}', 200);
        }),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
      doorSounds: _sounds(),
    );

/// The app with the doors over it, and a Sign out button.
Future<void> _pump(WidgetTester tester, AppState state,
    {bool still = false}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  if (still) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      builder: (context, child) => VaultDoorsLayer(child: child!),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () => signOutWithDoors(context),
              child: const Text('Sign out'),
            ),
          ),
        ),
      ),
    ),
  ));
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    _played.clear();
  });

  group('sounds', () {
    test('on by default; off plays nothing; the choice is remembered',
        () async {
      final store = SecureStore();
      final s = _sounds();
      await s.load(store);
      expect(s.enabled, isTrue);
      s.verify();
      expect(_played, ['door_verify']);

      await s.setEnabled(false);
      s.open();
      expect(_played, ['door_verify']);

      final again = _sounds();
      await again.load(store);
      expect(again.enabled, isFalse);
    });

    testWidgets('opening: chime, whoosh, welcome; closing: whoosh, clunk',
        (tester) async {
      final state = _state()..authenticated = true;
      await _pump(tester, state);
      state.doors.hold();
      state.doors.open();
      await tester.pumpAndSettle();
      expect(_played, ['door_verify', 'door_open', 'door_arrival']);

      _played.clear();
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      // The short pause to read "Your Tijori is locked", then sign-out.
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(_played, ['door_close', 'door_sealed']);
    });

    testWidgets('switched off in Account: the doors are silent',
        (tester) async {
      final state = _state();
      await state.doorSounds.setEnabled(false);
      await _pump(tester, state);
      state.doors.open();
      await tester.pumpAndSettle();
      expect(_played, isEmpty);
    });

    testWidgets('Account has the Vault door sounds switch, on', (tester) async {
      tester.view.physicalSize = const Size(1080, 3000);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      final state = _state();
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
            theme: TijoriTheme.build(),
            home: const Scaffold(body: MoreScreen())),
      ));
      await tester.pumpAndSettle();
      final tile = find.widgetWithText(SwitchListTile, 'Vault door sounds');
      await tester.ensureVisible(tile);
      expect(tester.widget<SwitchListTile>(tile).value, isTrue);
      await tester.tap(tile);
      await tester.pump();
      expect(state.doorSounds.enabled, isFalse);
    });
  });

  group('the controller', () {
    test('hold → open → opened', () {
      final d = VaultDoorsController();
      d.hold();
      expect(d.phase, DoorPhase.holding);
      d.open();
      expect(d.phase, DoorPhase.opening);
      d.opened();
      expect(d.busy, isFalse);
    });

    test('a failed sign-in takes the doors away', () {
      final d = VaultDoorsController()..hold();
      d.cancel();
      expect(d.phase, DoorPhase.idle);
    });

    test('closing completes once the doors are shut', () async {
      final d = VaultDoorsController();
      var done = false;
      final closed = d.close().then((_) => done = true);
      expect(d.phase, DoorPhase.closing);
      await Future<void>.delayed(Duration.zero);
      expect(done, isFalse);
      d.shut();
      await closed;
      expect(d.phase, DoorPhase.sealed);
      d.finishClose();
      expect(d.busy, isFalse);
    });
  });

  testWidgets('a wrong password: no doors, the error shows', (tester) async {
    final state = _state();
    await _pump(tester, state);
    await state.login(email: 'asha@example.com', password: 'wrong-password');
    await tester.pump();
    expect(state.authenticated, isFalse);
    expect(state.error, isNotNull);
    expect(state.doors.phase, DoorPhase.idle);
    expect(find.text('Opening your Tijori'), findsNothing);
  });

  testWidgets('after a sign-in the doors open, then go away', (tester) async {
    final state = _state();
    await _pump(tester, state);

    state.doors.hold(); // the password was accepted; the vault loads
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Opening your Tijori'), findsOneWidget);
    expect(find.text('T I J O R I · A I'), findsOneWidget);

    state.doors.open(); // everything is loaded
    await tester.pump(const Duration(milliseconds: 600)); // the lock turns
    expect(state.doors.phase, DoorPhase.opening);
    await tester.pumpAndSettle(); // the doors part (about 2.5 s in all)
    expect(state.doors.phase, DoorPhase.idle);
    expect(find.text('Opening your Tijori'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Sign out: the doors close and lock, then it signs out',
      (tester) async {
    final state = _state()..authenticated = true;
    await _pump(tester, state);

    await tester.tap(find.text('Sign out'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(state.doors.phase, DoorPhase.closing);
    expect(state.authenticated, isTrue); // not yet: the doors close first

    await tester.pump(const Duration(milliseconds: 1900)); // doors shut
    await tester.pump(const Duration(milliseconds: 600)); // lock turns
    expect(find.text('Your Tijori is locked'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 700)); // a moment to read
    await tester.pumpAndSettle();
    expect(state.authenticated, isFalse);
    expect(state.doors.phase, DoorPhase.idle);
  });

  testWidgets('an automatic sign-out happens at once, without doors',
      (tester) async {
    final state = _state()..authenticated = true;
    await _pump(tester, state);
    await state.logout(); // e.g. device removed, password changed elsewhere
    await tester.pump();
    expect(state.authenticated, isFalse);
    expect(state.doors.phase, DoorPhase.idle);
    expect(find.text('Your Tijori is locked'), findsNothing);
  });

  testWidgets('a tap skips the doors', (tester) async {
    final state = _state();
    await _pump(tester, state);
    state.doors.open();
    await tester.pump(const Duration(milliseconds: 100));
    expect(state.doors.phase, DoorPhase.opening);
    await tester.tapAt(const Offset(200, 300));
    await tester.pump();
    expect(state.doors.phase, DoorPhase.idle);
  });

  testWidgets('with "reduce motion", only a short fade', (tester) async {
    final state = _state();
    await _pump(tester, state, still: true);
    final start = tester.binding.clock.now();
    state.doors.open();
    await tester.pumpAndSettle();
    // A fade only: no lock turn, no sliding doors.
    expect(tester.binding.clock.now().difference(start).inMilliseconds,
        lessThan(1000));
    expect(state.doors.phase, DoorPhase.idle);
  });
}
