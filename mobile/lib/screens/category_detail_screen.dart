import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/readiness_widgets.dart';
import '../widgets/share_widgets.dart';
import 'add_record_screen.dart';
import 'record_detail_screen.dart';

class CategoryDetailScreen extends StatelessWidget {
  const CategoryDetailScreen({super.key, required this.category});
  final Category category;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final records = state.recordsForCategory(category.id);
    final readiness = state.readiness;

    return Scaffold(
      appBar: AppBar(title: Text(category.name)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(
              builder: (_) => AddRecordScreen(category: category)),
        ),
        icon: const Icon(Icons.add),
        label: const Text('Add record'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text('What belongs with ${category.name.toLowerCase()}?',
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('Subtypes: ${category.types.take(4).join(' · ')}',
              style: const TextStyle(color: TijoriTheme.muted)),
          const SizedBox(height: 18),
          if (records.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('No records here yet',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    SizedBox(height: 6),
                    Text('Add basic information first; connect documents later.',
                        style: TextStyle(color: TijoriTheme.muted)),
                  ],
                ),
              ),
            )
          else
            ...records.map((r) => Card(
                  child: ListTile(
                    title: Text(r.title.isEmpty ? category.name : r.title),
                    subtitle: Text(
                        '${r.subtype.isEmpty ? 'Kind not set' : r.subtype} · '
                        '${r.fields.length} '
                        '${r.fields.length == 1 ? 'detail' : 'details'}'),
                    trailing:
                        ReadinessBadge(score: readiness.forRecord(r).score),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => RecordDetailScreen(record: r)),
                    ),
                  ),
                )),
          SharedInFamilyList(records: state.sharedForCategory(category.id)),
          const SizedBox(height: 80),
        ],
      ),
    );
  }
}
