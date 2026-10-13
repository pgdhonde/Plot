import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tijori/core/api_client.dart';
import 'package:tijori/core/crypto_service.dart';
import 'package:tijori/core/family_plan.dart';
import 'package:tijori/core/secure_store.dart';
import 'package:tijori/models/models.dart';
import 'package:tijori/screens/onboarding_screen.dart';
import 'package:tijori/state/app_state.dart';
import 'package:tijori/theme.dart';

Record _rec(String category, {String subtype = ''}) => Record(
      id: category,
      familyId: 'f1',
      category: category,
      subtype: subtype,
      title: '',
      ownerUserId: 'u1',
      fields: const [],
    );

void main() {
  group('FamilyPlan', () {
    test('answers turn into a checklist for each person', () {
      final plan = FamilyPlan(
        members: {'parents', 'children'},
        assets: {'home', 'health'},
      );
      final ids = [for (final i in plan.items) i.id];
      expect(ids, containsAll([
        'emergency', 'home', 'health',
        'parents_health_insurance', 'parents_doctor', 'parents_bank',
        'children_health', 'children_savings', 'guardian',
      ]));
      expect(ids, isNot(contains('loans')));

      final parents =
          plan.items.firstWhere((i) => i.id == 'parents_health_insurance');
      expect(parents.title, "Parents' health insurance");
      expect(parents.group, 'For your parents');
      expect(parents.belongsTo, 'Parents');
      expect(parents.subtype, 'Health');
    });

    test('progress counts records you have, skips and saved items', () {
      final plan = FamilyPlan(members: {'parents'}, assets: {'home', 'health'});
      final records = [_rec('property'), _rec('insurance', subtype: 'Life')];

      // Home is done by an existing property; Life cover isn't Health.
      expect(plan.isDone(plan.items.firstWhere((i) => i.id == 'home'), records),
          isTrue);
      expect(
          plan.isDone(plan.items.firstWhere((i) => i.id == 'health'), records),
          isFalse);
      // Someone else's things only count once saved from the plan.
      final parents =
          plan.items.firstWhere((i) => i.id == 'parents_health_insurance');
      expect(plan.isDone(parents, [_rec('insurance', subtype: 'Health')]),
          isFalse);

      final total = plan.items.length;
      expect(plan.progress(records), (1, total));
      plan.completed.add('parents_health_insurance');
      plan.skipped.add('emergency');
      expect(plan.progress(records), (2, total - 1));
      expect(plan.remaining(records).map((i) => i.id),
          isNot(contains('emergency')));
    });

    test('saves and restores, tolerating bad data', () {
      final plan = FamilyPlan(
        members: {'spouse'},
        assets: {'bank'},
        completed: {'bank'},
        skipped: {'emergency'},
        answered: true,
      );
      final back = FamilyPlan.decode(plan.encode());
      expect(back.members, {'spouse'});
      expect(back.assets, {'bank'});
      expect(back.completed, {'bank'});
      expect(back.skipped, {'emergency'});
      expect(back.answered, isTrue);
      expect(FamilyPlan.decode('not json').answered, isFalse);
      expect(FamilyPlan.decode(null).items.single.id, 'emergency');
    });
  });

  testWidgets('setup asks who and what, then shows the plan', (tester) async {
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
        home: const OnboardingScreen(),
      ),
    ));

    expect(find.text("Let's set up your family's Tijori"), findsOneWidget);
    await tester.ensureVisible(find.text("Let's start · 1 minute"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Let's start · 1 minute"));
    await tester.pumpAndSettle();

    expect(find.text("Who's in your family?"), findsOneWidget);
    await tester.tap(find.text('Parents'));
    await tester.pump();
    await tester.tap(find.text('Continue · 1 selected'));
    await tester.pumpAndSettle();

    expect(find.text('What does your family have?'), findsOneWidget);
    await tester.tap(find.text('Health insurance'));
    await tester.pump();
    await tester.tap(find.text('Continue · 1 selected'));
    await tester.pumpAndSettle();

    // emergency, health, and three for parents
    expect(find.text('Your plan is ready: 5 things to add'), findsOneWidget);
    await tester.tap(find.text('See my plan'));
    await tester.pumpAndSettle();

    expect(state.plan.answered, isTrue);
    expect(state.plan.members, {'parents'});
    expect(find.text('Your family plan'), findsWidgets);
    expect(find.text("Parents' health insurance"), findsOneWidget);
    expect(find.text('For your parents'), findsOneWidget);
  });
}
