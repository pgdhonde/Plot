import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/date_fields.dart';
import '../models/activity_models.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';

IconData activityIcon(String kind) => switch (kind) {
      'Reminder' => Icons.notifications_none,
      'Alert' => Icons.error_outline,
      'Risk' => Icons.warning_amber_outlined,
      _ => Icons.task_alt,
    };

Color priorityColor(String priority) => switch (priority) {
      'High' => const Color(0xFFC5221F),
      'Low' => TijoriTheme.muted,
      _ => const Color(0xFFB26A00),
    };

/// "Overdue by 3 days", "Due today", "Due tomorrow", "Due 15 Nov".
String dueLabel(ActivityItem a, DateTime today) {
  final days = a.daysUntilDue(today);
  if (days == null) return 'No due date';
  if (a.isDone) return 'Was due ${DateFormat('d MMM').format(a.due!)}';
  if (days < -1) return 'Overdue by ${-days} days';
  if (days == -1) return 'Overdue since yesterday';
  if (days == 0) return 'Due today';
  if (days == 1) return 'Due tomorrow';
  return 'Due ${DateFormat('d MMM yyyy').format(a.due!)}';
}

/// After saving a record, offer a reminder for each future date entered
/// ("Renewal date", "Maturity date"…). Creates Reminder items in Activity,
/// which also schedules phone reminders.
Future<void> offerDateReminders(
  BuildContext context, {
  required Record record,
  required Map<String, String> fieldValues,
}) async {
  final today = DateTime.now();
  final startOfToday = DateTime(today.year, today.month, today.day);
  final dates = <String, DateTime>{
    for (final e in fieldValues.entries)
      if (isDateField(e.key))
        if (parseFieldDate(e.value) case final d?
            when !d.isBefore(startOfToday))
          e.key: d,
  };
  if (dates.isEmpty || !context.mounted) return;

  final state = context.read<AppState>();
  final name =
      record.title.isEmpty ? state.categoryName(record.category) : record.title;
  final chosen = {...dates.keys};

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: const Text('Add reminders?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Get reminded about these dates for $name:'),
            const SizedBox(height: 8),
            for (final e in dates.entries)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: chosen.contains(e.key),
                onChanged: (v) => setLocal(
                  () => v == true ? chosen.add(e.key) : chosen.remove(e.key),
                ),
                title: Text(e.key),
                subtitle: Text(formatFieldDate(e.value)),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Add'),
          ),
        ],
      ),
    ),
  );
  if (ok != true) return;

  for (final field in chosen) {
    try {
      await state.createActivity(
        recordId: record.id,
        kind: 'Reminder',
        title: '$field — $name',
        due: dates[field],
      );
    } catch (_) {
      // Skip; the user can add it from Activity.
    }
  }
}

/// One row: tick to complete, tap to edit.
class ActivityTile extends StatefulWidget {
  const ActivityTile({super.key, required this.item, this.showRecord = true});

  final ActivityItem item;
  final bool showRecord;

  @override
  State<ActivityTile> createState() => _ActivityTileState();
}

class _ActivityTileState extends State<ActivityTile> {
  bool _busy = false;

