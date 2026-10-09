import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/readiness.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';

Color readinessColor(int score) {
  if (score >= 80) return const Color(0xFF1E8E3E);
  if (score >= 50) return const Color(0xFFB26A00);
  return const Color(0xFFC5221F);
}

/// Compact "72%" pill used in record lists.
class ReadinessBadge extends StatelessWidget {
  const ReadinessBadge({super.key, required this.score});

  final int score;

  @override
  Widget build(BuildContext context) {
    final color = readinessColor(score);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '$score%',
        style:
            TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12),
      ),
    );
  }
}

/// Score and checklist for one record, shown on the record screen.
class RecordReadinessCard extends StatelessWidget {
  const RecordReadinessCard({super.key, required this.record});

  final Record record;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    // Use the latest copy of the record so new fields are reflected.
    final current = state.records.firstWhere(
      (r) => r.id == record.id,
      orElse: () => record,
    );
    final readiness = state.readiness.forRecord(current);
    final score = readiness.score;
    if (readiness.results.isEmpty) return const SizedBox.shrink();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Readiness',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
                ReadinessBadge(score: score),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: score / 100,
                minHeight: 8,
                backgroundColor: const Color(0xFFEDF1F4),
                valueColor: AlwaysStoppedAnimation(readinessColor(score)),
              ),
            ),
            const SizedBox(height: 12),
            for (final result in readiness.results)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      result.done
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: 18,
                      color:
                          result.done ? readinessColor(100) : TijoriTheme.muted,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        result.check.isLink && !result.done
                            ? '${result.check.label} — connect below'
                            : result.check.label,
                        style: TextStyle(
                          color:
                              result.done ? TijoriTheme.muted : TijoriTheme.ink,
                        ),
                      ),
                    ),
                    Text(
                      '${result.check.weight} pts',
                      style: const TextStyle(
                          color: TijoriTheme.muted, fontSize: 12),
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

void showReadinessExplainer(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'How readiness is calculated',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            SizedBox(height: 12),
            Text(
              'Each record is scored on the things your family would need to '
              'act on it. Every item carries points by importance:',
            ),
            SizedBox(height: 10),
            Text('• Key details filled in — e.g. a bank account\'s nominee '
                '(30 pts), IFSC (10 pts).'),
            SizedBox(height: 6),
            Text('• Connected information — e.g. a property\'s papers '
                '(25 pts) or home insurance (15 pts).'),
            SizedBox(height: 10),
            Text(
              'A record\'s score is the share of points it has. A category\'s '
              'score is the average of its records, and your overall score is '
              'the average of all records.',
            ),
            SizedBox(height: 10),
            Text(
              'Scores are worked out on this device from which details exist. '
              'Your encrypted values are never sent anywhere to compute them.',
              style: TextStyle(color: TijoriTheme.muted),
            ),
          ],
        ),
      ),
    ),
  );
}

/// One row per category on the home screen, weakest first.
class CategoryReadinessList extends StatelessWidget {
  const CategoryReadinessList({super.key, required this.onOpen});

  final void Function(String categoryId) onOpen;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final rows = state.readiness.byCategory;
    if (rows.isEmpty) return const SizedBox.shrink();

    return Card(
      child: Column(
        children: [
          for (final row in rows) _CategoryRow(row: row, onOpen: onOpen),
        ],
      ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({required this.row, required this.onOpen});

  final CategoryReadiness row;
  final void Function(String categoryId) onOpen;

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final gap = row.topGap;
    final count = row.records.length;
    final hint = gap == null
        ? 'All key details in place'
        : count == 1
            ? 'Missing: ${gap.$1}'
            : 'Missing ${gap.$1} on ${gap.$2} of $count';

    return ListTile(
      onTap: () => onOpen(row.categoryId),
      title: Text(state.categoryName(row.categoryId)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: row.score / 100,
              minHeight: 6,
              backgroundColor: const Color(0xFFEDF1F4),
              valueColor: AlwaysStoppedAnimation(readinessColor(row.score)),
            ),
          ),
          const SizedBox(height: 6),
          Text(hint, style: const TextStyle(fontSize: 12)),
        ],
      ),
      trailing: ReadinessBadge(score: row.score),
    );
  }
}
