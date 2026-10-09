import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/flow_models.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// One guided plan on a record: six steps in order, with the authority
/// checkpoint before step 3.
class FlowRunScreen extends StatefulWidget {
  const FlowRunScreen({super.key, required this.runId});

  final String runId;

  @override
  State<FlowRunScreen> createState() => _FlowRunScreenState();
}

class _FlowRunScreenState extends State<FlowRunScreen> {
  FlowBlueprint? _blueprint;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadBlueprint();
  }

  FlowRunItem? get _run => context
      .read<AppState>()
      .flowRuns
      .where((r) => r.id == widget.runId)
      .firstOrNull;

  Future<void> _loadBlueprint() async {
    final state = context.read<AppState>();
    final run = _run;
    final record =
        state.records.where((r) => r.id == run?.recordId).firstOrNull;
    if (run == null || record == null) return;
    try {
      final plans = await state.flowBlueprints(record.category);
      if (!mounted) return;
      setState(() {
        _blueprint = plans.where((p) => p.id == run.variant).firstOrNull;
        if (_blueprint == null) _error = 'This plan is no longer available.';
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load this plan.');
    }
  }

  Future<void> _delete(FlowRunItem run) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this plan?'),
        content: const Text('Its progress and notes will be removed.'),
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
    await context.read<AppState>().deleteFlow(run);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final run = state.flowRuns.where((r) => r.id == widget.runId).firstOrNull;
    if (run == null) {
      return const Scaffold(body: Center(child: Text('Plan not found')));
    }
    final record = state.records.where((r) => r.id == run.recordId).firstOrNull;
    final recordName = record == null
        ? ''
        : record.title.isEmpty
            ? state.categoryName(record.category)
            : record.title;
    final blueprint = _blueprint;

    return Scaffold(
      appBar: AppBar(
        title: Text(run.title),
        actions: [
          IconButton(
            tooltip: 'Delete plan',
            onPressed: () => _delete(run),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: blueprint == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(_error!),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  recordName,
                  style: const TextStyle(color: TijoriTheme.muted),
                ),
                const SizedBox(height: 4),
                Text(blueprint.description),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: run.completed / run.steps.length,
                    minHeight: 8,
                    backgroundColor: const Color(0xFFEDF1F4),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  run.finished
                      ? 'All ${run.steps.length} steps done'
                      : '${run.completed} of ${run.steps.length} steps done',
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 12),
                const _Disclaimer(),
                const SizedBox(height: 12),
                for (var i = 0; i < blueprint.steps.length; i++) ...[
                  if (i == flowAuthorityGateStep) _AuthorityCard(run: run),
                  _StepCard(
                    run: run,
                    index: i,
                    def: blueprint.steps[i],
                    state: run.steps[i],
                  ),
                ],
              ],
            ),
    );
  }
}

class _Disclaimer extends StatelessWidget {
  const _Disclaimer();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7E6),
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 18, color: Color(0xFFB26A00)),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'A planning checklist, not legal, tax or financial advice. '
              'Confirm each step with the right professional.',
              style: TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

/// Checkpoint before step 3: who is allowed to act on this record.
class _AuthorityCard extends StatelessWidget {
  const _AuthorityCard({required this.run});

  final FlowRunItem run;

