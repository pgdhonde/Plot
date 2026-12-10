import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/privacy_policy_text.dart';
import 'package:tijori/screens/privacy_policy_screen.dart';
import 'package:tijori/theme.dart';

void main() {
  test('the whole policy is there, in order', () {
    expect(privacyPolicy.first.text, 'Tijori.ai Privacy Policy');
    expect(privacyPolicy[1].kind, 'meta');
    expect(privacyPolicy[1].text, contains('Version 1.3'));
    final headings = [
      for (final b in privacyPolicy)
        if (b.kind == 'h2') b.text,
    ];
    expect(headings, [
      'In short',
      'Notice',
      'How we collect and use your data',
      'Sharing records with other people',
      'Partners and your Tijori ID',
      'Your choices and access',
      'Accountability and onward transfer',
      'Retention and deletion',
      'Security',
      'Recourse and enforcement',
    ]);
    expect(privacyPolicy.last.text, contains('founder@'));
    final tables = privacyPolicy.where((b) => b.kind == 'table').toList();
    expect(tables, hasLength(2));
    expect(tables[0].rows.first,
        ['Administrative Data', 'Includes', 'Why we use it', 'Basis']);
    expect(tables[0].rows, hasLength(10)); // header + 9 kinds of data
    expect(tables[1].rows.first, ['Data', 'How long we keep it']);
    expect(tables[1].rows, hasLength(9)); // header + 8 rows
  });

  testWidgets('the page shows the policy', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: TijoriTheme.build(),
      home: const PrivacyPolicyScreen(),
    ));
    expect(find.text('Tijori.ai Privacy Policy'), findsOneWidget);
    expect(find.text('In short'), findsOneWidget);

    final last = find.text('Contact us');
    await tester.scrollUntilVisible(last, 600);
    expect(last, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
