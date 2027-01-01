// Android back on the main tabs: another tab goes to Today; on Today the
// first back warns, a second within 3 seconds signs out and closes the app.
// The website and iPhone are unchanged.
import 'package:flutter/foundation.dart' hide Category;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/door_sounds.dart';
import 'package:tijori/core/platform.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/home_shell.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/vault_doors_layer.dart';

AppState _state() {
  final family = Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner');
  return AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((_) async => http.Response('[]', 200)),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
    doorSounds: DoorSounds(play: (_) async {}),
  )
    ..authenticated = true
    ..userId = 'u1'
    ..displayName = 'Pournima Dhonde'
    ..families = [family]
    ..activeFamily = family
    // Loaded categories: Kya Hai shows them instead of a spinner.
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
  late List<String> systemCalls;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    systemCalls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      systemCalls.add(call.method);
      return null;
    });
  });

  tearDown(() {
    AppPlatform.debugIsWeb = null;
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<AppState> pumpHome(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final state = _state();
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        builder: (context, child) => VaultDoorsLayer(child: child!),
        home: const HomeShell(),
      ),
    ));
    await tester.pumpAndSettle();
    return state;
  }

  Future<void> pressBack(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  bool onTab(WidgetTester tester, int i) =>
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex ==
      i;

  final warning = find.byKey(const Key('back-to-sign-out'));

  testWidgets('from another tab, back goes to Today and stays in the app',
      (tester) async {
    final state = await pumpHome(tester);
    await tester.tap(find.text('Kya Hai').last);
    await tester.pumpAndSettle();
    expect(onTab(tester, 1), isTrue);

    await pressBack(tester);
    expect(onTab(tester, 0), isTrue);
    expect(warning, findsNothing);
    expect(state.authenticated, isTrue);
    expect(systemCalls, isNot(contains('SystemNavigator.pop')));
  });

  testWidgets('on Today, the first back only warns', (tester) async {
    final state = await pumpHome(tester);
    await pressBack(tester);
    expect(warning, findsOneWidget);
    expect(find.textContaining('Press back again to sign out'), findsOneWidget);
    expect(state.authenticated, isTrue);
    expect(systemCalls, isNot(contains('SystemNavigator.pop')));
  });

  testWidgets('a second back within 3 seconds signs out and closes the app',
      (tester) async {
    final state = await pumpHome(tester);
    await pressBack(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(state.authenticated, isFalse);
    expect(systemCalls, contains('SystemNavigator.pop'));
  });

  testWidgets('after 3 seconds, back warns again instead of signing out',
      (tester) async {
    final state = await pumpHome(tester);
    await pressBack(tester);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(warning, findsNothing);

    await pressBack(tester);
    expect(warning, findsOneWidget);
    expect(state.authenticated, isTrue);
    expect(systemCalls, isNot(contains('SystemNavigator.pop')));
  });

  testWidgets('a screen opened on top closes first', (tester) async {
    final state = await pumpHome(tester);
    Navigator.of(tester.element(find.byType(HomeShell))).push(
        MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('A record'))));
    await tester.pumpAndSettle();

    await pressBack(tester);
    await tester.pumpAndSettle();
    expect(find.text('A record'), findsNothing);
    expect(warning, findsNothing);
    expect(state.authenticated, isTrue);
  });

  for (final (name, web, platform) in [
    ('iPhone', false, TargetPlatform.iOS),
    ('the website', true, TargetPlatform.android),
  ]) {
    testWidgets('$name: unchanged, no warning', (tester) async {
      AppPlatform.debugIsWeb = web;
      debugDefaultTargetPlatformOverride = platform;
      final state = await pumpHome(tester);
      await pressBack(tester);
      expect(warning, findsNothing);
      expect(state.authenticated, isTrue);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
