import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/privacy_controls_text.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/screens/privacy_controls_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

void main() {
  test('seven sections, A to G, and none of the notes meant for the team', () {
    expect([
      for (final s in privacyControlSections) s.title
    ], [
      'Data we process',
      'Why we process it',
      'People you have authorised',
      'Sharing permissions',
      'Download your data',
      'Correct your information',
      'Delete your account',
    ]);
    final all = [
      for (final s in privacyControlSections)
        for (final b in s.blocks) '${b.lead ?? ''} ${b.text}',
    ].join('\n');
    for (final note in [
      'should be retained only while',
      'not currently confirmed as available',
      'must be confirmed in the export flow',
      'must be confirmed before deletion is finalised',
      'should be explained in the Privacy Notice',
      'Do not launch',
    ]) {
      expect(all, isNot(contains(note)), reason: note);
    }
  });

  testWidgets('the list opens each section', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    FlutterSecureStorage.setMockInitialValues({});
    // Messages and rights to Tijori switched off on this server (404).
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((_) async => http.Response('{"detail":"Not Found"}', 404)),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    );
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: const PrivacyControlsScreen(),
      ),
    ));
    expect(find.text('Your Privacy & Data Controls'), findsOneWidget);
    for (final s in privacyControlSections) {
      expect(find.text(s.title), findsOneWidget);
    }

    await tester.ensureVisible(find.text('Delete your account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete your account'));
    await tester.pumpAndSettle();
    expect(find.byType(PrivacyControlPage), findsOneWidget);
    expect(find.text('Permanent deletion'), findsOneWidget);
    expect(find.textContaining('Do not launch'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
