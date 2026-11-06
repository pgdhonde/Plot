import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/features.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/readiness.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/attachment_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/add_record_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/attachment_picker.dart';
import 'package:tijori/widgets/guided_form.dart';
import 'package:tijori/widgets/record_form.dart';

// The product sheet's attributes ("more fields"), voice notes and the
// "Me (name)" choice.

final _friends = Category.fromJson({
  'id': 'friends',
  'name': 'Friends & trusted circle',
  'icon': 'user-check',
  'pillar': 'Family & support',
  'types': ['Close friend', 'Colleague'],
  'fields': ['Relationship', 'Phone'],
  'more_fields': ['Full name', 'Occupation', 'Pin code'],
  'actions': [],
  'related': [],
});

void main() {
  test('more fields follow the core fields; older servers send none', () {
    expect(_friends.allFields,
        ['Relationship', 'Phone', 'Full name', 'Occupation', 'Pin code']);
    final old = Category.fromJson({
      'id': 'x', 'name': 'X', 'pillar': 'p', 'types': [], 'fields': ['A'],
      'actions': [], 'related': [],
    });
    expect(old.moreFields, isEmpty);
    expect(old.allFields, ['A']);
  });

  test('more fields do not change the readiness score', () {
    final record = Record(
      id: 'r1',
      familyId: 'f1',
      category: 'friends',
      subtype: 'Close friend',
      title: '',
      ownerUserId: 'me',
      fields: [
        for (final k in ['Relationship', 'Phone'])
          EncryptedField(
              fieldKey: k, ciphertext: '', nonce: '', wrappedDek: '',
              keyVersion: 1),
      ],
    );
    final engine =
        ReadinessEngine(categories: [_friends], records: [record], links: []);
    expect(engine.checksFor('friends').map((c) => c.label),
        ['Relationship', 'Phone']);
    expect(engine.forRecord(record).score, 100);
  });

  test('sheet fields land in sensible groups and are not masked wrongly', () {
    final groups = {
      for (final g in groupFields([
        'Loan amount', 'EMI deduction date', 'Pin code', 'State', 'Guarantor',
        'Guidance after death', 'Loan reference',
      ]))
        g.title: g.fields,
    };
    expect(groups['Dates & renewals'], ['EMI deduction date']);
    expect(groups['Amounts'], ['Loan amount']);
    expect(groups['Where to find it'], ['Pin code', 'State']);
    expect(groups['People & contacts'], ['Guarantor']);
    expect(groups['Notes'], ['Guidance after death']);
    expect(isSensitiveField('Pin code'), isFalse);
    expect(isSensitiveField('Loan reference'), isTrue);
  });

  test('voice notes are attachable as encrypted audio', () {
    expect(attachmentMimeType('Voice note 22 Oct 2026.m4a'), 'audio/mp4');
    final note = PickedAttachment(
      bytes: Uint8List(4),
      name: 'Voice note.m4a',
      mimeType: 'audio/mp4',
      path: null,
      ownsPath: false,
      viaFilePicker: false,
    );
    expect(note.isAudio, isTrue);
    expect(note.kind, 'audio');
  });

  testWidgets('the form shows more fields, voice notes and "Me (name)"',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((_) async => http.Response('{}', 500)),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    )..displayName = 'Pournima Dhonde';
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: AddRecordScreen(category: _friends),
      ),
    ));
    await tester.pump();

    // All fields on one page.
    await tester.tap(find.text('All fields'));
    await tester.pump();
    expect(find.text('0 of 5 filled'), findsOneWidget);
    for (final f in _friends.allFields) {
      await tester.dragUntilVisible(find.widgetWithText(TextField, f),
          find.byType(ListView), const Offset(0, -200));
      expect(find.widgetWithText(TextField, f), findsOneWidget);
    }
    await tester.dragUntilVisible(find.text('Record voice note'),
        find.byType(ListView), const Offset(0, -200));
    expect(find.text('Voice notes & files'), findsOneWidget);
    expect(find.text('Attach file'), findsOneWidget);
    await tester.dragUntilVisible(find.text('Me (Pournima)'),
        find.byType(ListView), const Offset(0, 200));
    expect(find.widgetWithText(ChoiceChip, 'Me (Pournima)'), findsOneWidget);
  });

  testWidgets('guided: one question per step, live readiness, skip, review',
      (tester) async {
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
        home: AddRecordScreen(category: _friends),
      ),
    ));
    await tester.pump();

    // Step 1: what kind, and why it matters.
    expect(find.text("Let's add your friends & trusted circle"), findsOneWidget);
    expect(find.text('Your trusted circle, for when it matters.'),
        findsOneWidget);
    // Readiness (features.dart) shows only when it is switched on.
    const whenReady = readinessEnabled ? findsOneWidget : findsNothing;
    expect(find.text('Every detail you add helps your family'), whenReady);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Close friend'));
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();

    // "What identifies it?": extra details, none counting for readiness.
    expect(find.text('What identifies it?'), findsOneWidget);
    expect(find.byType(StepQuestion), findsOneWidget);
    expect(find.text('Skip for now'), findsOneWidget);
    expect(find.text('readiness'), findsNothing);
    await tester.enterText(
        find.widgetWithText(TextField, 'Full name'), 'Asha Kulkarni');
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Next'), findsOneWidget);
    expect(find.text('Every detail you add helps your family'), whenReady);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();

    // "Who is involved?": the core details are starred, and typing one
    // moves the ring and the encouragement.
    expect(find.text('Who is involved?'), findsOneWidget);
    expect(find.text('readiness'),
        readinessEnabled ? findsNWidgets(2) : findsNothing);
    await tester.enterText(
        find.widgetWithText(TextField, 'Relationship'), 'School friend');
    await tester.pumpAndSettle();
    expect(find.text('Good progress — keep going'), whenReady);
    expect(find.text('50%'), whenReady);

    // Walk to the end: review lists what was typed and what to add.
    while (find.text('Encrypt & save').evaluate().isEmpty) {
      await tester.tap(find.byWidgetPredicate((w) =>
          w is Text && (w.data == 'Next' || w.data == 'Skip for now')));
      await tester.pumpAndSettle();
    }
    expect(find.text('Ready to save?'), findsOneWidget);
    expect(find.text('Asha Kulkarni'), findsOneWidget);
    expect(find.text('School friend'), findsOneWidget);
    expect(find.text('Worth adding for your family'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'Phone'), findsOneWidget);

    // A suggestion jumps back to its step.
    await tester.tap(find.byType(ActionChip).first);
    await tester.pumpAndSettle();
    expect(find.text('Ready to save?'), findsNothing);
  });
}
