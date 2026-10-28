import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/add_record_screen.dart';
import 'package:tijori/screens/smart_import_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

const _policy = '''
Star Health and Allied Insurance Co. Ltd.
POLICY SCHEDULE - Family Health Optima
Policy No: P/171113/01/2025/004521
Period of Insurance: From 15/11/2025 To 14/11/2026
Sum Insured: Rs. 5,00,000
Cashless hospitalisation. IRDAI Reg No 129
''';

Category _insurance() => Category(
      id: 'insurance',
      name: 'Insurance',
      icon: 'shield',
      pillar: 'p',
      types: const ['Life', 'Health', 'Vehicle (car / bike)'],
      fields: const [
        'Insurer', 'Policy reference', 'Sum insured', 'Annual premium',
        'Renewal date', 'Insured person', 'Nominee',
      ],
      actions: const [],
      related: const [],
    );

Future<void> _pump(WidgetTester tester, String text) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final state = AppState(
    api: ApiClient(baseUrl: 'http://test'),
    crypto: CryptoService(),
    store: SecureStore(),
  )..categories = [_insurance()];
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: SmartImportScreen(preloadedText: text),
    ),
  ));
  await tester.pump();
}

void main() {
  testWidgets('shows what the document is and what was read',
      (tester) async {
    await _pump(tester, _policy);

    expect(find.text('Health insurance policy'), findsOneWidget);
    expect(find.text('VERY LIKELY'), findsOneWidget);
    expect(find.text('Insurance → Health'), findsOneWidget);
    expect(find.text('Found 4 details'), findsOneWidget);
    // The policy number is shown masked in the preview.
    expect(find.textContaining('•••• 4521'), findsOneWidget);
    expect(find.textContaining('P/171113'), findsNothing);
  });

  testWidgets('"Check and save" opens the form filled in, kind chosen',
      (tester) async {
    await _pump(tester, _policy);
    await tester.tap(find.text('Check and save'));
    await tester.pumpAndSettle();

    expect(find.byType(AddRecordScreen), findsOneWidget);
    final health =
        tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Health'));
    expect(health.selected, isTrue);
    await tester.dragUntilVisible(find.text('Star Health'),
        find.byType(ListView).first, const Offset(0, -250));
    expect(find.widgetWithText(TextFormField, 'Star Health'), findsOneWidget);
    expect(find.text('From your document — please check'), findsWidgets);
  });

  testWidgets('the user can correct the kind', (tester) async {
    await _pump(tester, _policy);
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Life insurance policy'));
    await tester.pumpAndSettle();
    expect(find.text('Insurance → Life'), findsOneWidget);
  });

  testWidgets('unrecognised documents ask what they are', (tester) async {
    await _pump(tester, 'A note about Sunday lunch.');
    expect(find.textContaining("couldn't tell what this is"), findsOneWidget);
    expect(find.text('Choose what it is'), findsOneWidget);
  });
}
