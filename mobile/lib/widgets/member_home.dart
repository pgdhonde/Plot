import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/connected_information_registry.dart';
import '../core/features.dart';
import '../core/life_pillars.dart';
import '../models/models.dart';
import '../screens/category_detail_screen.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'home_widgets.dart';
import 'tijori_ui.dart';

/// Home for a family member (someone who joined another person's family):
/// their own records and what was shared with them, grouped by category,
/// then what's coming up. No family map or pillars; the owner's Home is
/// unchanged.
class MemberHome extends StatelessWidget {
  const MemberHome({super.key, this.onOpenActivity});

  /// Opens Family To-Do.
  final VoidCallback? onOpenActivity;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final me = state.userId;

    // Mine, and everything shared with me in this family (no repeats).
    final mine = [
      for (final r in state.records)
        if (r.ownerUserId == me) r,
    ];
    final mineIds = {for (final r in mine) r.id};
    final shared = <String, Record>{
      for (final r in [...state.records, ...state.sharedInFamily])
        if (!mineIds.contains(r.id)) r.id: r,
    }.values.toList();

    // Category tiles, in the pillars' order, only where there are records.
    final byId = {for (final c in state.visibleCategories) c.id: c};
    final order = [
      for (final p in lifePillars) ...p.categoryIds,
      for (final c in state.visibleCategories) c.id,
    ];
    final seen = <String>{};
    final tiles = <(Category, int, int)>[];
    for (final id in order) {
      if (!seen.add(id)) continue;
      final c = byId[id];
      if (c == null) continue;
      final yours = mine.where((r) => shownCategory(r.category) == id).length;
      final theirs = shared.where((r) => shownCategory(r.category) == id).length;
      if (yours + theirs > 0) tiles.add((c, yours, theirs));
    }
    final total = mine.length + shared.length;

    return RefreshIndicator(
      onRefresh: () => state.loadFamilies(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 22, 18, 110),
        children: [
          ContentWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Overline('Your family space', color: Color(0xFFC78678)),
                const SizedBox(height: 8),
                const Text('Your family records',
                    style: TextStyle(
                        fontSize: 28,
                        height: 1.15,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -1,
                        color: TijoriTheme.ink)),
                const SizedBox(height: 8),
                const Text(
                  "See the records you've added and the details shared "
                  'with you.',
                  style: TextStyle(
                      color: TijoriTheme.muted, fontSize: 14, height: 1.5),
                ),
                const SizedBox(height: 18),
                ResponsiveGrid(
                  minItemWidth: 150,
                  children: [
                    _CountCard(
                      icon: Icons.article_outlined,
                      value: mine.length,
                      label: 'Your records',
                    ),
                    _CountCard(
                      icon: Icons.folder_shared_outlined,
                      value: shared.length,
                      label: 'Shared with you',
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Surface(
                  radius: 22,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Records',
                                    style: TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w800,
                                        color: TijoriTheme.ink)),
                                SizedBox(height: 4),
                                Text(
                                  'Your records and records shared with you.',
                                  style: TextStyle(
                                      fontSize: 12.5,
                                      height: 1.4,
                                      color: TijoriTheme.muted),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEAF0FC),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                                '$total ${total == 1 ? 'record' : 'records'}',
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF2B4FA8))),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      if (tiles.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            'Nothing here yet. Records you add, and records '
                            'shared with you, will appear here.',
                            style: TextStyle(color: TijoriTheme.muted),
                          ),
                        )
                      else
                        GridView(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 260,
                            mainAxisExtent: 172,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                          ),
                          children: [
                            for (final (c, yours, theirs) in tiles)
                              _CategoryTile(
                                  category: c, yours: yours, shared: theirs),
                          ],
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                Surface(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SectionHead(
                        overline: 'Who & when',
                        title: 'Coming up',
                        action: onOpenActivity == null ? null : 'See all',
                        onAction: onOpenActivity,
                      ),
                      ComingUpCard(onSeeAll: onOpenActivity),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CountCard extends StatelessWidget {
  const _CountCard({
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Surface(
      radius: 18,
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          IconTile(icon,
              size: 44, bg: TijoriTheme.softAccent, fg: TijoriTheme.accentInk),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$value',
                    style: const TextStyle(
                        fontSize: 22,
                        height: 1.1,
                        fontWeight: FontWeight.w800,
                        color: TijoriTheme.ink)),
                const SizedBox(height: 2),
                Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, color: TijoriTheme.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    required this.category,
    required this.yours,
    required this.shared,
  });

  final Category category;
  final int yours;
  final int shared;

  @override
  Widget build(BuildContext context) {
    final n = yours + shared;
    final tag = [
      if (yours > 0) '$yours yours',
      if (shared > 0) '$shared shared',
    ].join(' · ');
    return Surface(
      radius: 18,
      padding: const EdgeInsets.all(15),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => CategoryDetailScreen(category: category))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CategoryBadge(
                categoryId: category.id,
                icon:
                    ConnectedInformationRegistry.iconForCategory(category.icon),
                size: 42,
                bg: TijoriTheme.softAccent,
                fg: TijoriTheme.accentInk,
              ),
              const Spacer(),
              const Icon(Icons.north_east, size: 16, color: Color(0xFF8994A7)),
            ],
          ),
          const Spacer(),
          Text(category.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 14.5,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                  color: TijoriTheme.ink)),
          const SizedBox(height: 2),
          Text('$n ${n == 1 ? 'record' : 'records'}',
              style: const TextStyle(fontSize: 12, color: TijoriTheme.muted)),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFEAF0FC),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 5,
                  height: 5,
                  decoration: const BoxDecoration(
                      color: Color(0xFF3B4FB8), shape: BoxShape.circle),
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(tag,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF3B4FB8))),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
