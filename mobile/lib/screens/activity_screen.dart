import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/activity_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/activity_widgets.dart';

/// Activity tab: every task, reminder, alert and risk across the family,
/// grouped by urgency.
class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key});

  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  String? _kind; // null = all
  bool _showDone = false;

  static const _titles = {
    ActivityBucket.overdue: 'Overdue',
    ActivityBucket.thisWeek: 'Due in the next 7 days',
    ActivityBucket.later: 'Later',
    ActivityBucket.noDate: 'No due date',
    ActivityBucket.done: 'Done',
  };

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final today = DateTime.now();
    final items = sortActivities(
      state.activities.where((a) => _kind == null || a.kind == _kind).toList(),
      today,
    );
    final groups = <ActivityBucket, List<ActivityItem>>{};
    for (final a in items) {
      groups.putIfAbsent(bucketOf(a, today), () => []).add(a);
    }
    final doneCount = groups[ActivityBucket.done]?.length ?? 0;

    return Scaffold(
      floatingActionButton: state.records.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => showActivityEditor(context),
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
      body: RefreshIndicator(
        onRefresh: () => state.loadActivities(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: [
            const Text(
              'Activity',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                color: TijoriTheme.brand,
              ),
            ),
            const Text(
              'Tasks, reminders, alerts and risks across your family.',
              style: TextStyle(color: TijoriTheme.muted),
            ),
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final k in [null, ...activityKinds])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(k == null ? 'All' : '${k}s'),
                        selected: _kind == k,
                        onSelected: (_) => setState(() => _kind = k),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (state.records.isEmpty)
              const _Empty(
                'Add a record first (in My records), then add what needs '
                'doing for it here.',
              )
            else if (items.where((a) => !a.isDone).isEmpty)
              const _Empty(
                'Nothing open. Tap Add for renewals, payments or documents '
                'to collect — with a due date, they show up here in order.',
              ),
            for (final bucket in ActivityBucket.values)
              if (bucket != ActivityBucket.done &&
                  (groups[bucket]?.isNotEmpty ?? false)) ...[
                _Header(_titles[bucket]!, groups[bucket]!.length,
                    bucket == ActivityBucket.overdue),
                Card(
                  child: Column(
                    children: [
                      for (final a in groups[bucket]!) ActivityTile(item: a),
                    ],
                  ),
                ),
              ],
            if (doneCount > 0) ...[
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => setState(() => _showDone = !_showDone),
                icon: Icon(_showDone ? Icons.expand_less : Icons.expand_more),
                label: Text('${_showDone ? 'Hide' : 'Show'} done ($doneCount)'),
              ),
              if (_showDone)
                Card(
                  child: Column(
                    children: [
                      for (final a in groups[ActivityBucket.done]!)
                        ActivityTile(item: a),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.title, this.count, this.urgent);

  final String title;
  final int count;
  final bool urgent;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 6, left: 4),
      child: Text(
        '$title · $count',
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: urgent ? const Color(0xFFC5221F) : null,
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Text(message, style: const TextStyle(color: TijoriTheme.muted)),
      ),
    );
  }
}
