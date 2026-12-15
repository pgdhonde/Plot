import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/platform.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/home_shell.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

AppState _state({bool family = true}) {
  final f = Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner');
  return AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((_) async => http.Response('[]', 200)),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
  )
    ..userId = 'u1'
    ..displayName = 'Pournima Dhonde'
    ..families = family ? [f] : []
    ..activeFamily = family ? f : null;
}

const _phone = (Size(1080, 2400), 2.5);
const _computer = (Size(1400, 900), 1.0);

Future<void> _pump(WidgetTester tester, AppState state,
    {(Size, double) view = _phone}) async {
  tester.view.physicalSize = view.$1;
  tester.view.devicePixelRatio = view.$2;
  addTearDown(tester.view.reset);
  // The family map keeps moving; a still map lets the screen settle.
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(theme: TijoriTheme.build(), home: const HomeShell()),
  ));
  await tester.pumpAndSettle();
}

Finder _step(String id) => find.byKey(ValueKey('tour-$id'));

Future<void> _next(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, 'Next'));
  await tester.pumpAndSettle();
}

/// Replays the tour from Account, as a user would.
Future<void> _replay(WidgetTester tester, {bool wide = false}) async {
  final account = find.text('Account');
  await tester.tap(wide ? account.first : account.last);
  await tester.pumpAndSettle();
  // The tile's own tap (it may sit under the bottom bar after scrolling).
  final tile = find.widgetWithText(ListTile, 'Take the app tour');
  tester.widget<ListTile>(tile).onTap!();
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  for (final (name, view, wide) in [
    ('phone', _phone, false),
    ('computer', _computer, true),
  ]) {
    testWidgets('replay from Account walks every step: $name', (tester) async {
      await _pump(tester, _state(), view: view);
      await _replay(tester, wide: wide);
      expect(tester.takeException(), isNull);

      const ids = ['today', 'add', 'records', 'todo', 'family', 'account'];
      for (var i = 0; i < ids.length; i++) {
        expect(_step(ids[i]), findsOneWidget, reason: ids[i]);
        expect(find.text('${i + 1} of 6'), findsOneWidget);
        await _next(tester);
        expect(tester.takeException(), isNull, reason: ids[i]);
      }
      expect(_step('end'), findsOneWidget);
      expect(find.text("You're all set"), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(_step('end'), findsNothing);
      // The tour moved to Today; the home screen is back.
      expect(find.text('Take the app tour'), findsNothing);
    });
  }

  testWidgets('Back goes to the step before; Skip ends at once',
      (tester) async {
    await _pump(tester, _state());
    await _replay(tester);
    expect(find.text('Back'), findsNothing); // not on the first step
    await _next(tester);
    expect(_step('add'), findsOneWidget);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(_step('today'), findsOneWidget);

    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    expect(_step('today'), findsNothing);
    expect(_step('end'), findsNothing);
  });

  testWidgets('the system back button ends the tour', (tester) async {
    await _pump(tester, _state());
    await _replay(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_step('today'), findsNothing);
  });

  testWidgets('no family yet: that step is left out', (tester) async {
    await _pump(tester, _state(family: false));
    await _replay(tester);
    expect(find.text('1 of 5'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      expect(_step('family'), findsNothing);
      await _next(tester);
    }
    expect(_step('end'), findsOneWidget);
  });

  testWidgets('"Add something" at the end opens the add menu',
      (tester) async {
    // Computer width: the "+" menu's small tiles are too narrow for the
    // test font on a phone (a test-only overflow, unrelated to the tour).
    await _pump(tester, _state(), view: _computer);
    await _replay(tester, wide: true);
    for (var i = 0; i < 6; i++) {
      await _next(tester);
    }
    await tester.tap(find.text('Add something'));
    await tester.pumpAndSettle();
    expect(find.text('What would you like to take care of?'), findsOneWidget);
  });

  group('after sign-up', () {
    // On the web the Emergency Kit is app-only (a note, no screen), so the
    // tour follows straight away.
    setUp(() => AppPlatform.debugIsWeb = true);
    tearDown(() => AppPlatform.debugIsWeb = null);

    testWidgets('the tour runs once, after the Emergency Kit', (tester) async {
      final state = _state()
        ..pendingEmergencyKit = true
        ..pendingAppTour = true;
      await _pump(tester, state);
      expect(_step('today'), findsOneWidget);
      expect(state.pendingAppTour, isFalse);
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      expect(_step('today'), findsNothing);
    });

    testWidgets('existing users (no sign-up just now) get no tour',
        (tester) async {
      final state = _state()..pendingEmergencyKit = true;
      await _pump(tester, state);
      expect(_step('today'), findsNothing);
    });
  });
}
