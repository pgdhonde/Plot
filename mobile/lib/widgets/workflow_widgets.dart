/// The family workflow (ADR-001): a record's instruction (Level 01), its
/// steps (Level 02), and the sheet that moves one task through
/// Planned → Assigned → In progress → Evidence → Family review → Completed.
library;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../models/activity_models.dart';
import '../models/contact_models.dart';
import '../models/models.dart';
import '../screens/record_detail_screen.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'activity_widgets.dart';
import 'tijori_ui.dart';

String _errorText(Object e) => e is ApiException
    ? (e.statusCode == 429 ? 'Too many tries. Please wait a while.' : e.message)
    : 'Something went wrong. Try again.';

void _toast(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

PillTone stageTone(ActivityItem a) {
  final s = a.workflowStage;
  if (s == 'done') return PillTone.done;
  if (s == 'review') return PillTone.review;
  if (s == 'waiting' || a.pendingReviews.isNotEmpty) return PillTone.blocked;
  if (s == 'planned') return PillTone.neutral;
  return PillTone.accent;
}

// =============================================================================
// Task workflow sheet
// =============================================================================

/// Opens one task's workflow. Works for my tasks and for tasks assigned to
/// me on someone else's record.
Future<void> showTaskWorkflow(BuildContext context, ActivityItem item) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.86,
      maxChildSize: 0.95,
      minChildSize: 0.5,
      builder: (ctx, scroll) =>
          _WorkflowSheet(id: item.id, mine: item.mine, scroll: scroll),
    ),
  );
}

class _WorkflowSheet extends StatefulWidget {
  const _WorkflowSheet({required this.id, required this.mine, required this.scroll});

  final String id;
  final bool mine;
  final ScrollController scroll;

  @override
  State<_WorkflowSheet> createState() => _WorkflowSheetState();
}

class _WorkflowSheetState extends State<_WorkflowSheet> {
  int _tab = 0;
  bool _busy = false;
  late final TextEditingController _evidence = TextEditingController();
  bool _evidenceLoaded = false;

  @override
  void dispose() {
    _evidence.dispose();
    super.dispose();
  }

  ActivityItem? _item(AppState state) => (widget.mine
          ? state.activities
          : state.assignedToMe)
      .where((a) => a.id == widget.id)
      .firstOrNull;

