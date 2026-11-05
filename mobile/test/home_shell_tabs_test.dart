import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/home_shell.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

AppState _state() {
  final family = Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner');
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
    ..families = [family]
    ..activeFamily = family
    ..categories = [
      Category(
        id: 'bank',
        name: 'Bank accounts',
        icon: 'bank',
        pillar: 'p',
        types: const ['Savings'],
        fields: const ['Bank'],
        actions: const [],
        related: const [],
      ),
    ];
}

void main() {
  // The side menu shows full titles and comes first; the bottom bar shows
  // short names and comes last.
  for (final (name, size, ratio, tabs, pick) in [
    (
      'computer (side menu)',
      const Size(1400, 900),
      1.0,
      ['Kya Hai', 'Family To-Do', 'Account', 'Today'],
      (Finder f) => f.first,
    ),
    (
      'phone (bottom bar)',
      const Size(1080, 2400),
      2.5,
      ['Kya Hai', 'To-Do', 'Account', 'Today'],
      (Finder f) => f.last,
    ),
  ]) {
    testWidgets('four tabs, each opens: $name', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      // The family map keeps moving; a still map lets the screen settle.
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: _state(),
        child: MaterialApp(theme: TijoriTheme.build(), home: const HomeShell()),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // No Readiness tab; Account replaces Family Studio.
      expect(find.text('Readiness'), findsNothing);
      expect(find.text('Family Studio'), findsNothing);

      for (final tab in tabs) {
        await tester.tap(pick(find.text(tab)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: tab);
      }
      await tester.tap(pick(find.text('Account')));
      await tester.pumpAndSettle();
      expect(find.text('People & helpers'), findsOneWidget);
      expect(find.text('Privacy policy'), findsOneWidget);
    });
  }
}
