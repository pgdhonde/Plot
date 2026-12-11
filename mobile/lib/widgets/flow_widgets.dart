import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/record_title.dart';
import '../models/flow_models.dart';
import '../models/models.dart';
import '../screens/flow_run_screen.dart';
import '../state/app_state.dart';
import '../theme.dart';

String recordLabel(AppState state, Record record) =>
    recordTitle(record, categoryName: state.categoryName(record.category));

void openFlowRun(BuildContext context, FlowRunItem run) {
  Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => FlowRunScreen(runId: run.id)),
  );
}

/// Pick a plan for [record] (or a record first, when null) and start it.
Future<void> startGuidedPlan(BuildContext context, {Record? record}) async {
  final state = context.read<AppState>();
  var target = record;
  if (target == null) {
    target = await showModalBottomSheet<Record>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        builder: (ctx, scroll) => ListView(
          controller: scroll,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'Which record is this plan for?',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
            for (final r in state.records)
              ListTile(
                title: Text(recordLabel(state, r)),
                subtitle: Text(state.categoryName(r.category)),
                onTap: () => Navigator.pop(ctx, r),
              ),
          ],
        ),
      ),
    );
    if (target == null || !context.mounted) return;
  }

  List<FlowBlueprint> plans;
  try {
    plans = await state.flowBlueprints(target.category);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not load plans. Try again.')),
      );
    }
    return;
  }
  if (!context.mounted) return;

  final chosen = await showModalBottomSheet<FlowBlueprint>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      builder: (ctx, scroll) => ListView(
        controller: scroll,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              'Plans for ${recordLabel(state, target!)}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          for (final p in plans)
            ListTile(
              leading: Icon(
                p.id == 'emergency'
                    ? Icons.emergency_outlined
                    : Icons.route_outlined,
              ),
              title: Text(p.title),
              subtitle: Text(p.description),
              onTap: () => Navigator.pop(ctx, p),
            ),
        ],
      ),
    ),
  );
  if (chosen == null || !context.mounted) return;

  try {
    final run = await state.startFlow(target.id, chosen.id);
    if (context.mounted) openFlowRun(context, run);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not start the plan. Try again.')),
      );
    }
  }
}

/// A plan in a list: title, record, progress and the next step.
class FlowRunTile extends StatelessWidget {
  const FlowRunTile({super.key, required this.run, this.showRecord = true});

  final FlowRunItem run;
  final bool showRecord;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final record = state.records.where((r) => r.id == run.recordId).firstOrNull;
    final next = run.currentStep;
    final status = run.finished
        ? 'Completed'
        : next != null && next >= flowAuthorityGateStep && !run.authority
            ? 'Waiting: record who can act'
            : 'Next: step ${(next ?? 0) + 1} of ${run.steps.length}';

    return ListTile(
      onTap: () => openFlowRun(context, run),
      leading: CircleAvatar(
        backgroundColor:
            run.finished ? const Color(0xFFEAF6EC) : const Color(0xFFEEF4FD),
        child: Icon(
          run.finished
              ? Icons.check
              : run.variant == 'emergency'
                  ? Icons.emergency_outlined
                  : Icons.route_outlined,
          color: run.finished ? const Color(0xFF1E8E3E) : TijoriTheme.accent,
        ),
      ),
      title: Text(
        showRecord && record != null
            ? '${run.title} · ${recordLabel(state, record)}'
            : run.title,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: run.completed / run.steps.length,
              minHeight: 6,
              backgroundColor: const Color(0xFFEDF1F4),
            ),
          ),
          const SizedBox(height: 4),
          Text(status, style: const TextStyle(fontSize: 12)),
        ],
      ),
      trailing: const Icon(Icons.chevron_right),
    );
  }
}

/// "Guided plans" on a record's page.
class RecordPlansSection extends StatelessWidget {
  const RecordPlansSection({super.key, required this.record});

  final Record record;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final runs = state.flowRuns.where((r) => r.recordId == record.id).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Guided plans',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
            TextButton.icon(
              onPressed: () => startGuidedPlan(context, record: record),
              icon: const Icon(Icons.add),
              label: const Text('Start'),
            ),
          ],
        ),
        if (runs.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Step-by-step plans for selling, renting, claiming or what to '
                'do if something happens — progress is saved here.',
                style: TextStyle(color: TijoriTheme.muted),
              ),
            ),
          )
        else
          Card(
            child: Column(
              children: [
                for (final run in runs)
                  FlowRunTile(run: run, showRecord: false),
              ],
            ),
          ),
      ],
    );
  }
}
