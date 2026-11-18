import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/features.dart';
import 'package:tijori/core/secret_guard.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/contact_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/add_record_screen.dart';
import 'package:tijori/screens/edit_record_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/guided_form.dart';
import 'package:tijori/widgets/typed_record_form.dart';

Map<String, dynamic> _f(String key,
        {String? label, String kind = 'text', List<String> options = const [],
        List<String> linkTo = const []}) =>
    {
      'key': key,
      'label': label ?? key,
      'kind': kind,
      'options': options,
      'link_to': linkTo,
    };

/// Bank deposits as the server serves it (ADR-014), trimmed.
final _deposits = Category.fromJson({
  'id': 'savings',
  'name': 'Bank deposits',
  'icon': 'piggy-bank',
  'pillar': 'Wealth & assets',
  'types': ['Fixed deposit', 'Recurring deposit', 'Small savings', 'Cash'],
  'fields': ['Institution', 'Deposit reference', 'Principal amount',
      'Interest rate', 'Maturity date', 'Nominee'],
  'actions': <String>[],
  'related': <String>[],
  'schema_version': 2,
  'type_specs': [
    {
      'id': 'fixed-deposit-fd',
      'label': 'Fixed Deposit (FD)',
      'aliases': ['Fixed deposit'],
      'hidden': false,
      'tiers': {
        'essential': [
          _f('Institution', label: 'Bank / provider'),
          _f('Deposit reference', label: 'Receipt or account no.', kind: 'masked'),
          _f('Principal amount', label: 'Principal', kind: 'amount'),
        ],
        'helpful': [
          _f('Maturity date', kind: 'date'),
          _f('Nominee', kind: 'person'),
        ],
        'additional': [
          _f('Payout option',
              kind: 'select', options: ['Cumulative', 'Payout']),
          _f('Linked account', kind: 'link', linkTo: ['bank']),
        ],
      },
      'documents': {
        'essential': 'FD receipt / deposit advice',
        'helpful': 'Nomination confirmation',
        'additional': 'Interest / TDS statement',
      },
    },
    {
      'id': 'recurring-deposit-rd',
      'label': 'Recurring Deposit (RD)',
      'aliases': ['Recurring deposit'],
      'hidden': false,
      'tiers': {
        'essential': [
          _f('Institution', label: 'Bank'),
          _f('Monthly instalment', kind: 'amount'),
        ],
        'helpful': <Object>[],
        'additional': <Object>[],
      },
      'documents': {'essential': 'RD advice / passbook'},
    },
    {
      'id': 'other-deposit',
      'label': 'Other deposit',
      'aliases': ['Small savings', 'Cash'],
      'hidden': true,
      'tiers': {
        'essential': [_f('Institution')],
        'helpful': <Object>[],
        'additional': <Object>[],
      },
      'documents': <String, String>{},
    },
  ],
});

final _cards = Category.fromJson({
  'id': 'loans',
  'name': 'Loans & liabilities',
  'icon': 'file-minus',
  'pillar': 'Wealth & assets',
  'types': ['Credit card'],
  'fields': ['Lender'],
  'actions': <String>[],
  'related': <String>[],
  'type_specs': [
    {
      'id': 'credit-card-overdraft',
      'label': 'Credit Card / Overdraft',
      'aliases': ['Credit card'],
      'tiers': {
        'essential': [
          _f('Lender', label: 'Issuer'),
          _f('Card last 4 digits', label: 'Last 4 digits', kind: 'masked'),
        ],
        'helpful': [_f('Notes')],
        'additional': <Object>[],
      },
      'documents': <String, String>{},
    },
  ],
});

