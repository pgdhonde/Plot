/// A task, reminder, alert or risk on a record. [title] and [notes] are
/// decrypted on this device; the server only knows kind, priority, due date
/// and status.
class ActivityItem {
  const ActivityItem({
    required this.id,
    required this.recordId,
    required this.kind,
    required this.priority,
    required this.due,
    required this.status,
    required this.title,
    required this.notes,
    required this.readable,
    this.remindAt,
    this.remindOn,
    this.alarm = false,
  });

  final String id;
  final String recordId;
  final String kind;
  final String priority;
  final DateTime? due;
  final String status;
  final String title;
  final String notes;

  /// False when this device has no key for it (added by another member).
  final bool readable;

  /// Time of day for this item's reminders ("18:30"), or null for the
  /// user's default. Stored inside the encrypted details.
  final String? remindAt;

  /// An exact moment chosen for this item's reminder (e.g. 8 Oct, 7 PM).
  /// When set, it replaces the usual due-date reminders. Stored inside the
  /// encrypted details.
  final DateTime? remindOn;

  /// Ring like an alarm at [remindOn] (full screen, until dismissed).
  final bool alarm;

  bool get isDone => status == 'Done';

  /// Days from [today] to the due date (negative = overdue).
  int? daysUntilDue(DateTime today) {
    final d = due;
    if (d == null) return null;
    final start = DateTime(today.year, today.month, today.day);
    return DateTime(d.year, d.month, d.day).difference(start).inDays;
  }
}

const activityKinds = ['Task', 'Reminder', 'Alert', 'Risk'];
const activityPriorities = ['Low', 'Medium', 'High'];

/// Groups shown on the Activity tab, in order.
enum ActivityBucket { overdue, thisWeek, later, noDate, done }

ActivityBucket bucketOf(ActivityItem a, DateTime today) {
  if (a.isDone) return ActivityBucket.done;
  final days = a.daysUntilDue(today);
  if (days == null) return ActivityBucket.noDate;
  if (days < 0) return ActivityBucket.overdue;
  if (days <= 7) return ActivityBucket.thisWeek;
  return ActivityBucket.later;
}

/// "18:30" -> (18, 30); null for anything else.
(int, int)? parseHourMinute(String? value) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(value ?? '');
  if (m == null) return null;
  final h = int.parse(m[1]!), min = int.parse(m[2]!);
  return h < 24 && min < 60 ? (h, min) : null;
}

String formatHourMinute(int hour, int minute) =>
    '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
