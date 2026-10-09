import 'package:flutter_test/flutter_test.dart';
import 'package:tijori/models/activity_models.dart';
import 'package:tijori/widgets/activity_widgets.dart';

ActivityItem _item(String id,
        {DateTime? due, String status = 'Open', String priority = 'Medium'}) =>
    ActivityItem(
      id: id,
      recordId: 'r',
      kind: 'Task',
      priority: priority,
      due: due,
      status: status,
      title: id,
      notes: '',
      readable: true,
    );

void main() {
  final today = DateTime(2026, 10, 7, 15, 30);

  test('groups by urgency using calendar days, not hours', () {
    expect(bucketOf(_item('a', due: DateTime(2026, 10, 6)), today),
        ActivityBucket.overdue);
    expect(bucketOf(_item('b', due: DateTime(2026, 10, 7)), today),
        ActivityBucket.thisWeek);
    expect(bucketOf(_item('c', due: DateTime(2026, 10, 14)), today),
        ActivityBucket.thisWeek);
    expect(bucketOf(_item('d', due: DateTime(2026, 10, 15)), today),
        ActivityBucket.later);
    expect(bucketOf(_item('e'), today), ActivityBucket.noDate);
    expect(
        bucketOf(_item('f', due: DateTime(2026, 1, 1), status: 'Done'), today),
        ActivityBucket.done);
  });

  test('sorts overdue first, then soonest, then higher priority', () {
    final sorted = sortActivities([
      _item('later', due: DateTime(2026, 12, 1)),
      _item('undated-low', priority: 'Low'),
      _item('undated-high', priority: 'High'),
      _item('soon', due: DateTime(2026, 10, 9)),
      _item('overdue', due: DateTime(2026, 9, 30)),
    ], today);
    expect(sorted.map((a) => a.id),
        ['overdue', 'soon', 'later', 'undated-high', 'undated-low']);
  });

  test('due labels read naturally', () {
    expect(
        dueLabel(_item('a', due: DateTime(2026, 10, 7)), today), 'Due today');
    expect(dueLabel(_item('a', due: DateTime(2026, 10, 8)), today),
        'Due tomorrow');
    expect(dueLabel(_item('a', due: DateTime(2026, 10, 6)), today),
        'Overdue since yesterday');
    expect(dueLabel(_item('a', due: DateTime(2026, 10, 2)), today),
        'Overdue by 5 days');
    expect(dueLabel(_item('a'), today), 'No due date');
  });
}
