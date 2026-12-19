import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/record_whose.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/contact_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/categories_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

ContactItem _member(String name, String relationship, {String userId = ''}) =>
    ContactItem(
      id: 'c-$name',
      email: '${name.toLowerCase()}@example.com',
      name: name,
      relation: 'family',
      relationship: relationship,
      status: userId.isEmpty ? 'pending' : 'active',
      userId: userId,
    );

Category _cat(String id, String name) => Category(
      id: id,
      name: name,
      icon: 'bank',
      pillar: 'server group',
      types: const ['A'],
      fields: const ['F'],
      actions: const [],
      related: const [],
    );

Record _rec(String id, String category,
        {String owner = 'u1', String ownerName = ''}) =>
    Record(
      id: id,
      familyId: 'f1',
      category: category,
      subtype: '',
      title: 'Record $id',
      ownerUserId: owner,
      ownerName: ownerName,
      fields: const [],
    );

/// Answers "whose is it" from a map instead of decrypting.
class _State extends AppState {
  _State(this.belongs)
      : super(
          api: ApiClient(baseUrl: 'http://test'),
          crypto: CryptoService(),
          store: SecureStore(),
        );

  final Map<String, String?> belongs;

  @override
  Future<String?> readRecordField(Record record, String fieldKey) async =>
      !belongs.containsKey(record.id)
          ? ''
          : fieldKey == 'Belongs to' || belongs[record.id] == null
              ? belongs[record.id]
              : '';
}

void main() {
  group('WhoseResolver', () {
    final asha = _member('Asha', 'Spouse', userId: 'u2');
    final rohan = _member('Rohan', 'Child');
    WhoseResolver resolver(List<ContactItem> contacts) => WhoseResolver(
        myUserId: 'u1', myName: 'Pournima Dhonde', contacts: contacts);

    test('empty or "Me" is whoever added the record', () {
      final r = resolver([asha]);
      expect(r.resolve(ownerUserId: 'u1', ownerName: '', belongsTo: '').key,
          'me');
      expect(r.resolve(ownerUserId: 'u1', ownerName: '', belongsTo: 'Me').label,
          'Me (Pournima)');
      // Asha saved it as "Me": it's Asha's, not mine.
      final p = r.resolve(ownerUserId: 'u2', ownerName: 'Asha', belongsTo: 'Me');
      expect(p.label, 'Asha (Spouse)');
    });

    test('a family member by name, case-insensitively', () {
      final p = resolver([asha])
          .resolve(ownerUserId: 'u1', ownerName: '', belongsTo: ' asha ');
      expect(p.label, 'Asha (Spouse)');
      expect(
          resolver([asha])
              .resolve(
                  ownerUserId: 'u2', ownerName: 'Asha', belongsTo: 'Pournima Dhonde')
              .isMe,
          isTrue);
    });

    test('an old label matches the one member with that relationship', () {
      expect(
          resolver([asha, rohan])
              .resolve(ownerUserId: 'u1', ownerName: '', belongsTo: 'Child')
              .label,
          'Rohan (Child)');
      // Two children: can't tell which, so the label stays.
      final two = resolver([asha, rohan, _member('Meera', 'Child')])
          .resolve(ownerUserId: 'u1', ownerName: '', belongsTo: 'Child');
      expect(two.label, 'Child');
      // Nobody with that relationship.
      expect(
          resolver([asha])
              .resolve(ownerUserId: 'u1', ownerName: '', belongsTo: 'Parents')
              .label,
          'Parents');
    });

    test('choices: me, family members, then other names', () {
      final r = resolver([asha, rohan]);
      final found = [
        r.resolve(ownerUserId: 'u1', ownerName: '', belongsTo: 'Grandparents'),
        r.resolve(ownerUserId: 'u1', ownerName: '', belongsTo: 'Asha'),
      ];
      expect(whoseChoices(r, found).map((p) => p.label), [
        'Me (Pournima)',
        'Asha (Spouse)',
        'Rohan (Child)',
        'Grandparents',
      ]);
    });

    test('trusted contacts and myself are not family choices', () {
      const lawyer = ContactItem(
          id: 'c-l',
          email: 'l@example.com',
          name: 'Lawyer',
          relation: 'trusted',
          relationship: 'Lawyer',
          status: 'active');
      final self = _member('Pournima', 'Self', userId: 'u1');
      expect(familyWhoseChoices([asha, lawyer, self], 'u1'),
          {'Asha': 'Spouse'});
    });
  });

  testWidgets('Kya Hai filters categories by whose they are', (tester) async {
    tester.view.physicalSize = const Size(1500, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _State({
      'i1': 'Asha', // my record, in Asha's name
      'p1': '', // mine
      'h1': 'Child', // the one child: Rohan
    })
      ..userId = 'u1'
      ..displayName = 'Pournima'
      ..categories = [
        _cat('insurance', 'Insurance'),
        _cat('property', 'Properties'),
        _cat('bank', 'Bank accounts'),
        _cat('health', 'Health records'),
      ]
      ..contacts = [
        _member('Asha', 'Spouse', userId: 'u2'),
        _member('Rohan', 'Child'),
      ]
      ..records = [
        _rec('i1', 'insurance'),
        _rec('p1', 'property'),
        _rec('h1', 'health'),
      ]
      // Asha's own bank account, shared with me.
      ..sharedInFamily = [_rec('b1', 'bank', owner: 'u2', ownerName: 'Asha')];
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
          theme: TijoriTheme.build(),
          home: const Scaffold(body: CategoriesScreen())),
    ));
    await tester.pumpAndSettle();
    expect(find.text('4 categories · 4 records'), findsOneWidget);

    Future<void> choose(String label) async {
      await tester.tap(find.byKey(const Key('kya-hai-whose')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await choose('Asha (Spouse)');
    expect(find.text('2 categories · 2 records'), findsOneWidget);
    expect(find.text('Insurance'), findsOneWidget);
    expect(find.text('Bank accounts'), findsOneWidget);
    expect(find.text('Properties'), findsNothing);
    expect(find.text('Health records'), findsNothing);
    expect(find.text('Everything that belongs to Asha (Spouse).'),
        findsOneWidget);

    await choose('Me (Pournima)');
    expect(find.text('1 category · 1 record'), findsOneWidget);
    expect(find.text('Properties'), findsOneWidget);
    expect(find.text('Insurance'), findsNothing);

    await choose('Rohan (Child)');
    expect(find.text('Health records'), findsOneWidget);
    expect(find.text('1 category · 1 record'), findsOneWidget);

    // Opening a tile keeps the person chosen.
    await tester.tap(find.text('Health records'));
    await tester.pumpAndSettle();
    expect(find.text('Record h1'), findsOneWidget);
    // The person chip is chosen, and the filter shows as a chip too.
    expect(find.text('Rohan'), findsWidgets);
    expect(find.text('Family: Rohan (Child)'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await choose('Everyone');
    expect(find.text('4 categories · 4 records'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a device that cannot open records greys out the filter',
      (tester) async {
    tester.view.physicalSize = const Size(1500, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _State({'p1': null})
      ..userId = 'u1'
      ..categories = [_cat('property', 'Properties')]
      ..records = [_rec('p1', 'property')];
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
          theme: TijoriTheme.build(),
          home: const Scaffold(body: CategoriesScreen())),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Link this device to filter by person.'), findsOneWidget);
  });
}
