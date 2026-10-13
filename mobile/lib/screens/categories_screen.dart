import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'category_detail_screen.dart';
import 'family_universe_screen.dart';

/// Kya Hai — every category, grouped by life pillar.
class CategoriesScreen extends StatelessWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cats = state.categories;
    if (cats.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    final pillars = <String>[];
    for (final c in cats) {
      if (!pillars.contains(c.pillar)) pillars.add(c.pillar);
    }

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text('Kya Hai',
            style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                color: TijoriTheme.brand)),
        const Text('Everything your family owns, knows and relies on.',
            style: TextStyle(color: TijoriTheme.muted)),
        const SizedBox(height: 16),
        const UniverseEntryCard(),
        const SizedBox(height: 8),
        for (final pillar in pillars) ...[
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 10),
            child: Text(pillar,
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w700)),
          ),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: 1.1,
            children: cats
                .where((c) => c.pillar == pillar)
                .map((c) => _CategoryTile(category: c))
                .toList(),
          ),
        ],
      ],
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.category});
  final Category category;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final count = state.recordsForCategory(category.id).length;
    return InkWell(
      borderRadius: BorderRadius.circular(15),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
            builder: (_) => CategoryDetailScreen(category: category)),
      ),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: TijoriTheme.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 38,
              width: 38,
              decoration: BoxDecoration(
                color: const Color(0xFFEFF4FC),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.folder_outlined,
                  color: TijoriTheme.accent, size: 20),
            ),
            const Spacer(),
            Text(category.name,
                style: const TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 14)),
            const SizedBox(height: 4),
            Text('$count records',
                style: const TextStyle(
                    color: TijoriTheme.muted, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}
