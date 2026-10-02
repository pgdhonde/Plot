import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme.dart';
import 'record_detail_screen.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    if (state.families.isEmpty) {
      return _CreateFamilyPrompt();
    }

    final records = state.records;
    final filled = records.where((r) => r.fields.length >= 3).length;
    final score =
        records.isEmpty ? 0 : ((filled / records.length) * 100).round();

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
          _ReadinessCard(score: score, filled: filled, total: records.length),
          const SizedBox(height: 24),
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
                    title: Text(r.title.isEmpty ? r.category : r.title),
                    subtitle: Text('${r.category} · ${r.subtype}'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                          builder: (_) => RecordDetailScreen(record: r)),
                    ),
                  ),
                )),
        ],
      ),
    );
  }
}

class _ReadinessCard extends StatelessWidget {
  const _ReadinessCard(
      {required this.score, required this.filled, required this.total});
  final int score;
  final int filled;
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
                Text('$filled of $total records have basic details.',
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
                decoration: const InputDecoration(labelText: 'Family name')),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: state.loading
                  ? null
                  : () => context.read<AppState>().createFamily(_name.text.trim()),
              child: const Text('Create family'),
            ),
          ],
        ),
      ),
    );
  }
}
