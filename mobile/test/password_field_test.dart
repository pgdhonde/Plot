import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/widgets/password_field.dart';

void main() {
  testWidgets('the eye shows and hides the password; it starts hidden',
      (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: PasswordField(controller: controller)),
    ));
    bool hidden() =>
        tester.widget<EditableText>(find.byType(EditableText)).obscureText;

    await tester.enterText(find.byType(TextField), 'secret-pass-1');
    expect(hidden(), isTrue);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(hidden(), isFalse);
    expect(find.text('secret-pass-1'), findsOneWidget);
    // No suggestions or autocorrect for a password, shown or not.
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.enableSuggestions, isFalse);
    expect(field.autocorrect, isFalse);
    await tester.tap(find.byTooltip('Hide password'));
    await tester.pump();
    expect(hidden(), isTrue);
  });

  testWidgets('custom label', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PasswordField(controller: controller, label: 'Your password'),
      ),
    ));
    expect(find.text('Your password'), findsOneWidget);
  });
}