  Future<void> _toggle() async {
    setState(() => _busy = true);
    try {
      await context.read<AppState>().updateActivity(
            widget.item,
            status: widget.item.isDone ? 'Open' : 'Done',
          );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update. Try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final item = widget.item;
    final today = DateTime.now();
    final days = item.daysUntilDue(today);
    final overdue = !item.isDone && days != null && days < 0;
    final record =
        state.records.where((r) => r.id == item.recordId).firstOrNull;
    final where = record == null
        ? ''
        : ' · ${record.title.isEmpty ? state.categoryName(record.category) : record.title}';

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: _busy
          ? const SizedBox(
              width: 40,
              height: 40,
              child: Padding(
                padding: EdgeInsets.all(10),
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : Checkbox(
              value: item.isDone,
              onChanged: item.readable ? (_) => _toggle() : null,
            ),
      title: Text(
        item.title.isEmpty ? item.kind : item.title,
        style: TextStyle(
          decoration: item.isDone ? TextDecoration.lineThrough : null,
          color: item.isDone ? TijoriTheme.muted : null,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        '${item.kind}${widget.showRecord ? where : ''}\n${dueLabel(item, today)}'
        '${!item.isDone && item.remindOn != null ? ' · reminder ${DateFormat('d MMM, h:mm a').format(item.remindOn!)}' : !item.isDone && item.remindAt != null && item.due != null ? ' · reminder ${_timeLabel(item.remindAt!)}' : ''}',
        style: TextStyle(
          color: overdue ? const Color(0xFFC5221F) : TijoriTheme.muted,
          height: 1.35,
        ),
      ),
      isThreeLine: true,
      trailing: Icon(Icons.flag, size: 18, color: priorityColor(item.priority)),
      onTap: item.readable
          ? () => showActivityEditor(context, existing: item)
          : null,
    );
  }
}

/// Add (with [recordId], or a record picker when null) or edit an activity.
Future<void> showActivityEditor(
  BuildContext context, {
  ActivityItem? existing,
  String? recordId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: _ActivityEditor(existing: existing, recordId: recordId),
    ),
  );
}

class _ActivityEditor extends StatefulWidget {
  const _ActivityEditor({this.existing, this.recordId});

  final ActivityItem? existing;
  final String? recordId;

  @override
  State<_ActivityEditor> createState() => _ActivityEditorState();
}

class _ActivityEditorState extends State<_ActivityEditor> {
  final _formKey = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.existing?.title);
  late final _notes = TextEditingController(text: widget.existing?.notes);
  late String _kind = widget.existing?.kind ?? 'Task';
  late String _priority = widget.existing?.priority ?? 'Medium';
  late DateTime? _due = widget.existing?.due;

  /// An exact reminder moment for this item; null = the usual reminders.
  late DateTime? _remindOn = widget.existing?.remindOn;
  late bool _alarm = widget.existing?.alarm ?? false;
  late String? _recordId = widget.existing?.recordId ?? widget.recordId;
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _due ?? now,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 30),
    );
    if (picked != null) setState(() => _due = picked);
  }

  /// Pick an exact date, then a time, for this item's reminder.
  Future<void> _pickReminder() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final initialDay = _remindOn ?? _due ?? today;
    final day = await showDatePicker(
      context: context,
      initialDate: initialDay.isBefore(today) ? today : initialDay,
      firstDate: today,
      lastDate: DateTime(now.year + 30),
      helpText: 'Remind me on',
    );
    if (day == null || !mounted) return;
    final (h, m) = _remindOn != null
        ? (_remindOn!.hour, _remindOn!.minute)
        : await context.read<AppState>().reminders.defaultTime;
    if (!mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: h, minute: m),
      helpText: 'Remind me at',
    );
    if (time == null || !mounted) return;
    final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    if (!at.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pick a time in the future')),
      );
      return;
    }
    setState(() => _remindOn = at);
  }

  Future<void> _setAlarm(bool on) async {
    setState(() => _alarm = on);
    if (!on) return;
    final reminders = context.read<AppState>().reminders;
    final allowed = await reminders.ensureAlarmPermissions();
    if (!mounted) return;
    if (!reminders.alarmsOpenFullScreen) {
      // iOS: only notification permission matters.
      if (!allowed.exact) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          duration: Duration(seconds: 8),
          content: Text('Turn on notifications for Tijori in Settings so '
              'the alarm can ring.'),
        ));
      }
      return;
    }
    final missing = [
      if (!allowed.fullScreen)
        "'Full screen notifications' (so it opens full screen)",
      if (!allowed.exact) "'Alarms & reminders' (so it rings on the minute)",
    ];
    if (missing.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 8),
          content: Text(
            'For a proper alarm, allow ${missing.join(' and ')} for Tijori '
            'in your phone settings.',
          ),
        ),
      );
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    final state = context.read<AppState>();
    final existing = widget.existing;
    try {
      if (existing == null) {
        await state.createActivity(
          recordId: _recordId!,
          kind: _kind,
          title: _title.text,
          notes: _notes.text,
          priority: _priority,
          due: _due,
          remindOn: _remindOn,
          alarm: _alarm && _remindOn != null,
        );
      } else {
        await state.updateActivity(
          existing,
          title: _title.text,
          notes: _notes.text,
          priority: _priority,
          due: _due,
          clearDue: _due == null && existing.due != null,
          remindOn: _remindOn,
          clearRemindOn: _remindOn == null && existing.remindOn != null,
          alarm: _alarm && _remindOn != null,
        );
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save. Try again.')),
        );
      }
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this item?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await context.read<AppState>().deleteActivity(widget.existing!);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final editing = widget.existing != null;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                editing ? 'Edit ${_kind.toLowerCase()}' : 'Add to Activity',
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 14),
              if (!editing) ...[
                SegmentedButton<String>(
                  segments: [
                    for (final k in activityKinds)
                      ButtonSegment(value: k, label: Text(k)),
                  ],
                  selected: {_kind},
                  onSelectionChanged: (v) => setState(() => _kind = v.first),
                  showSelectedIcon: false,
                ),
                const SizedBox(height: 14),
              ],
              if (widget.recordId == null && !editing) ...[
                DropdownButtonFormField<String>(
                  initialValue: _recordId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'For which record?',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final r in state.records)
                      DropdownMenuItem(
                        value: r.id,
                        child: Text(
                          '${r.title.isEmpty ? state.categoryName(r.category) : r.title}'
                          ' · ${state.categoryName(r.category)}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() => _recordId = v),
                  validator: (v) => v == null ? 'Choose a record' : null,
                ),
                const SizedBox(height: 14),
              ],
              TextFormField(
                controller: _title,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'What needs doing?',
                  hintText: 'e.g. Renew home insurance',
                  border: OutlineInputBorder(),
                ),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? 'Add a short title' : null,
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _notes,
                minLines: 2,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickDate,
                      icon: const Icon(Icons.event_outlined),
                      label: Text(
                        _due == null
                            ? 'Add due date'
                            : DateFormat('d MMM yyyy').format(_due!),
                      ),
                    ),
                  ),
                  if (_due != null)
                    IconButton(
                      tooltip: 'Remove date',
                      onPressed: () => setState(() => _due = null),
                      icon: const Icon(Icons.close),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickReminder,
                      icon: const Icon(Icons.alarm),
                      label: Text(
                        _remindOn != null
                            ? 'Remind me ${DateFormat('d MMM, h:mm a').format(_remindOn!)}'
                            : _due != null
                                ? 'Remind me: usual reminders'
                                : 'Set a reminder',
                      ),
                    ),
                  ),
                  if (_remindOn != null)
                    IconButton(
                      tooltip: 'Use the usual reminders',
                      onPressed: () => setState(() => _remindOn = null),
                      icon: const Icon(Icons.close),
                    ),
                ],
              ),
              if (_remindOn != null &&
                  context.read<AppState>().reminders.isSupported)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _alarm,
                  onChanged: _setAlarm,
                  secondary: const Icon(Icons.alarm_on),
                  title: const Text('Ring like an alarm'),
                  subtitle: Text(
                    context.read<AppState>().reminders.alarmsOpenFullScreen
                        ? 'Rings until you dismiss or snooze it, full screen '
                            '— even when the phone is locked.'
                        : 'Rings with an alarm sound and Snooze / Dismiss '
                            'buttons — even when the phone is locked.',
                  ),
                ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Text('Priority'),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SegmentedButton<String>(
                      segments: [
                        for (final p in activityPriorities)
                          ButtonSegment(value: p, label: Text(p)),
                      ],
                      selected: {_priority},
                      onSelectionChanged: (v) =>
                          setState(() => _priority = v.first),
                      showSelectedIcon: false,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Text(
                'Title and notes are encrypted on this phone.',
                style: TextStyle(fontSize: 12, color: TijoriTheme.muted),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  if (editing)
                    TextButton.icon(
                      onPressed: _saving ? null : _delete,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Delete'),
                    ),
                  const Spacer(),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? 'Saving…' : 'Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Tasks & reminders" on a record's page.
class RecordActivitiesSection extends StatelessWidget {
  const RecordActivitiesSection({super.key, required this.record});

  final Record record;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final today = DateTime.now();
    final items = state.activities
        .where((a) => a.recordId == record.id)
        .toList()
      ..sort((a, b) => _compare(a, b, today));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Tasks & reminders',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
            TextButton.icon(
              onPressed: () => showActivityEditor(context, recordId: record.id),
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ],
        ),
        if (items.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Add what needs doing for this record — renewals, payments, '
                'documents to collect — and when.',
                style: TextStyle(color: TijoriTheme.muted),
              ),
            ),
          )
        else
          Card(
            child: Column(
              children: [
                for (final item in items)
                  ActivityTile(item: item, showRecord: false),
              ],
            ),
          ),
      ],
    );
  }
}

