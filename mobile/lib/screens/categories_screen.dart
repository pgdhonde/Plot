import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/features.dart';
import '../core/connected_information_registry.dart';
import '../core/life_pillars.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/home_widgets.dart' show showAddRecordPicker;
import '../widgets/tijori_ui.dart';
import 'category_detail_screen.dart';
import 'search_screen.dart';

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

  /// The chosen pillar's id; null shows all of them.
  String? _pillar;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cats = state.visibleCategories;
    if (cats.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final q = _query.trim().toLowerCase();
    final scores = {
      for (final c in state.readiness.byCategory) c.categoryId: c.score,
    };
    final byId = {for (final c in cats) c.id: c};
    final placed = {for (final p in lifePillars) ...p.categoryIds};
    // The eight pillars, plus "Other" for anything the server adds later.
    final pillars = [
      for (final p in lifePillars)
        if (p.categoryIds.any(byId.containsKey)) p,
      if (cats.any((c) => !placed.contains(c.id)))
        LifePillar(
          id: 'other',
          name: 'Other',
          description: '',
          icon: Icons.category_outlined,
          color: TijoriTheme.accent,
          categoryIds: [
            for (final c in cats)
              if (!placed.contains(c.id)) c.id,
          ],
        ),
    ];
    final selected = pillars.where((p) => p.id == _pillar).firstOrNull;
    final visible = selected == null ? pillars : [selected];
    List<Category> categoriesOf(LifePillar p) => [
          for (final id in p.categoryIds)
            if (byId[id] case final c?)
              if (q.isEmpty || c.name.toLowerCase().contains(q)) c,
        ];
    final shownCount =
        visible.fold<int>(0, (n, p) => n + categoriesOf(p).length);
    final shownIds = {
      for (final p in visible) ...categoriesOf(p).map((c) => c.id),
    };
    final recordCount = [
      ...state.records,
      ...state.sharedInFamily,
    ].where((r) => shownIds.contains(r.category)).length;
    final wide = MediaQuery.sizeOf(context).width >= 760;

    final actions = [
      OutlinedButton.icon(
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const SearchScreen())),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        icon: const Icon(Icons.search, size: 18),
        label:
            const Text('Search', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      FilledButton.icon(
        onPressed: () => showAddRecordPicker(context),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Add record',
            style: TextStyle(fontWeight: FontWeight.w800)),
      ),
    ];

    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('KYA HAI · FAMILY INFORMATION',
            style: TextStyle(
                fontSize: 11,
                letterSpacing: 1.3,
                fontWeight: FontWeight.w800,
                color: Color(0xFF6B7FA3))),
        const SizedBox(height: 6),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(selected?.name ?? 'All categories',
                style: TextStyle(
                    fontSize: wide ? 34 : 28,
                    height: 1.1,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1.2,
                    color: TijoriTheme.ink)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFEAF0FC),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                  '$shownCount ${shownCount == 1 ? 'category' : 'categories'}'
                  ' · $recordCount ${recordCount == 1 ? 'record' : 'records'}',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF2B4FA8))),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          selected?.description.isNotEmpty == true
              ? selected!.description
              : 'Everything your family needs, organised in one place.',
          style: const TextStyle(color: TijoriTheme.muted, fontSize: 13.5),
        ),
      ],
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 110),
      children: [
        ContentWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: title),
                    const SizedBox(width: 16),
                    actions[0],
                    const SizedBox(width: 10),
                    actions[1],
                  ],
                )
              else ...[
                title,
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(child: actions[0]),
                    const SizedBox(width: 10),
                    Expanded(child: actions[1]),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              const Divider(height: 1, color: TijoriTheme.line),
              const SizedBox(height: 14),
              // One chip per pillar; "All" shows every pillar in turn.
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _PillarChip(
                      label: 'All',
                      selected: selected == null,
                      onTap: () => setState(() => _pillar = null),
                    ),
                    for (final p in pillars)
                      _PillarChip(
                        label: p.name,
                        selected: selected?.id == p.id,
                        onTap: () => setState(() => _pillar = p.id),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search categories…',
                  isDense: true,
                ),
              ),
              if (shownCount == 0)
                const Padding(
                  padding: EdgeInsets.only(top: 22),
                  child: Text('No categories match.',
                      style: TextStyle(color: TijoriTheme.muted)),
                ),
              for (final p in visible)
                if (categoriesOf(p).isNotEmpty) ...[
                  if (selected == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 22, bottom: 10),
                      child: Overline(p.name),
                    )
                  else
                    const SizedBox(height: 18),
                  GridView(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    // Fixed tile height; wider screens (tablets, desktop) get
                    // more columns rather than taller tiles. Phones show two.
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 260,
                      mainAxisExtent: 158,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                    ),
                    children: [
                      for (final c in categoriesOf(p))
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

class _PillarChip extends StatelessWidget {
  const _PillarChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: selected ? const Color(0xFFEAF0FC) : Colors.white,
        shape: StadiumBorder(
          side: BorderSide(
              color: selected ? const Color(0xFF8DA6E8) : TijoriTheme.line),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            child: Text(label,
                style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: selected
                        ? const Color(0xFF2B4FA8)
                        : const Color(0xFF34405A))),
          ),
        ),
      ),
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
                    '${score == null || !readinessEnabled ? '' : ' · $score% ready'}',
            style: const TextStyle(color: Color(0xFF939CAD), fontSize: 11.5),
          ),
          if (readinessEnabled) ...[
            const SizedBox(height: 8),
            ProgressTrack(value: (score ?? 0) / 100, height: 5),
          ],
        ],
      ),
    );
  }
}
