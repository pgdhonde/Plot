import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/models/record_link_models.dart';
import 'package:tijori/screens/edit_record_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/record_form.dart';

Record _record({String title = 'Home cover', String subtype = 'Home'}) =>
    Record(
      id: 'r1',
      familyId: 'f1',
      category: 'insurance',
      subtype: subtype,
      title: title,
      ownerUserId: 'u1',
      fields: const [],
    );

void main() {
  group('groupFields', () {
    test('sorts a long form into sections, keeping field order', () {
      final groups = groupFields([
        'Insurer',
        'Policy reference',
        'Sum insured',
        'Renewal date',
        'Claims contact',
        'Original document location',
        'Instruction summary',
      ]);
      expect({for (final g in groups) g.title: g.fields}, {
        'Key details': ['Insurer', 'Policy reference'],
        'Amounts': ['Sum insured'],
        'Dates & renewals': ['Renewal date'],
        'People & contacts': ['Claims contact'],
        'Where to find it': ['Original document location'],
        'Notes': ['Instruction summary'],
      });
    });

    test('short forms stay one section', () {
      final groups = groupFields(['Lender', 'Outstanding amount']);
      expect(groups.single.title, 'Details');
      expect(groups.single.fields, ['Lender', 'Outstanding amount']);
    });

    test('identifiers stay key details; phones are contacts', () {
      final groups = {
        for (final g in groupFields([
          'Consumer number',
          'Phone',
          'Amount',
          'Next due date',
        ]))
          g.title: g.fields,
      };
      expect(groups['Key details'], ['Consumer number']);
      expect(groups['People & contacts'], ['Phone']);
      expect(fieldKeyboard('Phone'), TextInputType.phone);
      expect(fieldKeyboard('Email'), TextInputType.emailAddress);
    });
  });

  group('EditRecordScreen', () {
    late List<http.Request> requests;

    Future<RecordEditResult?> pumpEdit(
      WidgetTester tester,
      Map<String, String> values, {
      bool allFields = true,
    }) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      requests = [];
      final api = ApiClient(
        baseUrl: 'http://test',
        client: MockClient((request) async {
          requests.add(request);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'id': 'r1',
              'family_id': 'f1',
              'category': 'insurance',
              'subtype_meta': body['subtype_meta'] ?? 'Home',
              'title_meta': body['title_meta'] ?? 'Home cover',
              'owner_user_id': 'u1',
              'fields': <Object>[],
            }),
            200,
          );
        }),
      );
      final state =
          AppState(api: api, crypto: CryptoService(), store: SecureStore());
      RecordEditResult? result;
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          theme: TijoriTheme.build(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          EditRecordScreen(record: _record(), values: values),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      if (allFields) {
        await tester.tap(find.text('All fields'));
        await tester.pumpAndSettle();
      }
      return result;
    }

    testWidgets('shows current values and saves a new name', (tester) async {
      await pumpEdit(tester, {'Insurer': 'HDFC Ergo'});
      expect(find.text('HDFC Ergo'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Home cover'),
        'Pune flat cover',
      );
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      expect(requests, hasLength(1));
      expect(requests.single.method, 'PATCH');
      expect(requests.single.url.path, '/api/v1/records/r1');
      expect(jsonDecode(requests.single.body), {'title_meta': 'Pune flat cover'});
      expect(find.byType(EditRecordScreen), findsNothing);
    });

    testWidgets('clearing every detail is refused', (tester) async {
      await pumpEdit(tester, {'Insurer': 'HDFC Ergo'});
      await tester.enterText(find.widgetWithText(TextField, 'HDFC Ergo'), '');
      await tester.tap(find.text('Save changes'));
      await tester.pump();

      expect(find.text('Keep at least one detail, or delete the record.'),
          findsOneWidget);
      expect(requests, isEmpty);
    });

    testWidgets("values this device can't decrypt aren't editable",
        (tester) async {
      await pumpEdit(tester, {
        'Insurer': 'HDFC Ergo',
        'Nominee': '•••• (unable to decrypt)',
      });
      expect(find.text("Some details can't be opened here"), findsOneWidget);
      expect(find.text('•••• (unable to decrypt)'), findsNothing);
    });

    testWidgets('leaving with unsaved changes asks first', (tester) async {
      await pumpEdit(tester, {'Insurer': 'HDFC Ergo'});
      await tester.enterText(
          find.widgetWithText(TextField, 'HDFC Ergo'), 'ICICI Lombard');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);

      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.byType(EditRecordScreen), findsNothing);
      expect(requests, isEmpty);
    });

    testWidgets('guided: quick save from any step, and what is changing',
        (tester) async {
      await pumpEdit(tester, {'Insurer': 'HDFC Ergo'}, allFields: false);
      expect(find.text('Update Home cover'), findsOneWidget);
      expect(find.text('Step 1 of 4'), findsOneWidget);
      // Nothing changed yet: no quick save.
      expect(find.widgetWithText(TextButton, 'Save'), findsNothing);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('HDFC Ergo'), findsOneWidget);
      await tester.enterText(
          find.widgetWithText(TextField, 'HDFC Ergo'), 'ICICI Lombard');
      await tester.pump();
      expect(find.widgetWithText(TextButton, 'Save'), findsOneWidget);

      // The last step lists the change: old struck through, new below.
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text("What's changing"), findsOneWidget);
      expect(find.text('HDFC Ergo'), findsOneWidget);
      expect(find.text('ICICI Lombard'), findsOneWidget);
      expect(find.text('Save changes'), findsOneWidget);
    });
  });
}
