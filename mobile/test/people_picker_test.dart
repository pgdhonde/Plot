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

Future<TextEditingController> _pump(
  WidgetTester tester, {
  String field = 'Nominee',
  String text = '',
  List<ContactItem> contacts = const [_asha, _rohan, _lawyer],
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
        body: RecordFieldInput(
          field: field,
          controller: controller,
          onFill: (_) {},
        ),
      ),
    ),
  ));
  return controller;
}

Future<void> _openPicker(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Choose from your family'));
  await tester.pumpAndSettle();
}

void main() {
  test('person fields get the picker; notes and actions do not', () {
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

  test('choosing keeps typed names and the order', () {
    const known = {'Asha Kulkarni', 'Rohan Kulkarni'};
    expect(mergePeople('', {'Asha Kulkarni'}, known), 'Asha Kulkarni');
    // A typed name stays; an unticked family member goes; a new one is added.
    expect(
      mergePeople('Asha Kulkarni, Meera Joshi', {'Rohan Kulkarni'}, known),
      'Meera Joshi, Rohan Kulkarni',
    );
    expect(splitPeople(' A , ,B '), ['A', 'B']);
  });

  testWidgets('family first, then trusted contacts; several can be chosen',
      (tester) async {
    final controller = await _pump(tester);
    await _openPicker(tester);

    expect(find.text('Family members'), findsOneWidget);
    expect(find.text('Trusted contacts'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Asha Kulkarni')).dy,
      lessThan(tester.getTopLeft(find.text('Adv. Mehta')).dy),
    );
    expect(find.text('Spouse'), findsOneWidget);

    await tester.tap(find.text('Asha Kulkarni'));
    await tester.tap(find.text('Rohan Kulkarni'));
    await tester.pump();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    // Names only, separated by commas.
    expect(controller.text, 'Asha Kulkarni, Rohan Kulkarni');
  });

  testWidgets('the current names are ticked and can be unticked',
      (tester) async {
    final controller =
        await _pump(tester, text: 'Asha Kulkarni, Meera Joshi');
    await _openPicker(tester);
    final asha = tester.widget<CheckboxListTile>(
        find.widgetWithText(CheckboxListTile, 'Asha Kulkarni'));
    expect(asha.value, isTrue);

    await tester.tap(find.text('Asha Kulkarni'));
    await tester.pump();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(controller.text, 'Meera Joshi');
  });

  testWidgets('someone else: type any name', (tester) async {
    final controller = await _pump(tester, text: 'Asha Kulkarni');
    await _openPicker(tester);
    await tester.tap(find.text('Someone else…'));
    await tester.pumpAndSettle();

    expect(controller.text, 'Asha Kulkarni, ');
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.focusNode.hasFocus, isTrue);
    await tester.enterText(find.byType(TextFormField), 'Asha Kulkarni, Meera');
    expect(controller.text, 'Asha Kulkarni, Meera');
  });

  testWidgets('nobody added yet: says how, and typing still works',
      (tester) async {
    await _pump(tester, contacts: const []);
    await _openPicker(tester);
    expect(find.textContaining('Add family members in People'), findsOneWidget);
    expect(find.text('Someone else…'), findsOneWidget);
    expect(find.text('Done'), findsNothing);
  });

  testWidgets('other fields have no picker', (tester) async {
    await _pump(tester, field: 'Policy number');
    expect(find.byTooltip('Choose from your family'), findsNothing);
  });

  testWidgets('every record form gets it (shared field sections)',
      (tester) async {
    final controllers = {
      'Policy number': TextEditingController(),
      'Nominee': TextEditingController(),
    };
    addTearDown(() {
      for (final c in controllers.values) {
        c.dispose();
      }
    });
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((_) async => http.Response('[]', 200)),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    )..contacts = const [_asha];
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: RecordFieldSections(
              fields: controllers.keys.toList(),
              controllers: controllers,
              onFill: (_, __) {},
            ),
          ),
        ),
      ),
    ));
    expect(find.byTooltip('Choose from your family'), findsOneWidget);
  });
}
