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
    this.stage = '',
    this.instructionId,
    this.stepOrder = 0,
    this.assigneeUserId,
    this.assigneeName = '',
    this.assigneeEmail = '',
    this.helperContactId,
    this.requires = const [],
    this.reviewed = const [],
    this.evidence = '',
    this.approvedBy,
    this.ownerUserId = '',
    this.ownerPublicKey = '',
    this.assigneePublicKey = '',
    this.mine = true,
    this.recordTitle = '',
    this.recordCategory = '',
    this.ownerName = '',
    this.evidenceWrappedDek = '',
    this.contentWrappedDek = '',
  });

  // --- Family workflow (ADR-001) ---

  /// planned | assigned | doing | waiting | evidence | review | done.
  final String stage;

  /// The record instruction this task is a step of.
  final String? instructionId;
  final int stepOrder;

  /// The family member it's assigned to (null = the owner does it).
  final String? assigneeUserId;
  final String assigneeName;
  final String assigneeEmail;

  /// A family contact who helps (lawyer, CA…).
  final String? helperContactId;

  /// Categories to review before this can be approved, and those reviewed.
  final List<String> requires;
  final List<String> reviewed;

  /// The evidence or completion note, decrypted on this device.
  final String evidence;
  final String? approvedBy;

  /// Not secret: lets this device make evidence readable by both people.
  final String ownerUserId;
  final String ownerPublicKey;
  final String assigneePublicKey;

  /// False when it's someone else's task assigned to me.
  final bool mine;
  final String recordTitle;
  final String recordCategory;
  final String ownerName;

  /// This device's wrapped keys, kept to re-wrap for an assignee.
  final String contentWrappedDek;
  final String evidenceWrappedDek;

  /// The workflow stage, falling back to the old two states.
  String get workflowStage =>
      stage.isNotEmpty ? stage : (isDone ? 'done' : 'planned');

  /// Linked categories still to review.
  List<String> get pendingReviews =>
      [for (final c in requires) if (!reviewed.contains(c)) c];

  /// Steps of an instruction, and tasks with prerequisites, need evidence
  /// and reviewed categories before approval.
  bool get gated => instructionId != null || requires.isNotEmpty;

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

/// Workflow stages, in order, with how they read in the app.
const workflowStages = [
  ('planned', 'Planned', 'Direction and task defined'),
  ('assigned', 'Assigned', 'Who will do it, and by when'),
  ('doing', 'In progress', 'Work actively being done'),
  ('evidence', 'Evidence recorded', 'Outcome or reference captured'),
  ('review', 'Family review', 'The owner checks the result and approves'),
  ('done', 'Completed', 'Approved and closed'),
];

String stageLabel(String stage) => stage == 'waiting'
    ? 'Waiting on someone'
    : workflowStages
        .firstWhere((s) => s.$1 == stage, orElse: () => workflowStages.first)
        .$2;

/// A record's instruction: what the family wants done with it (decrypted).
class RecordInstruction {
  const RecordInstruction({
    required this.id,
    required this.recordId,
    required this.instruction,
    required this.why,
    required this.precaution,
    required this.decision,
    required this.reviewOn,
    required this.readable,
  });

  final String id;
  final String recordId;
  final String instruction;
  final String why;
  final String precaution;

  /// e.g. "Recorded family direction", "Under review".
  final String decision;
  final DateTime? reviewOn;
  final bool readable;
}

const instructionDecisions = [
  'Recorded family direction',
  'Awaiting family discussion',
  'Under review',
  'Superseded',
];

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