  Future<void> _run(Future<void> Function() action, [String? done]) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted && done != null) _toast(context, done);
    } catch (e) {
      if (mounted) _toast(context, _errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final a = _item(state);
    if (a == null) {
      return const Center(child: Text('This task is no longer here.'));
    }
    if (!_evidenceLoaded) {
      _evidence.text = a.evidence;
      _evidenceLoaded = true;
    }
    final record = state.records.where((r) => r.id == a.recordId).firstOrNull;
    final categoryId = record?.category ?? a.recordCategory;
    final recordName = record == null
        ? (a.recordTitle.isEmpty ? state.categoryName(categoryId) : a.recordTitle)
        : (record.title.isNotEmpty ? record.title : state.categoryName(categoryId));

    return ListView(
      controller: widget.scroll,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      children: [
        Overline('A family action · ${state.categoryName(categoryId)}'),
        const SizedBox(height: 6),
        Text(
          a.readable && a.title.isNotEmpty ? a.title : a.kind,
          style: const TextStyle(
              fontSize: 23, fontWeight: FontWeight.w800, letterSpacing: -0.7),
        ),
        const SizedBox(height: 6),
        Text(
          [
            recordName,
            if (a.due != null) 'Due ${DateFormat('d MMM yyyy').format(a.due!)}',
            if (!a.mine && a.ownerName.isNotEmpty) 'From ${a.ownerName}',
            if (a.mine && a.assigneeName.isNotEmpty) 'With ${a.assigneeName}',
          ].join(' · '),
          style: const TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            StatusPill(stageLabel(a.workflowStage), tone: stageTone(a)),
            if (a.pendingReviews.isNotEmpty)
              StatusPill('${a.pendingReviews.length} linked checks',
                  tone: PillTone.blocked),
            if (a.priority == 'High')
              const StatusPill('High priority', tone: PillTone.review),
          ],
        ),
        const SizedBox(height: 16),
        PillTabs(
          tabs: const [
            PillTab(Icons.flag_outlined, 'Progress'),
            PillTab(Icons.groups_outlined, 'People'),
            PillTab(Icons.verified_outlined, 'Evidence'),
            PillTab(Icons.route_outlined, 'Plan'),
            PillTab(Icons.link, 'Checks'),
          ],
          selected: _tab,
          onSelect: (i) => setState(() => _tab = i),
        ),
        const SizedBox(height: 14),
        switch (_tab) {
          0 => _progress(a),
          1 => _people(state, a),
          2 => _evidencePanel(a),
          3 => _plan(state, a, record, recordName),
          _ => _checks(state, a),
        },
        if (_busy) ...[
          const SizedBox(height: 14),
          const LinearProgressIndicator(minHeight: 3),
        ],
      ],
    );
  }

  // ---------------------------------------------------------------------------

  Widget _progress(ActivityItem a) {
    final state = context.read<AppState>();
    final stage = a.workflowStage;
    final order = [for (final s in workflowStages) s.$1];
    final at = stage == 'waiting' ? order.indexOf('doing') : order.indexOf(stage);
    final owner = a.mine;

    (String, VoidCallback?)? next;
    switch (stage) {
      case 'planned' || 'assigned':
        next = ('Start work', () => _run(() => state.setStage(a, 'doing')));
      case 'doing' || 'waiting':
        next = (
          'Work done · add the result',
          a.evidence.isEmpty
              ? () => setState(() => _tab = 2)
              : () => _run(() => state.setStage(a, 'evidence')),
        );
      case 'evidence':
        next = ('Send for family review',
            () => _run(() => state.setStage(a, 'review'), 'Sent for review'));
      case 'review':
        next = owner
            ? ('Approve & complete',
                () => _run(() => state.setStage(a, 'done'), 'Completed'))
            : ('Waiting for the owner to approve', null);
      case 'done':
        next = owner
            ? ('Reopen this task', () => _run(() => state.setStage(a, 'doing')))
            : null;
    }

    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Overline('Make it happen'),
          const SizedBox(height: 12),
          for (var i = 0; i < workflowStages.length; i++)
            _StageRow(
              index: i,
              title: workflowStages[i].$2 +
                  (workflowStages[i].$1 == 'doing' && stage == 'waiting'
                      ? ' · waiting on someone'
                      : ''),
              detail: workflowStages[i].$3,
              past: stage == 'done' || i < at,
              current: stage != 'done' && i == at,
              last: i == workflowStages.length - 1,
            ),
          const SizedBox(height: 10),
          if (next != null)
            FilledButton(
              onPressed: _busy ? null : next.$2,
              child: Text(next.$1),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!{'done', 'review', 'waiting', 'planned'}.contains(stage))
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() => state.setStage(a, 'waiting')),
                  child: const Text('Waiting on someone'),
                ),
              if (owner && a.readable)
                OutlinedButton(
                  onPressed: () => showActivityEditor(context, existing: a),
                  child: const Text('Edit details'),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            a.gated
                ? 'A result note and every linked check are needed before '
                    'the owner approves.'
                : 'Each stage is recorded. Only the owner approves.',
            style: const TextStyle(fontSize: 11.5, color: TijoriTheme.muted),
          ),
        ],
      ),
    );
  }

  Widget _people(AppState state, ActivityItem a) {
    if (!a.mine) {
      return Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Overline('Who is doing it'),
            const SizedBox(height: 10),
            Text(
              'Assigned to you'
              '${a.ownerName.isEmpty ? '' : ' by ${a.ownerName}'}.',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            const Text(
              'You can see this task only — not the record it belongs to.',
              style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
            ),
          ],
        ),
      );
    }
    final people = state.contacts;
    final assignable = [for (final c in people) if (c.canShare) c];
    final currentEmail = assignable
        .where((c) => c.email == a.assigneeEmail)
        .map((c) => c.email)
        .firstOrNull;
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Overline("Who's doing it?"),
          const SizedBox(height: 6),
          const Text(
            'One accountable person, and a helper who can support them. '
            'The person you choose sees this task only.',
            style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            initialValue: a.assigneeUserId == null ? '' : currentEmail ?? '',
            isExpanded: true,
            decoration: const InputDecoration(
                labelText: 'Responsible person', isDense: true),
            items: [
              const DropdownMenuItem(value: '', child: Text('You')),
              for (final c in assignable)
                DropdownMenuItem(
                  value: c.email,
                  child: Text(c.relationship.isEmpty
                      ? c.displayName
                      : '${c.displayName} · ${c.relationship}'),
                ),
              if (a.assigneeUserId != null && currentEmail == null)
                DropdownMenuItem(value: '', child: Text(a.assigneeName)),
            ],
            onChanged: _busy || !a.readable
                ? null
                : (email) => _run(
                      () => state.assignTask(
                          a, (email ?? '').isEmpty ? null : email),
                      (email ?? '').isEmpty ? 'Back with you' : 'Assigned',
                    ),
          ),
          if (assignable.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Add family members with a Tijori account in People to '
                'assign tasks to them.',
                style: TextStyle(fontSize: 11.5, color: TijoriTheme.muted),
              ),
            ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            initialValue: people.any((c) => c.id == a.helperContactId)
                ? a.helperContactId
                : '',
            isExpanded: true,
            decoration: const InputDecoration(
                labelText: 'Helper or professional', isDense: true),
            items: [
              const DropdownMenuItem(value: '', child: Text('No helper')),
              for (final c in people)
                DropdownMenuItem(
                  value: c.id,
                  child: Text(c.relationship.isEmpty
                      ? c.displayName
                      : '${c.displayName} · ${c.relationship}'),
                ),
            ],
            onChanged: _busy
                ? null
                : (id) => _run(() =>
                    state.setHelper(a, (id ?? '').isEmpty ? null : id)),
          ),
          if (state.contactDetails[a.helperContactId] case final d?)
            if (!d.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  [
                    if (d.phone.isNotEmpty) d.phone,
                    if (d.fee.isNotEmpty) 'Fee ${d.fee}',
                    if (d.days.isNotEmpty) '${d.days} days',
                  ].join(' · '),
                  style:
                      const TextStyle(fontSize: 12, color: TijoriTheme.muted),
                ),
              ),
        ],
      ),
    );
  }

  Widget _evidencePanel(ActivityItem a) {
    final state = context.read<AppState>();
    final locked = a.workflowStage == 'done';
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Overline('Evidence or result'),
          const SizedBox(height: 6),
          const Text(
            'An acknowledgement number, where the document is kept, or a '
            'short note. Encrypted on this device; the owner and the '
            'assignee can read it.',
            style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _evidence,
            enabled: !locked,
            maxLines: 4,
            maxLength: 1000,
            decoration: const InputDecoration(
              hintText: 'e.g. Society NOC received; original in the locker',
            ),
          ),
          FilledButton(
            onPressed: _busy || locked
                ? null
                : () {
                    if (_evidence.text.trim().isEmpty) {
                      _toast(context, 'Write a short note first.');
                      return;
                    }
                    _run(() async {
                      final saved = await state.saveEvidence(a, _evidence.text);
                      if (const {'doing', 'waiting', 'assigned', 'planned'}
                          .contains(saved.workflowStage)) {
                        await state.setStage(saved, 'evidence');
                      }
                    }, 'Evidence saved');
                  },
            child: const Text('Save evidence'),
          ),
        ],
      ),
    );
  }

  Widget _plan(AppState state, ActivityItem a, Record? record, String name) {
    if (!a.mine) {
      return Surface(
        child: Text(
          'This is a step in ${a.ownerName.isEmpty ? 'the owner' : a.ownerName}'
          "'s plan for $name. The plan itself stays private to them.",
          style: const TextStyle(color: TijoriTheme.muted),
        ),
      );
    }
    final ins = state.instructions[a.recordId];
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Overline('01 · Family instruction'),
          const SizedBox(height: 8),
          Text(
            ins == null || ins.instruction.isEmpty
                ? 'No instruction recorded for $name yet.'
                : ins.instruction,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          if (ins != null && ins.why.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(ins.why, style: const TextStyle(color: TijoriTheme.muted)),
          ],
          const SizedBox(height: 12),
          if (record != null)
            OutlinedButton(
              onPressed: () {
                Navigator.pop(context);
                Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => RecordDetailScreen(record: record)));
              },
              child: const Text('Open the record'),
            ),
        ],
      ),
    );
  }

  Widget _checks(AppState state, ActivityItem a) {
    final available = [
      for (final c in state.visibleCategories)
        if (!a.requires.contains(c.id)) c,
    ];
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Overline('Before this can be completed'),
          const SizedBox(height: 6),
          const Text(
            'Other parts of family life this step touches. Mark each one '
            'reviewed — a family acknowledgement, not a legal check.',
            style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
          ),
          const SizedBox(height: 8),
          if (a.requires.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('No linked categories.',
                  style: TextStyle(color: TijoriTheme.muted)),
            ),
          for (final c in a.requires)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: a.reviewed.contains(c),
              title: Text(state.categoryName(c)),
              subtitle: Text(a.reviewed.contains(c) ? 'Reviewed' : 'To review'),
              onChanged: !a.mine || _busy
                  ? null
                  : (v) => _run(() => state.setReviewed(a, [
                        for (final r in a.reviewed)
                          if (r != c) r,
                        if (v == true) c,
                      ])),
              secondary: a.mine
                  ? IconButton(
                      tooltip: 'Remove',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: _busy
                          ? null
                          : () => _run(() => state.setRequires(
                              a, [for (final r in a.requires) if (r != c) r])),
                    )
                  : null,
            ),
          if (a.mine && available.isNotEmpty) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: ValueKey('add-${a.requires.length}'),
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'Link another category', isDense: true),
              items: [
                for (final c in available)
                  DropdownMenuItem(value: c.id, child: Text(c.name)),
              ],
              onChanged: _busy
                  ? null
                  : (id) {
                      if (id == null) return;
                      _run(() => state.setRequires(a, [...a.requires, id]));
                    },
            ),
          ],
        ],
      ),
    );
  }
}

