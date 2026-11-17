import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/connected_information_registry.dart';
import '../core/life_pillars.dart';
import '../models/models.dart';
import '../screens/category_detail_screen.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'tijori_ui.dart';

/// Home: the eight pillars of family life. A pillar opens in place to show
/// its categories; a category opens its inventory.
class LifePillarsSection extends StatefulWidget {
  const LifePillarsSection({super.key, this.onExploreAll});

  /// Opens Kya Hai (every category).
  final VoidCallback? onExploreAll;

  @override
  State<LifePillarsSection> createState() => _LifePillarsSectionState();
}

class _LifePillarsSectionState extends State<LifePillarsSection> {
  final _open = <String>{};

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final byId = {for (final c in state.visibleCategories) c.id: c};
    final placed = {for (final p in lifePillars) ...p.categoryIds};
    // Anything the server adds later still shows, under "Other".
    final others = [
      for (final c in state.visibleCategories)
        if (!placed.contains(c.id)) c.id,
    ];
    final pillars = [
      ...lifePillars,
      if (others.isNotEmpty)
        LifePillar(
          id: 'other',
          name: 'Other',
          description: 'Everything else your family keeps',
          icon: Icons.category_outlined,
          color: TijoriTheme.accent,
          categoryIds: others,
        ),
    ];
    final total = pillars.fold<int>(
        0, (n, p) => n + p.categoryIds.where(byId.containsKey).length);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Your ${pillars.length} pillars of family life',
            style: const TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.9,
                color: TijoriTheme.ink)),
        const SizedBox(height: 4),
        Text(
          '$total categories, organised simply. Tap a pillar to see what '
          'belongs there.',
          style: const TextStyle(
              fontSize: 12.5, color: TijoriTheme.muted, height: 1.45),
        ),
        if (widget.onExploreAll != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: widget.onExploreAll,
              child: const Text('Explore all records →',
                  style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          )
        else
          const SizedBox(height: 10),
        for (final p in pillars) ...[
          _PillarCard(
            pillar: p,
            categories: [
              for (final id in p.categoryIds)
                if (byId[id] case final c?) c,
            ],
            open: _open.contains(p.id),
            onToggle: () => setState(() =>
                _open.contains(p.id) ? _open.remove(p.id) : _open.add(p.id)),
            onExploreAll: widget.onExploreAll,
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _PillarCard extends StatelessWidget {
  const _PillarCard({
    required this.pillar,
    required this.categories,
    required this.open,
    required this.onToggle,
    required this.onExploreAll,
  });

  final LifePillar pillar;
  final List<Category> categories;
  final bool open;
  final VoidCallback onToggle;
  final VoidCallback? onExploreAll;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final ids = {for (final c in categories) c.id};
    final records = [
      for (final r in [...state.records, ...state.sharedInFamily])
        if (ids.contains(r.category)) r,
    ];
    final n = categories.length;

    final header = InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(18),
      child: Semantics(
        button: true,
        expanded: open,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          child: Row(
            children: [
              IconTile(pillar.icon,
                  size: 44,
                  bg: pillar.color.withValues(alpha: 0.1),
                  fg: pillar.color),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(pillar.name,
                        style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: TijoriTheme.ink)),
                    const SizedBox(height: 3),
                    Text(pillar.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 11.5, color: TijoriTheme.muted)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                children: [
                  Text('$n',
                      style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: TijoriTheme.ink)),
                  Text(n == 1 ? 'category' : 'categories',
                      style: const TextStyle(
                          fontSize: 9.5, color: TijoriTheme.muted)),
                ],
              ),
              const SizedBox(width: 10),
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: TijoriTheme.line),
                  color: Colors.white,
                ),
                child: AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: const Icon(Icons.keyboard_arrow_down,
                      size: 20, color: TijoriTheme.accent),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
            color:
                open ? pillar.color.withValues(alpha: 0.45) : TijoriTheme.line),
      ),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            if (open) ...[
              const Divider(height: 1, color: TijoriTheme.line),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: categories.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(8),
                        child: Text('Categories are still loading.',
                            style: TextStyle(color: TijoriTheme.muted)),
                      )
                    : GridView(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 260,
                          mainAxisExtent: 64,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                        ),
                        children: [
                          for (final c in categories)
                            _CategoryChip(category: c, color: pillar.color),
                        ],
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 4, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${records.length} '
                        '${records.length == 1 ? 'record' : 'records'} '
                        'in this pillar',
                        style: const TextStyle(
                            fontSize: 11.5, color: TijoriTheme.muted),
                      ),
                    ),
                    if (onExploreAll != null)
                      TextButton(
                        onPressed: onExploreAll,
                        child: const Text('View all ↗',
                            style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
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

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({required this.category, required this.color});

  final Category category;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final count = state.recordsForCategory(category.id).length +
        state.sharedForCategory(category.id).length;
    return Material(
      color: const Color(0xFFFAFBFF),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: TijoriTheme.line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => CategoryDetailScreen(category: category))),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              IconTile(
                ConnectedInformationRegistry.iconForCategory(category.icon),
                size: 34,
                bg: color.withValues(alpha: 0.1),
                fg: color,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(category.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12.5,
                            height: 1.2,
                            fontWeight: FontWeight.w800,
                            color: TijoriTheme.ink)),
                    const SizedBox(height: 2),
                    Text(
                        count == 0
                            ? 'Not started'
                            : '$count ${count == 1 ? 'record' : 'records'}',
                        style: const TextStyle(
                            fontSize: 10.5, color: TijoriTheme.muted)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right,
                  size: 18, color: TijoriTheme.muted),
            ],
          ),
        ),
      ),
    );
  }
}
