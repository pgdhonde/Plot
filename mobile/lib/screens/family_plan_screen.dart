import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/family_plan.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'add_record_screen.dart';
import 'category_detail_screen.dart';
import 'onboarding_screen.dart';

/// Opens the add form for [item] and marks it done once something is saved.
/// Returns whether a record was added.
Future<bool> addPlanItem(BuildContext context, PlanItem item) async {
  final state = context.read<AppState>();
  final category =
      state.categories.where((c) => c.id == item.categoryId).firstOrNull;
  if (category == null) return false;
  final record = await Navigator.of(context).push<Record>(
    MaterialPageRoute(
      builder: (_) => AddRecordScreen(
        category: category,
        initialSubtype: item.subtype,
        belongsTo: item.belongsTo,
      ),
    ),
  );
  if (record == null) return false;
  await state.markPlanItem(item.id);
  if (context.mounted) {
    final (done, total) = state.plan.progress(state.records);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(done >= total
          ? 'All done — your family plan is complete! 🎉'
          : 'Nice! $done of $total done. Add documents to it any time.'),
    ));
  }
  return true;
}

/// The personal checklist built from the setup answers.
class FamilyPlanScreen extends StatelessWidget {
  const FamilyPlanScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final plan = state.plan;
    final items = [
      for (final i in plan.items)
        if (!plan.skipped.contains(i.id)) i,
    ];
    final (done, total) = plan.progress(state.records);
    final groups = <String, List<PlanItem>>{};
    for (final i in items) {
      groups.putIfAbsent(i.group, () => []).add(i);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Your family plan'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pushReplacement(
              MaterialPageRoute(builder: (_) => const OnboardingScreen()),
            ),
            child: const Text('Change answers'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          PlanProgressCard(done: done, total: total),
          const SizedBox(height: 8),
          const Text(
            'Add what you remember now — a name and a number is enough. You '
            'can attach documents and fill in the rest later.',
            style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
          ),
          for (final entry in groups.entries) ...[
            Padding(
              padding: const EdgeInsets.only(top: 18, bottom: 8),
              child: Text(
                entry.key,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            for (final item in entry.value)
              _PlanItemCard(item: item, done: plan.isDone(item, state.records)),
          ],
          if (plan.skipped.isNotEmpty) ...[
            const SizedBox(height: 12),
            Center(
              child: TextButton(
                onPressed: () {
                  plan.skipped.clear();
                  state.savePlan(plan);
                },
                child: Text('Show ${plan.skipped.length} skipped'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PlanItemCard extends StatelessWidget {
  const _PlanItemCard({required this.item, required this.done});

  final PlanItem item;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: done ? const Color(0xFFE6F4EA) : const Color(0xFFEEF4FD),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                done ? Icons.check : item.icon,
                color: done ? const Color(0xFF1E8E3E) : TijoriTheme.accent,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: done ? TijoriTheme.muted : TijoriTheme.ink,
                      decoration: done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    done ? 'Added. Tap to see or add documents.' : item.why,
                    style: const TextStyle(
                      color: TijoriTheme.muted,
                      fontSize: 12.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (done)
                        OutlinedButton(
                          onPressed: () {
                            final category = state.categories
                                .where((c) => c.id == item.categoryId)
                                .firstOrNull;
                            if (category == null) return;
                            Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) =>
                                  CategoryDetailScreen(category: category),
                            ));
                          },
                          child: const Text('View'),
                        )
                      else
                        FilledButton.icon(
                          onPressed: () => addPlanItem(context, item),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Add'),
                        ),
                      const SizedBox(width: 8),
                      if (done)
                        TextButton(
                          onPressed: () => addPlanItem(context, item),
                          child: const Text('Add another'),
                        )
                      else
                        TextButton(
                          onPressed: () =>
                              state.markPlanItem(item.id, skipped: true),
                          child: const Text("Doesn't apply"),
                        ),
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

/// Progress bar card used on the plan screen and Home.
class PlanProgressCard extends StatelessWidget {
  const PlanProgressCard({
    super.key,
    required this.done,
    required this.total,
    this.next,
    this.onTap,
  });

  final int done;
  final int total;

  /// The next suggestion, shown on Home.
  final PlanItem? next;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final value = total == 0 ? 0.0 : done / total;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          colors: [TijoriTheme.brand, TijoriTheme.accent],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.checklist, color: Colors.white),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Your family plan',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    Text(
                      '$done of $total',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: value,
                    minHeight: 8,
                    color: const Color(0xFF8FE3A8),
                    backgroundColor: Colors.white.withValues(alpha: 0.2),
                  ),
                ),
                if (next != null) ...[
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Icon(next!.icon, color: Colors.white, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Next: ${next!.title}',
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                      const Icon(Icons.chevron_right, color: Colors.white),
                    ],
                  ),
                ] else if (total > 0 && done >= total) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'Everything on your plan is added. 🎉',
                    style: TextStyle(color: Colors.white),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
