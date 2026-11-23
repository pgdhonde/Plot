import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/record_tags.dart';
import '../state/app_state.dart';
import '../theme.dart';
import 'tijori_ui.dart';

/// A tag as a small pill; [onRemove] adds a ×.
class TagPill extends StatelessWidget {
  const TagPill(this.tag, {super.key, this.onRemove, this.selected = false});

  final String tag;
  final VoidCallback? onRemove;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(10, 4, onRemove == null ? 10 : 4, 4),
      decoration: BoxDecoration(
        color: selected ? const Color(0xFF2F5BC2) : const Color(0xFFEFF2FF),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.sell_outlined,
              size: 12,
              color: selected ? Colors.white : const Color(0xFF3754BF)),
          const SizedBox(width: 4),
          Flexible(
            child: Text(tag,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : const Color(0xFF3754BF))),
          ),
          if (onRemove != null)
            InkWell(
              onTap: onRemove,
              customBorder: const CircleBorder(),
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Icon(Icons.close,
                    size: 14,
                    semanticLabel: 'Remove $tag',
                    color: const Color(0xFF3754BF)),
              ),
            ),
        ],
      ),
    );
  }
}

/// "Tags" on a record's page: the record's tags, and for its owner adding
/// and removing them.
class RecordTagsCard extends StatelessWidget {
  const RecordTagsCard({
    super.key,
    required this.tags,
    required this.canEdit,
    required this.onChanged,
  });

  final List<String> tags;
  final bool canEdit;
  final Future<void> Function(List<String> tags) onChanged;

  Future<void> _add(BuildContext context) async {
    final known = await context.read<AppState>().familyTags();
    if (!context.mounted) return;
    final have = {for (final t in tags) tagKey(t)};
    final offers = allTags([known, tagSuggestions])
        .where((t) => !have.contains(tagKey(t)))
        .toList();
    final tag = await showDialog<String>(
      context: context,
      builder: (_) => _AddTagDialog(offers: offers),
    );
    final clean = tag == null ? null : cleanTag(tag);
    if (clean == null || have.contains(tagKey(clean))) return;
    await onChanged([...tags, clean]);
  }

  @override
  Widget build(BuildContext context) {
    final full = tags.length >= maxTagsPerRecord;
    return Surface(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.sell_outlined, size: 18, color: TijoriTheme.muted),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Tags',
                    style:
                        TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
              ),
              if (canEdit && !full)
                TextButton.icon(
                  key: const Key('add-tag'),
                  onPressed: () => _add(context),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add tag'),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (tags.isEmpty)
            Text(
              canEdit
                  ? 'Add your own labels, like "Monetise" or "Renew", to find '
                      'this again from Kya Hai.'
                  : 'No tags.',
              style: const TextStyle(color: TijoriTheme.muted, fontSize: 12.5),
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in tags)
                  TagPill(t,
                      onRemove: canEdit
                          ? () => onChanged([
                                for (final x in tags)
                                  if (tagKey(x) != tagKey(t)) x,
                              ])
                          : null),
              ],
            ),
          if (canEdit && full)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('$maxTagsPerRecord tags is the most for one record.',
                  style: TextStyle(color: TijoriTheme.muted, fontSize: 12)),
            ),
        ],
      ),
    );
  }
}

class _AddTagDialog extends StatefulWidget {
  const _AddTagDialog({required this.offers});
  final List<String> offers;

  @override
  State<_AddTagDialog> createState() => _AddTagDialogState();
}

class _AddTagDialogState extends State<_AddTagDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = tagKey(_text.text);
    final offers = [
      for (final t in widget.offers)
        if (q.isEmpty || tagKey(t).contains(q)) t,
    ];
    return AlertDialog(
      scrollable: true,
      title: const Text('Add a tag'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('tag-text'),
            controller: _text,
            autofocus: true,
            maxLength: maxTagLength,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Tag',
              hintText: 'e.g. Monetise',
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (v) => Navigator.pop(context, v),
          ),
          if (offers.isNotEmpty) ...[
            const SizedBox(height: 4),
            const Text('Or pick one',
                style: TextStyle(color: TijoriTheme.muted, fontSize: 12.5)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in offers)
                  ActionChip(
                    label: Text(t),
                    onPressed: () => Navigator.pop(context, t),
                  ),
              ],
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        FilledButton(
          onPressed: cleanTag(_text.text) == null
              ? null
              : () => Navigator.pop(context, _text.text),
          child: const Text('Add'),
        ),
      ],
    );
  }
}
