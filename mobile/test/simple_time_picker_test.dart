import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/widgets/simple_time_picker.dart';

void main() {
  test('friendly 12-hour times', () {
    expect(friendlyTime(const TimeOfDay(hour: 0, minute: 5)), '12:05 AM');
    expect(friendlyTime(const TimeOfDay(hour: 9, minute: 0)), '9:00 AM');
    expect(friendlyTime(const TimeOfDay(hour: 12, minute: 30)), '12:30 PM');
    expect(friendlyTime(const TimeOfDay(hour: 21, minute: 0)), '9:00 PM');
  });

  Future<TimeOfDay?> Function() open(WidgetTester tester, TimeOfDay initial) {
    TimeOfDay? result;
    var done = false;
    return () async {
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showSimpleTimePicker(
                  context: context, initialTime: initial, title: 'Remind me at');
              done = true;
            },
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return done ? result : null;
    };
  }

  testWidgets('no clock dial; a quick choice picks the time', (tester) async {
    TimeOfDay? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showSimpleTimePicker(
              context: context,
              initialTime: const TimeOfDay(hour: 9, minute: 0),
              title: 'Remind me at'),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Remind me at'), findsOneWidget);
    expect(find.byType(TimePickerDialog), findsNothing);
    expect(find.text('Reminder at 9:00 AM'), findsOneWidget);
    await tester.tap(find.text('Evening · 6:00 PM'));
    await tester.pumpAndSettle();
    expect(find.text('Reminder at 6:00 PM'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(result, const TimeOfDay(hour: 18, minute: 0));
  });

  testWidgets('dropdowns pick any time', (tester) async {
    TimeOfDay? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await showSimpleTimePicker(
              context: context,
              initialTime: const TimeOfDay(hour: 9, minute: 0),
              title: 'Remind me at'),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('hour')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('7').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('minute')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('30').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ampm')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PM').last);
    await tester.pumpAndSettle();
    expect(find.text('Reminder at 7:30 PM'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(result, const TimeOfDay(hour: 19, minute: 30));
  });

  testWidgets('cancel keeps nothing', (tester) async {
    final run = open(tester, const TimeOfDay(hour: 9, minute: 0));
    await run();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Remind me at'), findsNothing);
  });
}
