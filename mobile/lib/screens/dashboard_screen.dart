import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/share_widgets.dart';
import '../widgets/activity_widgets.dart';
import '../widgets/readiness_widgets.dart';
import 'category_detail_screen.dart';
import 'family_plan_screen.dart';
import 'family_universe_screen.dart';
import 'onboarding_screen.dart';
import 'record_detail_screen.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key, this.onOpenActivity});

  /// Switches to the Activity tab.
  final VoidCallback? onOpenActivity;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    if (state.families.isEmpty) {
      return _CreateFamilyPrompt();
    }

    final records = state.records;
    final readiness = state.readiness;
    final scores = {for (final r in readiness.all) r.record.id: r.score};
    final ready = scores.values.where((s) => s >= 80).length;
    final score = readiness.overallScore;

    return RefreshIndicator(
      onRefresh: () => state.loadFamilies(),
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Your family.\nOne clear picture.',
              style: TextStyle(
                  fontSize: 28,
                  height: 1.15,
                  fontWeight: FontWeight.w700,
                  color: TijoriTheme.brand)),
          const SizedBox(height: 20),
          const _PlanCard(),
          const SizedBox(height: 16),
          const UniverseEntryCard(),
          const SizedBox(height: 16),
          _ReadinessCard(score: score, ready: ready, total: records.length),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => showReadinessExplainer(context),
              child: const Text('How is this calculated?'),
            ),
          ),
          if (records.isNotEmpty && onOpenActivity != null) ...[
            ActivitySummaryCard(onOpen: onOpenActivity!),
            const SizedBox(height: 24),
          ],
          if (records.isNotEmpty) ...[
            const Text('Readiness by category',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            CategoryReadinessList(
              onOpen: (categoryId) {
                final category = state.categories
                    .where((c) => c.id == categoryId)
                    .firstOrNull;
                if (category == null) return;
                Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => CategoryDetailScreen(category: category)));
              },
            ),
            const SizedBox(height: 24),
          ],
          Row(
            children: [
              const Text('Your records',
                  style:
                      TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              const Spacer(),
              Text('${records.length} total',
                  style: const TextStyle(color: TijoriTheme.muted)),
            ],
          ),
          const SizedBox(height: 10),
          if (records.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('No records yet',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    SizedBox(height: 6),
                    Text('Open "My records" to add your first one.',
                        style: TextStyle(color: TijoriTheme.muted)),
                  ],
                ),
              ),
            )
          else
            ...records.take(6).map((r) => Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                        backgroundColor: Color(0xFFEFF4FC),
                        child: Icon(Icons.description_outlined,
                            color: TijoriTheme.accent)),
                    title: Text(r.title.isEmpty
                        ? state.categoryName(r.category)
                        : r.title),
                    subtitle: Text(r.subtype.isEmpty
                        ? state.categoryName(r.category)
                        : '${state.categoryName(r.category)} · ${r.subtype}'),
                    trailing: ReadinessBadge(score: scores[r.id] ?? 0),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => RecordDetailScreen(record: r)),
                    ),
                  ),
                )),
          SharedInFamilyList(records: state.sharedInFamily),
        ],
      ),
    );
  }
}

class _ReadinessCard extends StatelessWidget {
  const _ReadinessCard(
      {required this.score, required this.ready, required this.total});
  final int score;
  final int ready;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
            colors: [Color(0xFF12336B), Color(0xFF2057AE)]),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('INFORMATION READINESS',
                    style: TextStyle(
                        color: Color(0xFFD0E0FF),
                        fontSize: 11,
                        letterSpacing: 1.4)),
                const SizedBox(height: 8),
                Text('$score',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 44,
                        fontWeight: FontWeight.w600)),
                Text('$ready of $total records are well prepared (80%+).',
                    style: const TextStyle(color: Color(0xFFDCE7FB))),
              ],
            ),
          ),
          SizedBox(
            height: 72,
            width: 72,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  height: 72,
                  width: 72,
                  child: CircularProgressIndicator(
                    value: score / 100,
                    strokeWidth: 6,
                    backgroundColor: Colors.white24,
                    valueColor:
                        const AlwaysStoppedAnimation(Color(0xFF9ABFFF)),
                  ),
                ),
                Text('$score%',
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CreateFamilyPrompt extends StatefulWidget {
  @override
  State<_CreateFamilyPrompt> createState() => _CreateFamilyPromptState();
}

class _CreateFamilyPromptState extends State<_CreateFamilyPrompt> {
  final _name = TextEditingController(text: 'My Family');

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// Create the family, then go straight to the short setup (skippable).
  Future<void> _create() async {
    // This prompt disappears once the family exists; keep the navigator.
    final navigator = Navigator.of(context);
    final state = context.read<AppState>();
    await state.createFamily(_name.text.trim());
    if (state.families.isEmpty) return;
    await state.loadContacts();
    navigator.push(MaterialPageRoute(
      builder: (_) => const OnboardingScreen(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Create your family workspace',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            const Text('Your records and permissions follow the family.',
                textAlign: TextAlign.center,
                style: TextStyle(color: TijoriTheme.muted)),
            const SizedBox(height: 20),
            TextField(
                controller: _name,
                decoration: const InputDecoration(
                  labelText: 'Family name',
                  helperText: 'People you share records with will see this '
                      'name.',
                  helperMaxLines: 2,
                )),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: state.loading ? null : _create,
              child: const Text('Create family'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Before setup: an invitation to the 1-minute setup. After: progress on
/// the family plan and the next thing to add.
class _PlanCard extends StatelessWidget {
  const _PlanCard();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final plan = state.plan;
    if (!plan.answered) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(Icons.auto_awesome, color: TijoriTheme.accent),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      "Not sure where to start?",
                      style: TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                "Answer two quick questions — who's in your family and what "
                "you have — and we'll make you a checklist. Include your "
                "parents' and children's things too.",
                style: TextStyle(color: TijoriTheme.muted),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const OnboardingScreen()),
                ),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Set up in 1 minute'),
              ),
            ],
          ),
        ),
      );
    }
    final (done, total) = plan.progress(state.records);
    final remaining = plan.remaining(state.records);
    final next = remaining.isEmpty ? null : remaining.first;
    void openPlan() => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const FamilyPlanScreen()),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlanProgressCard(
          done: done,
          total: total,
          next: next,
          onTap: next == null ? openPlan : () => addPlanItem(context, next),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: openPlan,
            child: const Text('See full plan'),
          ),
        ),
      ],
    );
  }
}