/// Open items first by urgency: overdue, then soonest due, then undated.
int _compare(ActivityItem a, ActivityItem b, DateTime today) {
  final ba = bucketOf(a, today).index;
  final bb = bucketOf(b, today).index;
  if (ba != bb) return ba.compareTo(bb);
  final da = a.due, db = b.due;
  if (da != null && db != null && da != db) return da.compareTo(db);
  return activityPriorities
      .indexOf(b.priority)
      .compareTo(activityPriorities.indexOf(a.priority));
}

List<ActivityItem> sortActivities(List<ActivityItem> items, DateTime today) =>
    [...items]..sort((a, b) => _compare(a, b, today));

/// Home-page summary: overdue / this week / open, tap to open Activity.
class ActivitySummaryCard extends StatelessWidget {
  const ActivitySummaryCard({super.key, required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final today = DateTime.now();
    var overdue = 0, week = 0, open = 0;
    for (final a in state.activities) {
      if (a.isDone) continue;
      open++;
      switch (bucketOf(a, today)) {
        case ActivityBucket.overdue:
          overdue++;
        case ActivityBucket.thisWeek:
          week++;
        default:
          break;
      }
    }

    Widget stat(String label, int n, Color color) => Expanded(
          child: Column(
            children: [
              Text(
                '$n',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: n == 0 ? TijoriTheme.muted : color,
                ),
              ),
              Text(label, style: const TextStyle(fontSize: 12)),
            ],
          ),
        );

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Expanded(
                    child: Text(
                      'Activity',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                  Icon(Icons.chevron_right),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  stat('Overdue', overdue, const Color(0xFFC5221F)),
                  stat('Due this week', week, const Color(0xFFB26A00)),
                  stat('Open', open, TijoriTheme.accent),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "18:30" -> "6:30 PM".
String _timeLabel(String hhmm) {
  final (h, m) = parseHourMinute(hhmm) ?? (9, 0);
  return DateFormat('h:mm a').format(DateTime(2000, 1, 1, h, m));
}
