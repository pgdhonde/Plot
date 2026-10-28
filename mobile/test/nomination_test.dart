import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/nomination.dart';
import 'package:tijori/core/readiness.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/category_experience.dart';

const _will = 'Executor: Rohan Dhonde. My wife Asha Dhonde gets the Wakad '
    'flat; my daughter Riya gets the mutual funds.';

void main() {
  group('names', () {
    test('relationship words and percentages are not names', () {
      expect(displayName('Asha Dhonde (wife) 50%'), 'Asha Dhonde');
      expect(displayName('Smt. Asha Dhonde, Riya'), 'Smt. Asha Dhonde');
      expect(nameTokens('Smt. Asha Dhonde (wife)'), {'asha', 'dhonde'});
    });

    test('every name word must appear', () {
      expect(nameAppearsIn('Asha Dhonde', _will), isTrue);
      expect(nameAppearsIn('Riya', _will), isTrue);
      expect(nameAppearsIn('Asha Patil', _will), isFalse);
      expect(nameAppearsIn('', _will), isFalse);
      // Devanagari names work too.
      expect(nameAppearsIn('आशा धोंडे', 'नामनिर्देशित: आशा धोंडे'), isTrue);
    });
  });

  group('checks', () {
    test('nominee against the will', () {
      expect(checkAgainstWill('Asha Dhonde (wife)', [_will]).done, isTrue);
      final wrong = checkAgainstWill('Meera Shah', [_will]);
      expect(wrong.done, isFalse);
      expect(wrong.note, "Meera Shah isn't named in your will.");
      expect(checkAgainstWill('Asha', const []).done, isNull);
      expect(checkAgainstWill(null, [_will]).done, isNull);
    });

    test('nominee knows: shared with them in Tijori', () {
      const people = [
        (name: 'Asha Dhonde', email: 'asha@example.com'),
        (name: 'Rohan', email: 'rohan@example.com'),
      ];
      expect(checkShared('Asha Dhonde', people, {'ASHA@example.com'}).done,
          isTrue);
      final notShared = checkShared('Asha Dhonde', people, const {});
      expect(notShared.done, isFalse);
      expect(notShared.note, 'Not shared with Asha Dhonde yet.');
      // Not on the people list: can't tell.
      expect(checkShared('Meera', people, const {}).done, isNull);
    });

    test('overview across accounts', () {
      final o = NomineeOverview(const [
        (title: 'HDFC savings', nominee: 'Asha Dhonde'),
        (title: 'SBI FD', nominee: 'Asha'),
        (title: 'Zerodha', nominee: null),
        (title: 'LIC policy', nominee: 'Riya (daughter)'),
      ]);
      expect(o.total, 4);
      expect(o.covered, 3);
      expect(o.missing, ['Zerodha']);
      expect(o.byNominee, {'Asha Dhonde': 2, 'Riya': 1});
    });
  });

  testWidgets('investment page ticks what it can and flags the rest',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 9000);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    final category = Category(
      id: 'investments',
      name: 'Investments',
      icon: 'doc',
      pillar: 'p',
      types: const [],
      fields: const ['Nominee'],
      actions: const [],
      related: const [],
    );
    const values = {'Nominee': 'Meera Shah', 'Current value': '5 lakh'};
    final record = Record(
      id: 'r1',
      familyId: 'f1',
      category: 'investments',
      subtype: '',
      title: '',
      ownerUserId: 'u1',
      fields: [
        for (final k in values.keys)
          EncryptedField(
              fieldKey: k,
              ciphertext: '',
              nonce: '',
              wrappedDek: '',
              keyVersion: 1),
      ],
    );
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((_) async => http.Response('[]', 200)),
      ),
      crypto: CryptoService(),
      store: SecureStore(),
    );
    final readiness = ReadinessEngine(
            categories: [category], records: [record], links: const [])
        .forRecord(record);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
        theme: TijoriTheme.build(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: InvestmentExperience(
              record: record,
              values: values,
              readiness: readiness,
              onSave: (_) async {},
              onGo: (_) {},
              facts: const NominationFacts(
                willTexts: [_will],
                people: [(name: 'Meera Shah', email: 'meera@example.com')],
                sharedWith: {'meera@example.com'},
                accounts: [
                  (title: 'This fund', nominee: 'Meera Shah'),
                  (title: 'HDFC savings', nominee: null),
                ],
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // Will: Meera isn't in it — flagged, and can't be ticked by hand.
    expect(find.text('Nominee and will disagree'), findsOneWidget);
    expect(
        find.text("Checked automatically · Meera Shah isn't named in your "
            'will.'),
        findsOneWidget);
    final willTile = tester.widget<CheckboxListTile>(
        find.widgetWithText(CheckboxListTile, 'Nominee matches the will'));
    expect(willTile.value, isFalse);
    expect(willTile.onChanged, isNull);

    // Shared with Meera in Tijori — ticked automatically.
    final knowsTile = tester.widget<CheckboxListTile>(find.widgetWithText(
        CheckboxListTile, 'Nominee knows this investment exists'));
    expect(knowsTile.value, isTrue);
    expect(knowsTile.onChanged, isNull);

    // The platform check stays manual.
    final platformTile = tester.widget<CheckboxListTile>(find.widgetWithText(
        CheckboxListTile, 'Nominee registered with the platform'));
    expect(platformTile.onChanged, isNotNull);
    expect(find.text('1 / 3'), findsOneWidget);

    // Across accounts.
    expect(find.text('1 of 2 have a nominee'), findsOneWidget);
    expect(find.text('HDFC savings — no nominee'), findsOneWidget);
    expect(find.text('Meera Shah · 1 account'), findsOneWidget);
  });
}