  @override
  Widget build(BuildContext context) {
    final ready = run.steps.take(flowAuthorityGateStep).every((s) => s.done);
    return Card(
      color: run.authority ? const Color(0xFFEAF6EC) : const Color(0xFFEEF4FD),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  run.authority
                      ? Icons.verified_user
                      : Icons.gpp_maybe_outlined,
                  color: run.authority
                      ? const Color(0xFF1E8E3E)
                      : TijoriTheme.accent,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Who can act?',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              run.authority
                  ? run.authorityNote.isEmpty
                      ? 'Authority recorded.'
                      : run.authorityNote
                  : 'Before going further, record who has the authority to '
                      'act — the owner, a joint holder, a power of attorney '
                      'or a legal heir — and how that was confirmed.',
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: ready || run.authority
                    ? () => _recordAuthority(context, run)
                    : null,
                child: Text(run.authority ? 'Change' : 'Record authority'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _recordAuthority(BuildContext context, FlowRunItem run) async {
    final note = TextEditingController(text: run.authorityNote);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Who can act?'),
        content: TextField(
          controller: note,
          autofocus: true,
          maxLines: 3,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            hintText: 'e.g. Owner (Prasad) — confirmed with lawyer Meera Shah',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    final text = note.text.trim();
    note.dispose();
    if (ok != true || text.isEmpty || !context.mounted) return;
    try {
      await context.read<AppState>().recordFlowAuthority(run, text);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save. Try again.')),
        );
      }
    }
  }
}

class _StepCard extends StatelessWidget {
  const _StepCard({
    required this.run,
    required this.index,
    required this.def,
    required this.state,
  });

  final FlowRunItem run;
  final int index;
  final FlowStepDef def;
  final FlowStepState state;

  @override
  Widget build(BuildContext context) {
    final current = run.currentStep == index;
    final blockedByAuthority = index >= flowAuthorityGateStep && !run.authority;
    final canAct = current && !blockedByAuthority;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: state.done
                      ? const Color(0xFF1E8E3E)
                      : current
                          ? TijoriTheme.accent
                          : const Color(0xFFDDE3EA),
                  child: state.done
                      ? const Icon(Icons.check, size: 16, color: Colors.white)
                      : Text(
                          '${index + 1}',
                          style: TextStyle(
                            fontSize: 13,
                            color: current ? Colors.white : TijoriTheme.muted,
                          ),
                        ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    def.title,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: !state.done && !current ? TijoriTheme.muted : null,
                    ),
                  ),
                ),
              ],
            ),
            if (state.done) ...[
              const SizedBox(height: 8),
              Text(state.outcome),
              if (state.person.isNotEmpty || state.date != null)
                Text(
                  [
                    if (state.person.isNotEmpty) state.person,
                    if (state.date != null)
                      DateFormat('d MMM yyyy').format(state.date!),
                  ].join(' · '),
                  style:
                      const TextStyle(color: TijoriTheme.muted, fontSize: 12),
                ),
            ] else if (current) ...[
              const SizedBox(height: 8),
              Text(def.guidance),
              if (def.documents.isNotEmpty) ...[
                const SizedBox(height: 10),
                const Text('Documents to find',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                for (final d in def.documents) Text('• $d'),
              ],
              if (def.people.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text('Who to involve',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                Text(def.people.join(', ')),
              ],
              const SizedBox(height: 12),
              if (blockedByAuthority)
                const Text(
                  'Record who can act (above) to continue.',
                  style: TextStyle(color: TijoriTheme.muted),
                )
              else
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: canAct ? () => _markDone(context) : null,
                    icon: const Icon(Icons.check),
                    label: const Text('Mark done'),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _markDone(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: _StepDoneSheet(run: run, index: index, title: def.title),
      ),
    );
  }
}

class _StepDoneSheet extends StatefulWidget {
  const _StepDoneSheet({
    required this.run,
    required this.index,
    required this.title,
  });

  final FlowRunItem run;
  final int index;
  final String title;

  @override
  State<_StepDoneSheet> createState() => _StepDoneSheetState();
}

class _StepDoneSheetState extends State<_StepDoneSheet> {
  final _formKey = GlobalKey<FormState>();
  final _outcome = TextEditingController();
  final _person = TextEditingController();
  DateTime _date = DateTime.now();
  bool _reviewed = false;
  bool _saving = false;

  @override
  void dispose() {
    _outcome.dispose();
    _person.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || !_reviewed) return;
    setState(() => _saving = true);
    try {
      await context.read<AppState>().completeFlowStep(
            widget.run,
            widget.index,
            outcome: _outcome.text,
            person: _person.text,
            date: _date,
          );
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

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Step ${widget.index + 1}: ${widget.title}',
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _outcome,
                minLines: 2,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'What was done',
                  hintText: 'Outcome, and any reference number or document',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => (v ?? '').trim().isEmpty
                    ? 'Record what was done so the family can follow it'
                    : null,
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _person,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Who handled it (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _date,
                    firstDate: DateTime(2000),
                    lastDate: DateTime.now().add(const Duration(days: 365)),
                  );
                  if (picked != null) setState(() => _date = picked);
                },
                icon: const Icon(Icons.event_outlined),
                label: Text(DateFormat('d MMM yyyy').format(_date)),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _reviewed,
                onChanged: (v) => setState(() => _reviewed = v ?? false),
                title: const Text('I have reviewed this step'),
                subtitle: _reviewed
                    ? null
                    : const Text('Required before marking it done'),
              ),
              const Text(
                'These notes are encrypted on this phone.',
                style: TextStyle(fontSize: 12, color: TijoriTheme.muted),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _saving || !_reviewed ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Mark done'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