class _StageRow extends StatelessWidget {
  const _StageRow({
    required this.index,
    required this.title,
    required this.detail,
    required this.past,
    required this.current,
    required this.last,
  });

  final int index;
  final String title;
  final String detail;
  final bool past;
  final bool current;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final color = past
        ? TijoriTheme.accent
        : current
            ? const Color(0xFFEF916F)
            : const Color(0xFFDDE3EF);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            children: [
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: past
                      ? TijoriTheme.accent
                      : current
                          ? const Color(0xFFFFF0E8)
                          : Colors.white,
                  border: Border.all(color: color, width: 2),
                ),
                child: past
                    ? const Icon(Icons.check, size: 14, color: Colors.white)
                    : Text('${index + 1}',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: current
                                ? const Color(0xFFBB5C40)
                                : const Color(0xFF9BA6BA))),
              ),
              if (!last)
                Expanded(
                  child: Container(
                      width: 2,
                      color: past ? const Color(0xFFA9B6F3) : const Color(0xFFE6EAF2)),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12, top: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                          color: current
                              ? const Color(0xFFBB5C40)
                              : TijoriTheme.ink)),
                  Text(detail,
                      style: const TextStyle(
                          fontSize: 11, color: TijoriTheme.muted)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// Level 01 — the record's instruction
// =============================================================================

class InstructionCard extends StatelessWidget {
  const InstructionCard({super.key, required this.record});

  final Record record;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final ins = state.instructions[record.id];
    final steps = state.activities
        .where((a) => a.recordId == record.id && a.instructionId != null)
        .toList();
    final done = steps.where((a) => a.isDone).length;

    if (ins == null) {
      return Surface(
        gradient: const LinearGradient(
            colors: [Color(0xFFF2F1FF), Color(0xFFFFF9F5)]),
        borderColor: const Color(0xFFEAE7F5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _LevelCaption('01', 'Your family instruction'),
            const SizedBox(height: 12),
            const Text('What should happen with this record?',
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6)),
            const SizedBox(height: 6),
            const Text(
              'Keep, sell, renew, hand over? Write the family\'s direction, '
              'then break it into steps with a person and a date.',
              style: TextStyle(color: TijoriTheme.muted, height: 1.45),
            ),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: () => showInstructionEditor(context, record),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Set family instruction'),
              ),
            ),
          ],
        ),
      );
    }

    return Surface(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFFFFDFA), Color(0xFFFFF6F3), Color(0xFFF8EFFD)],
      ),
      borderColor: const Color(0xFFE2D4E8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _LevelCaption('01', "Main family member's instruction"),
          const SizedBox(height: 12),
          Text('● ${ins.decision}',
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF8C7A92))),
          const SizedBox(height: 10),
          Text(
            ins.readable ? ins.instruction : 'Encrypted instruction',
            style: const TextStyle(
                fontSize: 22,
                height: 1.25,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.7,
                color: Color(0xFF3A2847)),
          ),
          if (ins.why.isNotEmpty) ...[
            const SizedBox(height: 14),
            const Divider(),
            const SizedBox(height: 10),
            const Text('Why this instruction exists',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
            const SizedBox(height: 3),
            Text(ins.why,
                style: const TextStyle(color: TijoriTheme.muted, height: 1.5)),
          ],
          if (ins.precaution.isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF1E7),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: const Color(0xFFF5DFCA)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.flag, color: Color(0xFFBB6A44), size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Important boundary',
                            style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                                color: Color(0xFF84513E))),
                        const SizedBox(height: 3),
                        Text(ins.precaution,
                            style: const TextStyle(
                                color: Color(0xFF96654F), height: 1.45)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (ins.reviewOn != null)
                StatusPill(
                    'Review by ${DateFormat('d MMM yyyy').format(ins.reviewOn!)}'),
              StatusPill('$done / ${steps.length} steps done',
                  tone: PillTone.accent),
              TextButton.icon(
                onPressed: () => showInstructionEditor(context, record),
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('Edit instruction'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LevelCaption extends StatelessWidget {
  const _LevelCaption(this.number, this.text);

  final String number;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0xFF3A284F),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(number,
              style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 12.5)),
        ),
        const SizedBox(width: 10),
        Expanded(child: Overline(text, color: const Color(0xFFB27373))),
      ],
    );
  }
}

