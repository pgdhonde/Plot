import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/property_document_parser.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/add_record_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

final _property = Category(
  id: 'property',
  name: 'Properties',
  icon: 'home',
  pillar: 'p',
  types: const ['House', 'Apartment', 'Plot', 'Farm land'],
  fields: const ['Address / location'],
  actions: const [],
  related: const [],
);

void main() {
  test('scans recognise farm land, but not "non-agricultural" land', () {
    final parser = PropertyDocumentParser();
    expect(parser.parse('7/12 extract. Agricultural land, Gat No 41').subtype,
        'Farm land');
    expect(
        parser.parse('Non-agricultural land, Survey No 12, Plot No 4').subtype,
        'Land');
  });

  testWidgets('the kind must be chosen; the choice is saved', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);

    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((_) async => http.Response('{}', 500)),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    );
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: AddRecordScreen(category: _property),
      ),
    ));

    // Nothing is pre-selected.
    expect(find.text('What kind is it?'), findsOneWidget);
    for (final kind in _property.types) {
      final chip = tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, kind));
      expect(chip.selected, isFalse);
    }

    // The guided form won't move on without a kind…
    await tester.tap(find.text('Next'));
    await tester.pump();
    expect(find.text('Choose what kind it is'), findsOneWidget);
    expect(find.text('Step 1 of 4'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Farm land'));
    await tester.pump();
    expect(
        tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Farm land'))
            .selected,
        isTrue);
    expect(find.text('Choose what kind it is'), findsNothing);
  });

  testWidgets('a kind suggested by the family plan is pre-selected',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final state = AppState(
      api: ApiClient(baseUrl: 'http://test'),
      crypto: CryptoService(),
      store: SecureStore(),
    );
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: AddRecordScreen(category: _property, initialSubtype: 'Plot'),
      ),
    ));
    expect(
        tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Plot'))
            .selected,
        isTrue);
    expect(jsonEncode(_property.types), contains('Farm land'));
  });
}
