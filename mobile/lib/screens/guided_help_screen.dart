import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/flow_widgets.dart';

/// Guided help tab: plans in progress across the family, and a way to start
/// a new one for any record.
class GuidedHelpScreen extends StatelessWidget {
  const GuidedHelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final active = state.flowRuns.where((r) => !r.finished).toList();
    final finished = state.flowRuns.where((r) => r.finished).toList();

    return Scaffold(
      floatingActionButton: state.records.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: () => startGuidedPlan(context),
              icon: const Icon(Icons.add),
              label: const Text('Start a plan'),
            ),
      body: RefreshIndicator(
        onRefresh: () => state.loadFlows(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: [
            const Text(
              'Guided help',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                color: TijoriTheme.brand,
              ),
            ),
            const Text(
              'Step-by-step plans to sell, rent, renew or claim — and what '
              'the family should do if something happens.',
              style: TextStyle(color: TijoriTheme.muted),
            ),
            const SizedBox(height: 16),
            if (state.records.isEmpty)
              const _Note(
                'Add a record first (in My records). Plans are started for '
                'a specific property, policy, account or other record.',
              )
            else if (state.flowRuns.isEmpty)
              const _Note(
                'No plans yet. Tap "Start a plan", choose a record and a '
                'plan such as Sell, Rent or "If something happens".',
              ),
            if (active.isNotEmpty) ...[
              const _Header('In progress'),
              Card(
                child: Column(
                  children: [for (final r in active) FlowRunTile(run: r)],
                ),
              ),
            ],
            if (finished.isNotEmpty) ...[
              const _Header('Completed'),
              Card(
                child: Column(
                  children: [for (final r in finished) FlowRunTile(run: r)],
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
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 6, left: 4),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
      );
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(text, style: const TextStyle(color: TijoriTheme.muted)),
        ),
      );
}
