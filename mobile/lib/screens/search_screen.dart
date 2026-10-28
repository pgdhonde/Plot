import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/record_search.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'record_detail_screen.dart';

/// Searches the family's records by name, category, type and field values.
///
/// Field values are decrypted on this device when the screen opens and kept
/// only in memory while it is open; nothing is sent to the server to search.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _query = TextEditingController();

  /// Decrypted values by record id; filled in as records are decrypted.
  final Map<String, Map<String, String>> _values = {};
  bool _decrypting = true;

  @override
  void initState() {
    super.initState();
    _decryptAll();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _decryptAll() async {
    final state = context.read<AppState>();
    for (final record in List.of(state.records)) {
      try {
        final values = await state.decryptRecord(record);
        if (!mounted) return;
        // Show matches as soon as each record is readable.
        setState(() => _values[record.id] = values);
      } catch (_) {
        // Still searchable by name, category and type.
      }
    }
    if (mounted) setState(() => _decrypting = false);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final query = _query.text.trim();
    final hits = searchRecords<Record>(query, [
      for (final record in state.records)
        SearchEntry(
          item: record,
          title: record.title,
          category: state.categoryName(record.category),
          subtype: record.subtype,
          values: _values[record.id] ?? const {},
        ),
    ]);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Search records, numbers, names…',
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(_query.clear),
                  ),
          ),
        ),
      ),
      body: Column(
        children: [
          if (_decrypting) const LinearProgressIndicator(minHeight: 2),
          Expanded(child: _results(query, hits)),
        ],
      ),
    );
  }

  Widget _results(String query, List<SearchHit<Record>> hits) {
    if (query.isEmpty) {
      return const _Message(
        icon: Icons.search,
        text: 'Search by record name, category, or any detail — a policy '
            'number, PIN code, bank or person.\n\nSearching happens on this '
            'device; your details are never sent anywhere to search.',
      );
    }
    if (hits.isEmpty) {
      return _Message(
        icon: Icons.search_off,
        text: _decrypting
            ? 'No matches yet — still reading your records…'
            : 'No records match "$query".',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: hits.length,
      separatorBuilder: (_, __) => const Divider(height: 1, indent: 72),
      itemBuilder: (context, index) => _HitTile(hit: hits[index]),
    );
  }
}

class _HitTile extends StatelessWidget {
  const _HitTile({required this.hit});

  final SearchHit<Record> hit;

  @override
  Widget build(BuildContext context) {
    final record = hit.item;
    final state = context.read<AppState>();
    final field = hit.matchedField;
    return ListTile(
      leading: Container(
        height: 40,
        width: 40,
        decoration: BoxDecoration(
          color: const Color(0xFFEFF4FC),
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Icon(Icons.folder_outlined,
            color: TijoriTheme.accent, size: 20),
      ),
      title: Text(
        record.title.isEmpty ? record.subtype : record.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${state.categoryName(record.category)} · ${record.subtype}'),
          if (field != null)
            Text(
              '${field.key}: ${field.value}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: TijoriTheme.accent),
            ),
        ],
      ),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => RecordDetailScreen(record: record),
      )),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: TijoriTheme.muted),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: TijoriTheme.muted),
            ),
          ],
        ),
      ),
    );
  }
}
