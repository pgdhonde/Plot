import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/features.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/home_shell.dart';
import 'package:tijori/screens/more_screen.dart';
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
    ..families = [family]
    ..activeFamily = family;
}

Future<void> _open(
    WidgetTester tester, Future<void> Function(BuildContext) show) async {
  tester.view.physicalSize = const Size(1080, 2400);
  // A little wider than a phone: the test font's block glyphs would wrap
  // the tile titles onto a second line.
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: _state(),
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => show(context),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('family switcher: no "Shared with you" row while it is off',
      (tester) async {
    await _open(tester, showFamilySwitcher);
    expect(find.text('Start a new family'), findsOneWidget);
    expect(find.text('Shared with you'),
        sharedInboxEntryEnabled ? findsOneWidget : findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('"+" sheet: no scan or guided plan while they are off',
      (tester) async {
    await _open(tester, showQuickAdd);
    expect(find.text('Add a record'), findsOneWidget);
    expect(find.text('Add a task'), findsOneWidget);
    const hidden = scanAndPlansEnabled ? findsOneWidget : findsNothing;
    expect(find.text('Scan a document'), hidden);
    expect(find.text('Start a guided plan'), hidden);
    expect(tester.takeException(), isNull);
  });
}
