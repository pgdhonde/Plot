import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/contact_models.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/people_picker.dart';
import 'package:tijori/widgets/record_form.dart';

const _asha = ContactItem(
  id: 'c1',
  email: 'asha@example.com',
  name: 'Asha Kulkarni',
  relation: 'family',
  relationship: 'Spouse',
  status: 'active',
);
const _rohan = ContactItem(
  id: 'c2',
  email: 'rohan@example.com',
  name: 'Rohan Kulkarni',
  relation: 'family',
  relationship: 'Son',
  status: 'pending',
);
const _lawyer = ContactItem(
  id: 'c3',
  email: 'mehta@example.com',
  name: 'Adv. Mehta',
  relation: 'trusted',
  relationship: 'Lawyer',
  status: 'pending',
);
const _people = [_lawyer, _asha, _rohan];

Future<TextEditingController> _pump(
  WidgetTester tester, {
  String field = 'Nominee',
  String text = '',
  List<ContactItem> contacts = _people,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  final state = AppState(
    api: ApiClient(
      baseUrl: 'http://test',
      client: MockClient((_) async => http.Response('[]', 200)),
    ),
    crypto: CryptoService(),
    store: SecureStore(),
  )..contacts = contacts;
  final controller = TextEditingController(text: text);
  addTearDown(controller.dispose);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      theme: TijoriTheme.build(),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: RecordFieldInput(
            field: field,
            controller: controller,
            onFill: (_) {},
          ),
        ),
      ),
    ),
  ));
  return controller;
}

Future<void> _tapField(WidgetTester tester) async {
  await tester.tap(find.byType(TextFormField));
  await tester.pumpAndSettle();
}

Finder _option(String text) => find.widgetWithText(ListTile, text);

void main() {
  test('person fields get the dropdown; notes and actions do not', () {
    for (final f in [
      'Nominee',
      'Insured person',
      'Executor / coordinator',
      'Beneficiary',
      'Plan guardian',
    ]) {
      expect(isPeopleField(f), isTrue, reason: f);
    }
    for (final f in [
      'Update nominee',
      'Beneficiary context',
      'Confirm executor',
      'Policy number',
      'Nominee or heir',
    ]) {
      expect(isPeopleField(f), isFalse, reason: f);
    }
  });

  test('options: everyone at first, then what matches, then the typed name',
      () {
    List<String> names(String text) => [
          for (final o in peopleOptions(text, const [_asha, _rohan]))
            o.typed ? "Use '${o.name}'" : o.name,
        ];
    expect(names(''), ['Asha Kulkarni', 'Rohan Kulkarni']);
    expect(names('as'), ['Asha Kulkarni', "Use 'as'"]);
    expect(names('Meera'), ["Use 'Meera'"]);
    // After a complete name: the people not chosen yet.
    expect(names('Asha Kulkarni'), ['Rohan Kulkarni']);
    expect(names('Asha Kulkarni, '), ['Rohan Kulkarni']);
    expect(names('Asha Kulkarni, ro'), ['Rohan Kulkarni', "Use 'ro'"]);
  });

  test('choosing replaces the name being typed or adds after the others', () {
    const asha = PersonOption('Asha Kulkarni');
    const rohan = PersonOption('Rohan Kulkarni');
    expect(applyPersonOption('', asha), 'Asha Kulkarni');
    expect(applyPersonOption('as', asha), 'Asha Kulkarni');
    expect(applyPersonOption('Asha Kulkarni', rohan),
        'Asha Kulkarni, Rohan Kulkarni');
    expect(applyPersonOption('Asha Kulkarni, ro', rohan),
        'Asha Kulkarni, Rohan Kulkarni');
    expect(applyPersonOption('Meera', const PersonOption('Meera', typed: true)),
        'Meera');
  });

  testWidgets('tapping the field opens the dropdown: family first',
      (tester) async {
    await _pump(tester);
    expect(find.text('Pick from your family, or type any name'),
        findsOneWidget);
    await _tapField(tester);

    expect(_option('Asha Kulkarni'), findsOneWidget);
    expect(_option('Rohan Kulkarni'), findsOneWidget);
    expect(_option('Adv. Mehta'), findsOneWidget);
    expect(find.text('Spouse'), findsOneWidget);
    // Family members before trusted contacts.
    expect(
      tester.getTopLeft(_option('Rohan Kulkarni')).dy,
      lessThan(tester.getTopLeft(_option('Adv. Mehta')).dy),
    );
  });

  testWidgets('pick one, then another', (tester) async {
    final controller = await _pump(tester);
    await _tapField(tester);
    await tester.tap(_option('Asha Kulkarni'));
    await tester.pumpAndSettle();
    expect(controller.text, 'Asha Kulkarni');

    // The dropdown now offers the rest.
    await tester.enterText(find.byType(TextFormField), 'Asha Kulkarni, ');
    await tester.pumpAndSettle();
    expect(_option('Asha Kulkarni'), findsNothing);
    await tester.tap(_option('Rohan Kulkarni'));
    await tester.pumpAndSettle();
    expect(controller.text, 'Asha Kulkarni, Rohan Kulkarni');
  });

  testWidgets('typing narrows the list and any other name can be used',
      (tester) async {
    final controller = await _pump(tester);
    await _tapField(tester);
    await tester.enterText(find.byType(TextFormField), 'ro');
    await tester.pumpAndSettle();
    expect(_option('Rohan Kulkarni'), findsOneWidget);
    expect(_option('Asha Kulkarni'), findsNothing);

    await tester.enterText(find.byType(TextFormField), 'Meera Joshi');
    await tester.pumpAndSettle();
    expect(find.text("Use 'Meera Joshi'"), findsOneWidget);
    expect(find.text('Someone not in your People list'), findsOneWidget);
    await tester.tap(_option("Use 'Meera Joshi'"));
    await tester.pumpAndSettle();
    expect(controller.text, 'Meera Joshi');
  });

  testWidgets('with nobody in People, typing still works', (tester) async {
    final controller = await _pump(tester, contacts: const []);
    await _tapField(tester);
    expect(find.byType(ListTile), findsNothing);
    await tester.enterText(find.byType(TextFormField), 'Meera');
    await tester.pumpAndSettle();
    expect(find.text("Use 'Meera'"), findsOneWidget);
    expect(controller.text, 'Meera');
  });

  testWidgets('other fields have no dropdown', (tester) async {
    await _pump(tester, field: 'Policy number');
    await _tapField(tester);
    expect(find.byType(ListTile), findsNothing);
    expect(find.byIcon(Icons.arrow_drop_down), findsNothing);
  });
}
