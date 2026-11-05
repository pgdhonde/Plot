import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/privacy_policy_text.dart';
import 'package:tijori/screens/privacy_policy_screen.dart';
import 'package:tijori/theme.dart';

void main() {
  test('the whole policy is there, in order', () {
    expect(privacyPolicy.first.text, 'Tijori.ai Privacy Policy');
    final headings = [
      for (final b in privacyPolicy)
        if (b.kind == 'h2') b.text,
    ];
    expect(headings.first, 'Summary');
    expect(headings, hasLength(13)); // Summary + sections 1 to 12
    expect(headings.last, '12. Changes to this policy');
    final tables = privacyPolicy.where((b) => b.kind == 'table').toList();
    expect(tables, hasLength(2));
    expect(
        tables[0].rows.first, ['Category', 'Data', 'Purpose', 'Lawful ground']);
    expect(tables[0].rows, hasLength(12)); // header + 11 kinds of data
    expect(tables[1].rows.first, ['Data', 'Retention period']);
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
    expect(find.text('Summary'), findsOneWidget);

    final last = find.text('12. Changes to this policy');
    await tester.scrollUntilVisible(last, 600);
    expect(last, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
