import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/connected_information_registry.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/tijori_ui.dart';
import 'category_detail_screen.dart';
import 'family_universe_screen.dart';

/// Kya Hai — everything the family has, by category, with the records'
/// instructions, people and progress one tap away.
class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key, this.onOpenTodo});

  /// Switches to Family To-Do.
  final VoidCallback? onOpenTodo;

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cats = state.categories;
    if (cats.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final q = _query.trim().toLowerCase();
    final shown =
        cats.where((c) => q.isEmpty || c.name.toLowerCase().contains(q));
    final pillars = <String>[];
    for (final c in shown) {
      if (!pillars.contains(c.pillar)) pillars.add(c.pillar);
    }
    final readiness = state.readiness;
    final scores = {
      for (final c in readiness.byCategory) c.categoryId: c.score,
    };
    final inUse = {for (final r in state.records) r.category}.length;

    Widget stat(String label, String value) => Surface(
          radius: 17,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: const TextStyle(
                      fontSize: 11.5, color: TijoriTheme.muted)),
              const SizedBox(height: 4),
              Text(value,
                  style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.8,
                      color: TijoriTheme.brand)),
            ],
          ),
        );

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 110),
      children: [
        ContentWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Overline(
                  '${state.activeFamily?.name ?? 'Your'} family · Kya Hai'),
              const SizedBox(height: 8),
              const AccentHeadline('Kya Hai.', 'Everything we have.'),
              const SizedBox(height: 6),
              const Text(
                'Everything your family owns, knows and relies on — and, '
                'inside each record, what should happen and who will do it.',
                style: TextStyle(color: TijoriTheme.muted, fontSize: 13.5),
              ),
              const SizedBox(height: 16),
              JourneyBar(
                current: 0,
                onRecords: () {},
                onTodo: widget.onOpenTodo ?? () {},
              ),
              const SizedBox(height: 16),
              GridView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount:
                      MediaQuery.sizeOf(context).width >= 760 ? 4 : 2,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  mainAxisExtent: 104,
                ),
                children: [
                  stat('Records', '${state.records.length}'),
                  stat('Categories in use', '$inUse / ${cats.length}'),
                  stat('Shared with you', '${state.sharedInFamily.length}'),
                  stat('Readiness', '${readiness.overallScore}%'),
                ],
              ),
              const SizedBox(height: 16),
              const UniverseEntryCard(),
              const SizedBox(height: 16),
              TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search categories…',
                  isDense: true,
                ),
              ),
              for (final pillar in pillars) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 22, bottom: 10),
                  child: Overline(pillar),
                ),
                GridView(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  // Fixed tile height; wider screens (tablets, desktop) get
                  // more columns rather than taller tiles. Phones show two.
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 260,
                    mainAxisExtent: 158,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                  ),
                  children: [
                    for (final c in shown.where((c) => c.pillar == pillar))
                      _CategoryTile(category: c, score: scores[c.id]),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.category, this.score});
  final Category category;

  /// Readiness of this category, when it has records.
  final int? score;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final count = state.recordsForCategory(category.id).length;
    return Surface(
      radius: 18,
      padding: const EdgeInsets.all(15),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
            builder: (_) => CategoryDetailScreen(category: category)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconTile(
                ConnectedInformationRegistry.iconForCategory(category.icon),
                size: 40,
                bg: const Color(0xFFF1F3FD),
              ),
              const Spacer(),
              const Icon(Icons.north_east, size: 15, color: Color(0xFF8994A7)),
            ],
          ),
          const Spacer(),
          Text(category.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontWeight: FontWeight.w800, fontSize: 14, height: 1.2)),
          const SizedBox(height: 3),
          Text(
            count == 0
                ? 'Not started'
                : '$count ${count == 1 ? 'record' : 'records'}'
                    '${score == null ? '' : ' · $score% ready'}',
            style: const TextStyle(color: Color(0xFF939CAD), fontSize: 11.5),
          ),
          const SizedBox(height: 8),
          ProgressTrack(value: (score ?? 0) / 100, height: 5),
        ],
      ),
    );
  }
}
