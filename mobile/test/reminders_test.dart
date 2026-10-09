import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/core/date_fields.dart';
import 'package:tijori/core/reminder_service.dart';
import 'package:tijori/models/activity_models.dart';

ActivityItem _item(
        {DateTime? due,
        String status = 'Open',
        String? remindAt,
        DateTime? remindOn}) =>
    ActivityItem(
      id: 'a',
      recordId: 'r',
      kind: 'Reminder',
      priority: 'Medium',
      due: due,
      status: status,
      title: 'Renewal date — Home insurance',
      notes: '',
      readable: true,
      remindAt: remindAt,
      remindOn: remindOn,
    );

void main() {
  group('date fields', () {
    test('detects single-date fields across categories', () {
      for (final f in [
        'Renewal date',
        'Maturity date',
        'Valid until',
        'Registration expiry',
        'Service due',
        'Next appointment',
        'Next vaccination',
        'Date of birth',
        'Last reviewed',
      ]) {
        expect(isDateField(f), isTrue, reason: f);
      }
      for (final f in [
        'Date / period',
        'Date / occasion',
        'Insurer',
        'Due amount'
      ]) {
        expect(isDateField(f), isFalse, reason: f);
      }
    });

    test('formats and parses dates in the formats people use', () {
      expect(formatFieldDate(DateTime(2026, 11, 5)), '5 Nov 2026');
      expect(parseFieldDate('5 Nov 2026'), DateTime(2026, 11, 5));
      expect(parseFieldDate('05/11/2026'), DateTime(2026, 11, 5));
      expect(parseFieldDate('2026-11-05'), DateTime(2026, 11, 5));
      expect(parseFieldDate('31/02/2026'), isNull);
      expect(parseFieldDate('soon'), isNull);
    });
  });

  group('phone reminders', () {
    final now = DateTime(2026, 10, 7, 15, 0);

    test('9 AM the day before and on the day', () {
      final plan = planReminders(_item(due: DateTime(2026, 10, 20)), now);
      expect(plan.map((r) => r.at), [
        DateTime(2026, 10, 19, 9),
        DateTime(2026, 10, 20, 9),
      ]);
      expect(plan.first.dayBefore, isTrue);
    });

    test('times already passed are skipped', () {
      // Due tomorrow: the day-before reminder (today 9 AM) has passed.
      final plan = planReminders(_item(due: DateTime(2026, 10, 8)), now);
      expect(plan.map((r) => r.at), [DateTime(2026, 10, 8, 9)]);
    });

    test('done, undated and overdue items get none', () {
      expect(
          planReminders(
              _item(due: DateTime(2026, 10, 20), status: 'Done'), now),
          isEmpty);
      expect(planReminders(_item(), now), isEmpty);
      expect(planReminders(_item(due: DateTime(2026, 10, 1)), now), isEmpty);
    });
  });

  group('chosen reminder times', () {
    final now = DateTime(2026, 10, 7, 15, 0);
    final due = DateTime(2026, 10, 20);

    test('default time and "how early" come from settings', () {
      final plan =
          planReminders(_item(due: due), now, hour: 8, minute: 30, leadDays: 3);
      expect(plan.map((r) => r.at), [
        DateTime(2026, 10, 17, 8, 30),
        DateTime(2026, 10, 20, 8, 30),
      ]);
      expect(plan.map((r) => r.dueLabel), ['Due in 3 days', 'Due today']);
    });

    test('"on the due date only" gives a single reminder', () {
      final plan = planReminders(_item(due: due), now, leadDays: 0);
      expect(plan.map((r) => r.at), [DateTime(2026, 10, 20, 9)]);
    });

    test("an item's own time overrides the default", () {
      final plan = planReminders(_item(due: due, remindAt: '18:45'), now,
          hour: 8, minute: 30, leadDays: 1);
      expect(plan.map((r) => r.at), [
        DateTime(2026, 10, 19, 18, 45),
        DateTime(2026, 10, 20, 18, 45),
      ]);
    });

    test('a week before crosses into the previous month correctly', () {
      final plan =
          planReminders(_item(due: DateTime(2026, 11, 3)), now, leadDays: 7);
      expect(plan.first.at, DateTime(2026, 10, 27, 9));
    });

    test('times are parsed strictly', () {
      expect(parseHourMinute('07:05'), (7, 5));
      expect(parseHourMinute('24:00'), isNull);
      expect(parseHourMinute('9am'), isNull);
      expect(formatHourMinute(7, 5), '07:05');
    });
  });

  group('exact reminder date and time', () {
    final now = DateTime(2026, 10, 7, 15, 0);

    test('one reminder at exactly the chosen moment, replacing the usual ones',
        () {
      final plan = planReminders(
        _item(due: DateTime(2026, 10, 20), remindOn: DateTime(2026, 10, 8, 19)),
        now,
        leadDays: 3,
      );
      expect(plan.map((r) => r.at), [DateTime(2026, 10, 8, 19)]);
      expect(plan.single.isCustom, isTrue);
      expect(plan.single.dueLabel, 'Reminder');
    });

    test('works without a due date', () {
      final plan =
          planReminders(_item(remindOn: DateTime(2026, 10, 8, 19)), now);
      expect(plan.map((r) => r.at), [DateTime(2026, 10, 8, 19)]);
    });

    test('a moment already passed, or a done item, schedules nothing', () {
      expect(planReminders(_item(remindOn: DateTime(2026, 10, 7, 9)), now),
          isEmpty);
      expect(
          planReminders(
              _item(remindOn: DateTime(2026, 10, 8, 19), status: 'Done'), now),
          isEmpty);
    });
  });
}
