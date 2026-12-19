import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/widgets/otp_boxes.dart';

void main() {
  Future<TextEditingController> pump(WidgetTester tester,
      {ValueChanged<String>? onChanged, GlobalKey<FormState>? form}) async {
    final c = TextEditingController();
    addTearDown(c.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Form(
            key: form,
            child: OtpBoxes(
              controller: c,
              label: 'Code from your email',
              onChanged: onChanged,
              validator: (v) => (v ?? '').length == 6 ? null : 'Enter all 6',
            ),
          ),
        ),
      ),
    ));
    return c;
  }

  Finder field() => find.byType(TextField);

  testWidgets('six boxes, one digit in each', (tester) async {
    await pump(tester);
    expect(find.text('Code from your email'), findsOneWidget);
    await tester.enterText(field(), '482');
    await tester.pump();
    expect(find.text('4'), findsOneWidget);
    expect(find.text('8'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pasted code fills all six; letters and extras are dropped',
      (tester) async {
    final changes = <String>[];
    final c = await pump(tester, onChanged: changes.add);
    await tester.enterText(field(), '12a3456789');
    await tester.pump();
    expect(c.text, '123456');
    expect(changes.last, '123456');
    for (final d in ['1', '2', '3', '4', '5', '6']) {
      expect(find.text(d), findsOneWidget);
    }
  });

  testWidgets('the form checks it and shows the error', (tester) async {
    final form = GlobalKey<FormState>();
    await pump(tester, form: form);
    await tester.enterText(field(), '12');
    expect(form.currentState!.validate(), isFalse);
    await tester.pump();
    expect(find.text('Enter all 6'), findsOneWidget);
    await tester.enterText(field(), '123456');
    expect(form.currentState!.validate(), isTrue);
  });
}
