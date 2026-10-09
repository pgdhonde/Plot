import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/theme.dart';

/// Regression: the app theme once gave FilledButton an infinite minimum
/// width, which crashed every button placed in a Row.
void main() {
  testWidgets('FilledButton in a Row lays out with the app theme',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: TijoriTheme.build(),
      home: Scaffold(
        body: Row(
          children: [
            TextButton(onPressed: () {}, child: const Text('Delete')),
            const Spacer(),
            FilledButton(onPressed: () {}, child: const Text('Save')),
          ],
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('Save'), findsOneWidget);
  });
}
