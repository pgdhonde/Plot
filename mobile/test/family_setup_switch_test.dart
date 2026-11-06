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
import 'package:tijori/screens/dashboard_screen.dart';
import 'package:tijori/screens/onboarding_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets(
      'Create family asks only for the name, then Home '
      '(setup questions switched off)',
      skip: familySetupQuestionsEnabled, (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    // A still family map, so the screen can settle.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((r) async {
          if (r.method == 'POST' && r.url.path.endsWith('/families')) {
            return http.Response(
                '{"id": "f1", "name_meta": "Dhonde", "role": "owner"}', 200);
          }
          return http.Response('[]', 200);
        }),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    )..userId = 'u1';

    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: const Scaffold(body: DashboardScreen()),
      ),
    ));
    await tester.pumpAndSettle();

    // Only the family name is asked.
    expect(find.text('Family name'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Dhonde');
    await tester.tap(find.text('Create family'));
    await tester.pumpAndSettle();

    expect(state.activeFamily?.name, 'Dhonde');
    // No "who is in your family / what do you have" questions.
    expect(find.byType(OnboardingScreen), findsNothing);
    expect(find.text('Dhonde family'), findsOneWidget); // Home's family map
  });
}
