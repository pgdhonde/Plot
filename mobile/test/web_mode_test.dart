// ADR-008 Part 1: the app running in a browser, with details locked,
// phone-only features hidden and the most sensitive actions kept to the apps.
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
import 'package:tijori/screens/devices_screen.dart';
import 'package:tijori/screens/emergency_kit_screen.dart';
import 'package:tijori/screens/home_shell.dart';
import 'package:tijori/screens/more_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/voice_note.dart';

AppState _state() => AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((req) async {
          if (req.url.path.endsWith('/devices')) {
            return http.Response(
                '{"devices":[{"id":"d1","device_name":"Pixel 8",'
                '"device_public_key":"","status":"active","this_device":false}]}',
                200);
          }
          return http.Response('[]', 200);
        }),
      ),
      crypto: CryptoService(),
      store: SecureStore(MemorySecureStorage()),
    )
      ..authenticated = true
      ..cryptoRecoveryRequired = true
      ..userId = 'u1'
      ..displayName = 'Pournima'
      ..families = [Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner')];

Future<void> _pump(WidgetTester tester, AppState state, Widget home) async {
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(theme: TijoriTheme.build(), home: home),
  ));
  await tester.pump(const Duration(milliseconds: 500));
}

Widget _button(String label, void Function(BuildContext) onTap) => Builder(
      builder: (context) => Scaffold(
        body: TextButton(onPressed: () => onTap(context), child: Text(label)),
      ),
    );

void main() {
  setUp(() {
    AppPlatform.debugIsWeb = true;
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() => AppPlatform.debugIsWeb = null);

  test('the web keeps nothing in browser storage', () async {
    final store = SecureStore(MemorySecureStorage());
    await store.saveTokens('access', 'refresh');
    expect(await store.readAccess(), 'access');
    // The real (browser) storage was never touched.
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
    await store.clearSession();
    expect(await store.readAccess(), isNull);
  });

  test('the web uses its bundled fonts; the apps keep theirs', () {
    expect(TijoriTheme.build().textTheme.bodyMedium!.fontFamily, 'WebRoboto');
    expect(TijoriTheme.build().textTheme.bodyMedium!.fontFamilyFallback,
        ['WebDevanagari', 'WebEmoji']);
    AppPlatform.debugIsWeb = false;
    expect(TijoriTheme.build().textTheme.bodyMedium!.fontFamily, 'Roboto');
  });

  testWidgets('the banner offers to unlock this browser (ADR-008 Part 2)',
      (tester) async {
    await _pump(tester, _state(), const HomeShell());
    expect(find.textContaining("This browser can't open your details yet"),
        findsOneWidget);
    expect(find.text('Link with my phone'), findsOneWidget);
  });

  testWidgets('More hides app-only items and says the apps are safest',
      (tester) async {
    final state = _state()..cryptoRecoveryRequired = false;
    await _pump(tester, state, const MoreScreen());
    expect(find.text('Password checks'), findsNothing);
    expect(find.text('Link a device'), findsNothing);
    expect(find.text('Your devices'), findsOneWidget);
    // Privacy policy is on the web too, where Link a device isn't.
    expect(find.text('Privacy policy'), findsOneWidget);
    // Under both cards on the web's Account page.
    await tester.scrollUntilVisible(find.text(webHelpMessage), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text(webHelpMessage), findsOneWidget);
  });

  testWidgets('making backup codes is app-only', (tester) async {
    await _pump(tester, _state(),
        _button('kit', (c) => openEmergencyKit(c, password: 'x')));
    await tester.tap(find.text('kit'));
    await tester.pump();
    expect(find.text(appOnlyMessage), findsOneWidget);
    expect(find.byType(EmergencyKitScreen), findsNothing);
  });

  testWidgets('removing a device is app-only', (tester) async {
    await _pump(tester, _state(), const DevicesScreen());
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pump();
    expect(find.text(appOnlyMessage), findsOneWidget);
    expect(find.text('Remove "Pixel 8"?'), findsNothing);
  });

  testWidgets('voice notes are recorded in the app', (tester) async {
    await _pump(tester, _state(), _button('voice', recordVoiceNote));
    await tester.tap(find.text('voice'));
    await tester.pump();
    expect(find.text('Voice notes can be recorded in the Tijori app.'),
        findsOneWidget);
  });
}