Future<void> showInstructionEditor(BuildContext context, Record record) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: _InstructionEditor(record: record),
    ),
  );
}

class _InstructionEditor extends StatefulWidget {
  const _InstructionEditor({required this.record});

  final Record record;

  @override
  State<_InstructionEditor> createState() => _InstructionEditorState();
}

class _InstructionEditorState extends State<_InstructionEditor> {
  late final RecordInstruction? _old =
      context.read<AppState>().instructions[widget.record.id];
  late final _instruction = TextEditingController(text: _old?.instruction);
  late final _why = TextEditingController(text: _old?.why);
  late final _precaution = TextEditingController(text: _old?.precaution);
  late String _decision = _old?.decision ?? instructionDecisions.first;
  late DateTime? _review = _old?.reviewOn;
  bool _saving = false;

  @override
  void dispose() {
    _instruction.dispose();
    _why.dispose();
    _precaution.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_instruction.text.trim().isEmpty) {
      _toast(context, 'Write the instruction first.');
      return;
    }
    setState(() => _saving = true);
    try {
      await context.read<AppState>().saveInstruction(
            recordId: widget.record.id,
            instruction: _instruction.text,
            why: _why.text,
            precaution: _precaution.text,
            decision: _decision,
            reviewOn: _review,
          );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        _toast(context, _errorText(e));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Overline('Level 01 · Main family instruction'),
            const SizedBox(height: 6),
            const Text("The family's direction",
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            const Text(
              'Encrypted on this device. Only you can read it.',
              style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _instruction,
              maxLines: 3,
              maxLength: 400,
              decoration: const InputDecoration(
                labelText: 'Instruction',
                hintText: 'e.g. KEEP the Dadar house. Do not sell without a '
                    'recorded family discussion.',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _why,
              maxLines: 2,
              maxLength: 400,
              decoration: const InputDecoration(labelText: 'Why'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _precaution,
              maxLines: 2,
              maxLength: 400,
              decoration: const InputDecoration(
                  labelText: 'Do not do / precaution'),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _decision,
              decoration: const InputDecoration(labelText: 'Status'),
              items: [
                for (final d in {...instructionDecisions, _decision})
                  DropdownMenuItem(value: d, child: Text(d)),
              ],
              onChanged: (v) => setState(() => _decision = v ?? _decision),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () async {
                final now = DateTime.now();
                final picked = await showDatePicker(
                  context: context,
                  firstDate: now,
                  lastDate: DateTime(now.year + 10),
                  initialDate: _review ?? now.add(const Duration(days: 90)),
                );
                if (picked != null) setState(() => _review = picked);
              },
              icon: const Icon(Icons.event_outlined),
              label: Text(_review == null
                  ? 'Set a review date'
                  : 'Review by ${DateFormat('d MMM yyyy').format(_review!)}'),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save instruction'),
            ),
            if (_old != null) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: _saving
                    ? null
                    : () async {
                        final navigator = Navigator.of(context);
                        await context
                            .read<AppState>()
                            .deleteInstruction(widget.record.id);
                        navigator.pop();
                      },
                child: const Text('Remove instruction (steps stay as tasks)'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// =============================================================================
// Level 02 — the steps
// =============================================================================

class RecordStepsSection extends StatelessWidget {
  const RecordStepsSection({super.key, required this.record});

  final Record record;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final hasInstruction = state.instructions.containsKey(record.id);
    final steps = state.activities
        .where((a) => a.recordId == record.id && a.instructionId != null)
        .toList()
      ..sort((a, b) => a.stepOrder.compareTo(b.stepOrder));
    if (!hasInstruction && steps.isEmpty) return const SizedBox.shrink();
    final done = steps.where((a) => a.isDone).length;
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: _LevelCaption('02', 'Kaam kaise hoga · the plan'),
              ),
              Text('$done/${steps.length}',
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, color: Color(0xFF674E85))),
            ],
          ),
          const SizedBox(height: 12),
          const Text('From instruction to completed work',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text(
            'Each step has a person, a helper, a date and evidence.',
            style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
          ),
          const SizedBox(height: 10),
          ProgressTrack(
              value: steps.isEmpty ? 0 : done / steps.length, height: 7),
          const SizedBox(height: 6),
          for (final (i, a) in steps.indexed) ...[
            if (i > 0) const Divider(),
            _StepRow(index: i, item: a),
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => showStepEditor(context, record),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add a step'),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.index, required this.item});

  final int index;
  final ActivityItem item;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final a = item;
    final helper =
        state.contacts.where((c) => c.id == a.helperContactId).firstOrNull;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => showTaskWorkflow(context, a),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: a.isDone ? const Color(0xFF7659B6) : Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: a.isDone
                        ? const Color(0xFF7659B6)
                        : const Color(0xFFB8A2C8),
                    width: 1.7),
              ),
              child: a.isDone
                  ? const Icon(Icons.check, size: 16, color: Colors.white)
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${index + 1}. ${a.readable ? a.title : 'Encrypted step'}',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                      decoration: a.isDone ? TextDecoration.lineThrough : null,
                      color: a.isDone ? TijoriTheme.muted : TijoriTheme.ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _Chip(Icons.person_outline,
                          a.assigneeName.isEmpty ? 'You' : a.assigneeName),
                      if (helper != null)
                        _Chip(Icons.handshake_outlined, helper.displayName),
                      if (a.due != null)
                        _Chip(Icons.schedule,
                            DateFormat('d MMM').format(a.due!)),
                      if (a.pendingReviews.isNotEmpty)
                        _Chip(Icons.link,
                            '${a.pendingReviews.length} checks to review',
                            warn: true),
                      StatusPill(stageLabel(a.workflowStage),
                          tone: stageTone(a)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.icon, this.text, {this.warn = false});

  final IconData icon;
  final String text;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final fg = warn ? const Color(0xFFAB6648) : const Color(0xFF7B6C85);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: warn ? const Color(0xFFFFF0E5) : const Color(0xFFF7F3F8),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 4),
          Text(text, style: TextStyle(fontSize: 11, color: fg)),
        ],
      ),
    );
  }
}