AppState _state() {
  final family = Family(id: 'f1', name: 'Dhonde', region: 'IN', role: 'owner');
  return AppState(
    api: ApiClient(baseUrl: 'http://test'),
    crypto: CryptoService(),
    store: SecureStore(),
  )
    ..userId = 'u1'
    ..displayName = 'Ria Dhonde'
    ..contacts = const [
      ContactItem(
        id: 'c1',
        email: 'asha@example.com',
        name: 'Asha',
        relation: 'family',
        relationship: 'Mother',
        status: 'active',
      ),
      ContactItem(
        id: 'c2',
        email: 'ca@example.com',
        name: 'Mr. Joshi',
        relation: 'trusted',
        relationship: 'CA',
        status: 'active',
      ),
    ]
    ..families = [family]
    ..activeFamily = family
    ..categories = [_deposits, _cards]
    ..records = [
      Record(
        id: 'b1',
        familyId: 'f1',
        category: 'bank',
        subtype: 'Savings account',
        title: 'HDFC savings',
        ownerUserId: 'u1',
        fields: const [],
      ),
    ];
}

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(1080, 6000);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: _state(),
    child: MaterialApp(theme: TijoriTheme.build(), home: home),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  group('type specs', () {
    test('parse, and old type names open the new types', () {
      final specs = _deposits.typeSpecs;
      expect(_deposits.pickableTypes.map((t) => t.label),
          ['Fixed Deposit (FD)', 'Recurring Deposit (RD)']);
      expect(typeSpecFor(specs, 'Fixed deposit')!.id, 'fixed-deposit-fd');
      expect(typeSpecFor(specs, 'Fixed Deposit (FD)')!.id, 'fixed-deposit-fd');
      // Removed types still open, in the form kept for older records.
      expect(typeSpecFor(specs, 'Cash')!.id, 'other-deposit');
      expect(typeSpecFor(specs, 'Something new')!.id, 'other-deposit');
      expect(typeSpecFor(specs, ''), isNull);
      final fd = specs.first;
      expect(fd.field('Institution')!.label, 'Bank / provider');
      expect(fd.valueFields.map((f) => f.key), isNot(contains('Linked account')));
      expect(fd.field('Linked account')!.linkName, 'linked account');
    });

    test('later levels open as far as saved values reach', () {
      final fd = _deposits.typeSpecs.first;
      expect(revealedFor(fd, const {'Institution': 'SBI'}), 0);
      expect(revealedFor(fd, const {'Nominee': 'Asha'}), 1);
      expect(revealedFor(fd, const {'Payout option': 'Payout'}), 2);
      expect(revealedFor(fd, const {}, links: const {'Linked account': 'b1'}),
          2);
    });
  });

  group('secrets are refused', () {
    test('passwords, PINs, OTPs, keys and seed phrases', () {
      expect(secretProblem('Password: hunter22'), isNotNull);
      expect(secretProblem('UPI PIN is 4321'), isNotNull);
      expect(secretProblem('cvv - 123'), isNotNull);
      expect(
          secretProblem('abandon ability able about above absent absorb '
              'abstract absurd abuse access accident'),
          isNotNull);
      expect(secretProblem('-----BEGIN PRIVATE KEY-----\nMIIE'), isNotNull);
      // A full card number only where a card is asked for.
      expect(secretProblem('4111 1111 1111 1111', cardField: true), isNotNull);
      expect(secretProblem('4111111111111111'), isNull);
      expect(secretProblem('1234', lastFourOnly: true), isNull);
      expect(secretProblem('12345678', lastFourOnly: true), isNotNull);
    });

    test('ordinary details pass', () {
      expect(secretProblem('Flat 4, Kothrud, Pune, PIN - 411038'), isNull);
      expect(secretProblem('Kept in the bedroom locker'), isNull);
      expect(secretProblem('50100234567890'), isNull);
      expect(secretProblem('Ask Asha for the password'), isNull);
    });
  });

  group('Add', () {
    testWidgets('one page: type first, key details, then more on request',
        skip: !typedFormsEnabled, (tester) async {
      await _pump(tester, AddRecordScreen(category: _deposits));
      // No steps, no "Guided / All fields" switch.
      expect(find.byType(GuidedProgressHeader), findsNothing);
      expect(find.text('All fields'), findsNothing);
      expect(find.text('Choose what kind it is'), findsOneWidget);
      // Only the offered types; "Other deposit" is for older records.
      expect(find.text('Other deposit'), findsNothing);

      await _tap(tester, find.text('Fixed Deposit (FD)'));
      expect(find.text('Bank / provider'), findsOneWidget);
      expect(find.text('Receipt or account no.'), findsOneWidget);
      expect(find.text('Principal'), findsOneWidget);
      expect(find.textContaining('FD receipt / deposit advice', findRichText: true), findsOneWidget);
      expect(find.text('Maturity date'), findsNothing);

      await _tap(tester, find.text('Add more details'));
      expect(find.text('Maturity date'), findsOneWidget);
      expect(find.textContaining('Nomination confirmation', findRichText: true), findsOneWidget);
      expect(find.text('Payout option'), findsNothing);

      await _tap(tester, find.text('More details'));
      expect(find.text('Payout option'), findsOneWidget);
      expect(find.text('Linked account'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('changing the type keeps what was typed in shared fields',
        skip: !typedFormsEnabled, (tester) async {
      await _pump(tester, AddRecordScreen(category: _deposits));
      await _tap(tester, find.text('Fixed Deposit (FD)'));
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Bank / provider'), 'SBI');
      await _tap(tester, find.text('Recurring Deposit (RD)'));
      expect(find.text('Bank'), findsOneWidget);
      expect(find.text('SBI'), findsOneWidget);
      expect(find.text('Monthly instalment'), findsOneWidget);
    });

    testWidgets('saving needs a type, and refuses a secret',
        skip: !typedFormsEnabled, (tester) async {
      await _pump(tester, AddRecordScreen(category: _cards));
      // One type: chosen already.
      expect(find.text('Issuer'), findsOneWidget);
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Issuer'), 'HDFC, PIN is 1234');
      // The last-4 box takes digits only, at most four.
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Last 4 digits'), '12ab345');
      await tester.pump();
      expect(find.text('1234'), findsOneWidget);
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Issuer'), 'HDFC password: x1');
      await tester.tap(find.text('Encrypt & save'));
      await tester.pump();
      expect(find.textContaining("Issuer: Don't save passwords"),
          findsOneWidget);
    });

    testWidgets('without a type the save asks for one',
        skip: !typedFormsEnabled, (tester) async {
      await _pump(tester, AddRecordScreen(category: _deposits));
      await tester.tap(find.text('Encrypt & save'));
      await tester.pump();
      expect(find.text('Choose what kind it is first'), findsWidgets);
    });

    testWidgets('a category without type specs keeps the old form',
        (tester) async {
      final plain = Category(
        id: 'pets',
        name: 'Pets & care',
        icon: 'paw',
        pillar: 'p',
        types: const ['Dog', 'Cat'],
        fields: const ['Pet name'],
        actions: const [],
        related: const [],
      );
      await _pump(tester, AddRecordScreen(category: plain));
      expect(find.byType(GuidedProgressHeader), findsOneWidget);
    });
  });

  group('layout and whose', () {
    test('one column on phones, more on wide screens', () {
      expect(fieldColumns(400), 1);
      expect(fieldColumns(700), 2);
      expect(fieldColumns(1400), 3);
    });

    testWidgets('no name box; whose is a dropdown of the family',
        skip: !typedFormsEnabled, (tester) async {
      await _pump(tester, AddRecordScreen(category: _deposits));
      expect(find.text('About this record'), findsNothing);
      expect(find.widgetWithText(TextField, 'Name'), findsNothing);
      expect(find.text('Me (Ria)'), findsOneWidget);
      await tester.tap(find.text('Me (Ria)'));
      await tester.pumpAndSettle();
      // Family members from People; trusted contacts aren't owners.
      expect(find.text('Asha · Mother'), findsOneWidget);
      expect(find.text('Mr. Joshi · CA'), findsNothing);
      expect(find.text('Someone else…'), findsOneWidget);
      await tester.tap(find.text('Asha · Mother'));
      await tester.pumpAndSettle();
      expect(find.text('Asha · Mother'), findsOneWidget);
    });

    testWidgets('wide screens put fields side by side',
        skip: !typedFormsEnabled, (tester) async {
      tester.view.physicalSize = const Size(1600, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: _state(),
        child: MaterialApp(
          theme: TijoriTheme.build(),
          home: AddRecordScreen(category: _deposits, initialSubtype: 'Fixed deposit'),
        ),
      ));
      await tester.pumpAndSettle();
      final a = tester.getTopLeft(find.text('Bank / provider'));
      final b = tester.getTopLeft(find.text('Receipt or account no.'));
      expect((a.dy - b.dy).abs(), lessThan(4));
      expect(b.dx, greaterThan(a.dx));
      // The type chooser and "Whose is it?" share a row.
      final kind = tester.getTopLeft(find.text('What kind is it?'));
      final whose = tester.getTopLeft(find.text('Whose is it?'));
      expect((kind.dy - whose.dy).abs(), lessThan(4));
    });

    testWidgets('an older "Spouse" stays choosable when editing',
        skip: !typedFormsEnabled, (tester) async {
      await _pump(
          tester,
          EditRecordScreen(
            record: Record(
                id: 'd2',
                familyId: 'f1',
                category: 'savings',
                subtype: 'Fixed deposit',
                title: '',
                ownerUserId: 'u1',
                fields: const []),
            values: const {'Institution': 'SBI', 'Belongs to': 'Spouse'},
          ));
      expect(find.text('Spouse'), findsOneWidget);
    });
  });

  group('Edit', () {
    Record rec(String subtype) => Record(
          id: 'd1',
          familyId: 'f1',
          category: 'savings',
          subtype: subtype,
          title: 'SBI FD',
          ownerUserId: 'u1',
          fields: const [],
        );

    testWidgets('an older record opens in its new type, nothing hidden',
        skip: !typedFormsEnabled, (tester) async {
      await _pump(
          tester,
          EditRecordScreen(record: rec('Fixed deposit'), values: const {
            'Institution': 'SBI',
            'Nominee': 'Asha',
            'Old note': 'Renew in March',
          }));
      expect(find.text('Bank / provider'), findsOneWidget);
      expect(find.text('SBI'), findsOneWidget);
      // Nominee is a helpful detail with a value: that level is open.
      expect(find.text('Asha'), findsOneWidget);
      // A value this form doesn't ask for stays, under "Other details".
      await tester.scrollUntilVisible(find.text('Other details'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Renew in March'), findsOneWidget);
    });

    testWidgets('a removed type opens in the form kept for it',
        skip: !typedFormsEnabled, (tester) async {
      await _pump(
          tester,
          EditRecordScreen(
              record: rec('Small savings'),
              values: const {'Institution': 'Post office'}));
      expect(find.text('Other deposit'), findsOneWidget);
      expect(find.text('Post office'), findsOneWidget);
    });
  });

  testWidgets('record page: values by level with labels; numbers hidden',
      (tester) async {
    final fd = _deposits.typeSpecs.first;
    await _pump(
        tester,
        Scaffold(
          body: SingleChildScrollView(
            child: TypedDetailsView(type: fd, values: const {
              'Deposit reference': 'FD00123456',
              'Nominee': 'Asha',
              'Old note': 'Renew in March',
            }),
          ),
        ));
    expect(find.text('Key details'), findsOneWidget);
    expect(find.text('Receipt or account no.'), findsOneWidget);
    expect(find.text('•••• 3456'), findsOneWidget);
    expect(find.text('Helpful details'), findsOneWidget);
    expect(find.text('Other details'), findsOneWidget);
    expect(find.text('Additional details'), findsNothing);
  });

  test('Bank deposits follows its own switch', () {
    expect(hiddenCategoryIds.contains('savings'), !savingsCategoryEnabled);
  });
}
