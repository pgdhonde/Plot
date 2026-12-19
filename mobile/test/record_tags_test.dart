import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/record_tags.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/contact_models.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/categories_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';
import 'package:tijori/widgets/record_tags_card.dart';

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

/// Answers record details from a map instead of decrypting.
class _State extends AppState {
  _State(this.details)
      : super(
          api: ApiClient(baseUrl: 'http://test'),
          crypto: CryptoService(),
          store: SecureStore(),
        );

  /// record id → field key → value.
  final Map<String, Map<String, String>> details;

  @override
  Future<String?> readRecordField(Record record, String fieldKey) async =>
      details[record.id]?[fieldKey] ?? '';
}

Widget _app(AppState state, Widget home) => ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(theme: TijoriTheme.build(), home: home),
    );

void main() {
  group('tags', () {
    test('cleaned, without repeats, commas split', () {
      expect(parseTags(' Monetise ,monetise, Sell,, Keep   safe '),
          ['Monetise', 'Sell', 'Keep safe']);
      expect(parseTags(null), isEmpty);
      expect(cleanTag('  '), isNull);
      expect(cleanTag('a,b'), 'a b');
      expect(cleanTag('x' * 40)!.length, maxTagLength);
    });

    test('saved as readable text; empty removes the detail', () {
      expect(joinTags(['Monetise', 'Sell', 'sell']), 'Monetise, Sell');
      expect(joinTags(const []), '');
    });

    test('every tag once, first spelling wins, alphabetical', () {
      expect(
          allTags([
            ['Sell', 'monetise'],
            ['Monetise', 'Urgent'],
          ]),
          ['monetise', 'Sell', 'Urgent']);
    });

    test('details rows leave the tags out', () {
      expect(withoutTags({'Bank': 'SBI', tagsField: 'Sell'}), {'Bank': 'SBI'});
    });
  });

  testWidgets('owner adds a suggested tag and removes it', (tester) async {
    var saved = <String>[];
    var tags = <String>[];
    final state = _State({})..userId = 'u1';
    await tester.pumpWidget(_app(
      state,
      Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => RecordTagsCard(
            tags: tags,
            canEdit: true,
            onChanged: (t) async {
              saved = t;
              setState(() => tags = t);
            },
          ),
        ),
      ),
    ));
    expect(find.textContaining('Add your own labels'), findsOneWidget);

    await tester.tap(find.byKey(const Key('add-tag')));
    await tester.pumpAndSettle();
    for (final s in tagSuggestions) {
      expect(find.widgetWithText(ActionChip, s), findsOneWidget);
    }
    await tester.tap(find.widgetWithText(ActionChip, 'Monetise'));
    await tester.pumpAndSettle();
    expect(saved, ['Monetise']);
    expect(find.text('Monetise'), findsOneWidget);

    // A typed tag; the one already on the record isn't offered again.
    await tester.tap(find.byKey(const Key('add-tag')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ActionChip, 'Monetise'), findsNothing);
    await tester.enterText(find.byKey(const Key('tag-text')), 'Pay off, 2027');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();
    expect(saved, ['Monetise', 'Pay off 2027']);

    await tester.tap(find.bySemanticsLabel('Remove Monetise'));
    await tester.pumpAndSettle();
    expect(saved, ['Pay off 2027']);
  });

  testWidgets("someone else's record: tags shown, not editable",
      (tester) async {
    await tester.pumpWidget(_app(
      _State({}),
      Scaffold(
        body: RecordTagsCard(
            tags: const ['Sell'], canEdit: false, onChanged: (_) async {}),
      ),
    ));
    expect(find.text('Sell'), findsOneWidget);
    expect(find.byKey(const Key('add-tag')), findsNothing);
    expect(find.byIcon(Icons.close), findsNothing);
  });

  testWidgets('Kya Hai: tag filter, and tag + person together',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _State({
      'i1': {tagsField: 'Monetise', 'Belongs to': 'Asha'},
      'p1': {tagsField: 'Monetise, Sell'},
      'b1': {tagsField: 'Renew'},
    })
      ..userId = 'u1'
      ..displayName = 'Pournima'
      ..categories = [
        _cat('insurance', 'Insurance'),
        _cat('property', 'Properties'),
        _cat('bank', 'Bank accounts'),
      ]
      ..contacts = const [
        ContactItem(
            id: 'c1',
            email: 'asha@example.com',
            name: 'Asha',
            relation: 'family',
            relationship: 'Spouse',
            status: 'active',
            userId: 'u2'),
      ]
      ..records = [
        _rec('i1', 'insurance'),
        _rec('p1', 'property'),
        _rec('b1', 'bank'),
      ];
    await tester.pumpWidget(_app(state, const Scaffold(body: CategoriesScreen())));
    await tester.pumpAndSettle();

    Future<void> choose(Key dropdown, String label) async {
      await tester.tap(find.byKey(dropdown));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await choose(const Key('kya-hai-tag'), 'Monetise');
    expect(find.text('2 categories · 2 records'), findsOneWidget);
    expect(find.text('Insurance'), findsOneWidget);
    expect(find.text('Properties'), findsOneWidget);
    expect(find.text('Bank accounts'), findsNothing);
    expect(find.text('Everything tagged "Monetise".'), findsOneWidget);

    // Both: Asha's records tagged Monetise.
    await choose(const Key('kya-hai-whose'), 'Asha (Spouse)');
    expect(find.text('1 category · 1 record'), findsOneWidget);
    expect(find.text('Insurance'), findsOneWidget);
    expect(find.text('Properties'), findsNothing);
    expect(
        find.text('Everything that belongs to Asha (Spouse), tagged '
            '"Monetise".'),
        findsOneWidget);

    // The category opens with both filters on and shows its tags.
    await tester.tap(find.text('Insurance'));
    await tester.pumpAndSettle();
    expect(find.text('Record i1'), findsOneWidget);
    // "Tags" shows the chosen tag; its menu counts each one.
    expect(find.byKey(const Key('category-tags')), findsOneWidget);
    await tester.tap(find.byKey(const Key('category-tags')));
    await tester.pumpAndSettle();
    expect(find.text('Monetise · 1'), findsOneWidget);
    await tester.tap(find.text('Monetise · 1'));
    await tester.pumpAndSettle();

    await tester.pageBack();
    await tester.pumpAndSettle();
    await choose(const Key('kya-hai-whose'), 'Everyone');
    await choose(const Key('kya-hai-tag'), 'Any tag');
    expect(find.text('3 categories · 3 records'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chosen filters show as chips; × and Clear all remove them',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _State({
      'i1': {tagsField: 'Tax', 'Belongs to': 'Rajesh Dhonde'},
      'p1': {tagsField: 'Tax'},
    })
      ..userId = 'u1'
      ..displayName = 'Pournima'
      ..categories = [
        _cat('insurance', 'Insurance'),
        _cat('property', 'Properties'),
      ]
      ..records = [_rec('i1', 'insurance'), _rec('p1', 'property')];
    await tester.pumpWidget(_app(state, const Scaffold(body: CategoriesScreen())));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('clear-all-filters')), findsNothing);

    Future<void> choose(Key dropdown, String label) async {
      await tester.tap(find.byKey(dropdown));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await choose(const Key('kya-hai-whose'), 'Rajesh Dhonde');
    await choose(const Key('kya-hai-tag'), 'Tax');
    expect(find.text('Family: Rajesh Dhonde'), findsOneWidget);
    expect(find.text('Tag: Tax'), findsOneWidget);
    expect(find.text('1 category · 1 record'), findsOneWidget);

    // × on the tag: only the person filter stays.
    await tester.tap(find.byTooltip('Remove Tag: Tax'));
    await tester.pumpAndSettle();
    expect(find.text('Tag: Tax'), findsNothing);
    expect(find.text('Family: Rajesh Dhonde'), findsOneWidget);

    await choose(const Key('kya-hai-tag'), 'Tax');
    await tester.tap(find.byKey(const Key('clear-all-filters')));
    await tester.pumpAndSettle();
    expect(find.text('Family: Rajesh Dhonde'), findsNothing);
    expect(find.text('Tag: Tax'), findsNothing);
    expect(find.text('2 categories · 2 records'), findsOneWidget);

    // The category page shows the same chips for what it opened with.
    await choose(const Key('kya-hai-tag'), 'Tax');
    await tester.tap(find.text('Insurance'));
    await tester.pumpAndSettle();
    expect(find.text('Tag: Tax'), findsOneWidget);
    await tester.tap(find.byKey(const Key('clear-all-filters')));
    await tester.pumpAndSettle();
    expect(find.text('Tag: Tax'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('category page: tapping a tag shows only those records',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _State({
      'b1': {tagsField: 'Monetise'},
      'b2': {tagsField: 'Renew'},
    })
      ..userId = 'u1'
      ..categories = [_cat('bank', 'Bank accounts')]
      ..records = [_rec('b1', 'bank'), _rec('b2', 'bank')];
    await tester.pumpWidget(_app(state, const Scaffold(body: CategoriesScreen())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bank accounts'));
    await tester.pumpAndSettle();
    expect(find.text('Record b1'), findsOneWidget);
    expect(find.text('Record b2'), findsOneWidget);

    await tester.tap(find.byKey(const Key('category-tags')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Renew · 1'));
    await tester.pumpAndSettle();
    expect(find.text('Record b1'), findsNothing);
    expect(find.text('Record b2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