Future<void> showStepEditor(BuildContext context, Record record) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: _StepEditor(record: record),
    ),
  );
}

class _StepEditor extends StatefulWidget {
  const _StepEditor({required this.record});

  final Record record;

  @override
  State<_StepEditor> createState() => _StepEditorState();
}

class _StepEditorState extends State<_StepEditor> {
  final _title = TextEditingController();
  final _notes = TextEditingController();
  DateTime? _due;
  final Set<String> _requires = {};
  String _helper = '';
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      _toast(context, 'Describe the step first.');
      return;
    }
    setState(() => _saving = true);
    try {
      await context.read<AppState>().addStep(
            recordId: widget.record.id,
            title: _title.text,
            notes: _notes.text,
            due: _due,
            requires: _requires.toList(),
            helperContactId: _helper.isEmpty ? null : _helper,
          );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        _toast(context, _errorText(e));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final others = [
      for (final c in state.visibleCategories)
        if (c.id != widget.record.category) c,
    ];
    final List<ContactItem> people = state.contacts;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Overline('Level 02 · Add a step'),
            const SizedBox(height: 6),
            const Text('Break down the instruction',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 16),
            TextField(
              controller: _title,
              maxLength: 160,
              decoration: const InputDecoration(
                labelText: 'What exactly must be done?',
                hintText: 'e.g. Find the original sale deed and Index II',
              ),
            ),
            TextField(
              controller: _notes,
              maxLines: 2,
              decoration: const InputDecoration(
                  labelText: 'Notes, documents or evidence needed'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () async {
                final now = DateTime.now();
                final picked = await showDatePicker(
                  context: context,
                  firstDate: DateTime(now.year - 1),
                  lastDate: DateTime(now.year + 10),
                  initialDate: _due ?? now.add(const Duration(days: 14)),
                );
                if (picked != null) setState(() => _due = picked);
              },
              icon: const Icon(Icons.event_outlined),
              label: Text(_due == null
                  ? 'Set a due date'
                  : 'Due ${DateFormat('d MMM yyyy').format(_due!)}'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _helper,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'Helper or professional (optional)'),
              items: [
                const DropdownMenuItem(value: '', child: Text('No helper')),
                for (final c in people)
                  DropdownMenuItem(value: c.id, child: Text(c.displayName)),
              ],
              onChanged: (v) => setState(() => _helper = v ?? ''),
            ),
            const SizedBox(height: 14),
            const Text('Review these first (optional)',
                style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final c in others)
                  FilterChip(
                    label: Text(c.name),
                    selected: _requires.contains(c.id),
                    onSelected: _requires.length >= 10 &&
                            !_requires.contains(c.id)
                        ? null
                        : (v) => setState(() =>
                            v ? _requires.add(c.id) : _requires.remove(c.id)),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Adding…' : 'Add step'),
            ),
          ],
        ),
      ),
    );
  }
}
