import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/app_lock.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/readiness.dart';
import 'package:tijori/core/readiness_pillars.dart';
import 'package:tijori/core/screen_security.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/screens/lock_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/record_form.dart';

/// A server that knows the password "secret".
(AppState, List<String>) _state({bool offline = false}) {
  final calls = <String>[];
  http.Response json(Object body) => http.Response(jsonEncode(body), 200,
      headers: {'content-type': 'application/json'});
  final state = AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((req) async {
        if (offline) throw http.ClientException('offline');
        final path = req.url.path.replaceFirst('/api/v1', '');
        calls.add(path);
        return switch (path) {
          '/auth/check-password' =>
            (jsonDecode(req.body) as Map)['password'] == 'secret'
                ? http.Response('', 204)
                : http.Response('{"detail":"Incorrect password."}', 403),
          '/auth/me' =>
            json({'id': 'u1', 'display_name': 'Pournima', 'email': 'p@x.in'}),
          '/crypto/profile' => http.Response('{"detail":"not found"}', 404),
          '/categories' =>
            json({'pillars': <String>[], 'count': 0, 'categories': <Object>[]}),
          _ => json(<Object>[]),
        };
      }),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
  )
    ..authenticated = true
    ..userId = 'u1'
    ..displayName = 'Pournima';
  return (state, calls);
}

Widget _app(AppState state, Widget home, {GlobalKey<NavigatorState>? nav}) {
  final key = nav ?? GlobalKey<NavigatorState>();
  return ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      navigatorKey: key,
      theme: TijoriTheme.build(),
      builder: (context, child) =>
          AppLockLayer(navigatorKey: key, child: child!),
      home: home,
    ),
  );
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('lock screen: wrong password, then unlock', (tester) async {
    final (state, _) = _state();
    state.lock();
    await tester.pumpWidget(_app(state, const LockScreen()));
    expect(find.text('Tijori is locked'), findsOneWidget);
    expect(find.text('Enter your password to continue, Pournima.'),
        findsOneWidget);

    await tester.enterText(find.byType(TextField), 'nope');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Wrong password. Try again.'), findsOneWidget);
    expect(state.locked, isTrue);

    await tester.enterText(find.byType(TextField), 'secret');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(state.locked, isFalse);
  });

  testWidgets('lock screen: offline', (tester) async {
    final (state, _) = _state(offline: true);
    state.lock();
    await tester.pumpWidget(_app(state, const LockScreen()));
    await tester.enterText(find.byType(TextField), 'secret');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text("You're offline. Connect to unlock Tijori."),
        findsOneWidget);
    expect(state.locked, isTrue);
  });

  testWidgets('locking closes open screens; the background is covered',
      (tester) async {
    final (state, _) = _state();
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(_app(
      state,
      Consumer<AppState>(
        builder: (context, s, _) => s.locked
            ? const LockScreen()
            : Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => const Text('A record page'))),
                  child: const Text('open'),
                ),
              ),
      ),
      nav: nav,
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('A record page'), findsOneWidget);

    // Going to the background shows the cover, coming back removes it.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(find.byType(PrivacyCover), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byType(PrivacyCover), findsNothing);
    expect(state.locked, isFalse); // back within 5 minutes

    state.screenTurnedOff();
    await tester.pumpAndSettle();
    expect(find.text('A record page'), findsNothing);
    expect(find.text('Tijori is locked'), findsOneWidget);
  });

  testWidgets('a hidden number asks once, and is kept out of screenshots',
      (tester) async {
    final (state, calls) = _state();
    await tester.pumpWidget(_app(
      state,
      const Scaffold(
        body: Column(children: [
          DetailRow(field: 'Account number', value: '001122334455'),
          DetailRow(field: 'Policy number', value: 'POL-998877'),
        ]),
      ),
    ));
    expect(find.text('•••• 4455'), findsOneWidget);

    await tester.tap(find.byTooltip('Show').first);
    await tester.pumpAndSettle();
    expect(find.text('Showing hidden numbers needs your password.'),
        findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextField, 'Password'), 'wrong');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('•••• 4455'), findsOneWidget);
    expect(ScreenSecurity.instance.secureScreens, 0);

    await tester.tap(find.byTooltip('Show').first);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Password'), 'secret');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('•••• 4455'), findsNothing);
    expect(ScreenSecurity.instance.secureScreens, 1);

    // The next one shows without asking again.
    final checks = calls.where((c) => c == '/auth/check-password').length;
    await tester.tap(find.byTooltip('Show').last);
    await tester.pumpAndSettle();
    expect(find.text('Enter your password'), findsNothing);
    expect(calls.where((c) => c == '/auth/check-password').length, checks);
    expect(ScreenSecurity.instance.secureScreens, 2);

    // Hiding again lets screenshots back.
    await tester.tap(find.byTooltip('Hide').first);
    await tester.tap(find.byTooltip('Hide').last);
    await tester.pump();
    expect(ScreenSecurity.instance.secureScreens, 0);
  });

  testWidgets('with the reveal check off, no password', (tester) async {
    final (state, _) = _state();
    state.passwordChecks = const PasswordChecks(askBeforeReveal: false);
    await tester.pumpWidget(_app(
      state,
      const Scaffold(
          body: DetailRow(field: 'Account number', value: '001122334455')),
    ));
    await tester.tap(find.byTooltip('Show'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your password'), findsNothing);
    expect(find.text('•••• 4455'), findsNothing);
    await tester.tap(find.byTooltip('Hide'));
    await tester.pump();
  });

  testWidgets('changing password checks asks for the password once',
      (tester) async {
    final (state, calls) = _state();
    await tester.pumpWidget(_app(state, const PasswordChecksScreen()));

    await tester.tap(find.text('Ask before deleting a record'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Password'), 'wrong');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(state.passwordChecks.askBeforeDelete, isTrue);

    await tester.tap(find.text('Ask before deleting a record'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextField, 'Password'), 'secret');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(state.passwordChecks.askBeforeDelete, isFalse);
    expect(state.passwordChecks.offered, isTrue);

    final checks = calls.where((c) => c == '/auth/check-password').length;
    // 15 minutes signs out, so it's no longer a lock choice.
    expect(find.text('15 min'), findsNothing);
    await tester.tap(find.text('1 min'));
    await tester.pumpAndSettle();
    expect(state.passwordChecks.lockAfterMinutes, 1);
    expect(calls.where((c) => c == '/auth/check-password').length, checks);
  });

  test('app lock counts towards Protected', () {
    expect(pillarStats(const <RecordReadiness>[])[ReadinessPillar.protected]!
        .total, 0);
    final off = pillarStats(const [], appLockOn: false)[ReadinessPillar.protected]!;
    final on = pillarStats(const [], appLockOn: true)[ReadinessPillar.protected]!;
    expect((off.done, off.total, off.score), (0, 1, 0));
    expect((on.done, on.total, on.score), (1, 1, 100));
  });
}
