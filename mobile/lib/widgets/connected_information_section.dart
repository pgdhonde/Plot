import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/connected_information_registry.dart';
import '../models/models.dart';
import '../models/record_link_models.dart';
import '../screens/add_connected_record_screen.dart';
import '../screens/record_detail_screen.dart';
import '../state/app_state.dart';
import 'share_widgets.dart';

class ConnectedInformationSection extends StatefulWidget {
  const ConnectedInformationSection({
    super.key,
    required this.record,
  });

  final Record record;

  @override
  State<ConnectedInformationSection> createState() =>
      _ConnectedInformationSectionState();
}

class _ConnectedInformationSectionState
    extends State<ConnectedInformationSection> {
  bool _loading = true;
  List<RecordLinkModel> _links = [];
  List<LinkCandidate> _candidates = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
      });
    }

    try {
      final state = context.read<AppState>();

      final links = await state.loadRecordLinks(widget.record.id);
      final candidates =
          await state.loadLinkCandidates(widget.record.id);

      if (!mounted) return;

      setState(() {
        _links = links;
        _candidates = candidates;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not load connected information: $e'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  List<_SavedConnection> _savedFor(ConnectedTopic topic) {
    final result = <_SavedConnection>[];

    for (final link in _links) {
      if (link.relationship != topic.relationship) continue;

      final otherId = link.otherRecordId(widget.record.id);

      LinkCandidate? candidate;
      for (final item in _candidates) {
        if (item.id == otherId) {
          candidate = item;
          break;
        }
      }

      result.add(
        _SavedConnection(
          link: link,
          candidate: candidate,
        ),
      );
    }

    return result;
  }

  /// Your saved records that could be linked for [topic]: same category,
  /// not already connected to this record. Matching type first.
  List<Record> _existingFor(ConnectedTopic topic) {
    final linked = {
      for (final l in _links) l.otherRecordId(widget.record.id),
    };
    final found = [
      for (final r in context.read<AppState>().records)
        if (r.category == topic.destinationCategory &&
            r.id != widget.record.id &&
            !linked.contains(r.id))
          r,
    ];
    found.sort((a, b) {
      final am = a.subtype == topic.destinationSubtype ? 0 : 1;
      final bm = b.subtype == topic.destinationSubtype ? 0 : 1;
      return am.compareTo(bm);
    });
    return found;
  }

  /// Something saved already fits this topic: offer to link it rather than
  /// typing it again. Returns true when handled (linked or cancelled).
  Future<bool> _offerExisting(ConnectedTopic topic) async {
    final existing = _existingFor(topic);
    if (existing.isEmpty) return false;
    final state = context.read<AppState>();
    final choice = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.75,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Text(
                  topic.label,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  'You already have ${existing.length == 1 ? 'one' : 'some'} '
                  'saved under ${state.categoryName(topic.destinationCategory)}'
                  '. Link it instead of typing the details again.',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ),
              for (final r in existing)
                ListTile(
                  leading: Icon(topic.icon),
                  title: Text(
                    r.title.isEmpty
                        ? state.categoryName(r.category)
                        : r.title,
                  ),
                  subtitle: Text(
                    [
                      if (r.subtype.isNotEmpty) r.subtype,
                      '${r.fields.length} '
                          '${r.fields.length == 1 ? 'detail' : 'details'}',
                    ].join(' · '),
                  ),
                  trailing: const Icon(Icons.link),
                  onTap: () => Navigator.pop(ctx, r),
                ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text('Enter new details'),
                onTap: () => Navigator.pop(ctx, 'new'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return true;
    if (choice == 'new') return false;
    if (choice is! Record) return true; // dismissed
    try {
      await state.createRecordLink(
        recordId: widget.record.id,
        targetRecordId: choice.id,
        relationship: topic.relationship,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("Couldn't link it. Try again."),
        ));
      }
      return true;
    }
    if (!mounted) return true;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Linked to '
          '${widget.record.title.isEmpty ? 'this record' : widget.record.title}'),
    ));
    await offerToShareConnected(
      context,
      source: widget.record,
      connected: choice,
      what: topic.label,
    );
    await _load();
    return true;
  }

  Future<void> _openTopic(ConnectedTopic topic) async {
    if (await _offerExisting(topic) || !mounted) return;
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AddConnectedRecordScreen(
          sourceRecord: widget.record,
          topic: topic,
        ),
      ),
    );

    if (created == true) {
      await _load();
    }
  }

  /// A topic with saved entries: open one of them, or add another.
  Future<void> _openSaved(
    ConnectedTopic topic,
    List<_SavedConnection> saved,
  ) async {
    final state = context.read<AppState>();
    final choice = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                topic.label,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            for (final item in saved)
              if (state.records
                  .where((r) => r.id == item.link.otherRecordId(widget.record.id))
                  .firstOrNull
                  case final record?)
                ListTile(
                  leading: Icon(topic.icon),
                  title: Text(
                    record.title.isEmpty
                        ? state.categoryName(record.category)
                        : record.title,
                  ),
                  subtitle: Text(
                    [state.categoryName(record.category), record.subtype]
                        .where((s) => s.isNotEmpty)
                        .join(' → '),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(ctx, record),
                ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: OutlinedButton.icon(
                onPressed: () => Navigator.pop(ctx, 'add'),
                icon: const Icon(Icons.add),
                label: const Text('Add another'),
              ),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'add') {
      await _openTopic(topic);
    } else if (choice is Record) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => RecordDetailScreen(record: choice)),
      );
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final topics = ConnectedInformationRegistry.topicsFor(
      widget.record.category,
      context.watch<AppState>().visibleCategories,
    );

    if (topics.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Kya Hai · Connected information',
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          'Add information that belongs to this asset. '
          'Each entry is also stored in its own category.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 14),
        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: CircularProgressIndicator(),
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: topics.length,
            // Fixed card height; wider screens (tablets, desktop) get more
            // columns rather than taller cards. Phones still show two.
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 240,
              // Icon, a two-line label and the footer, plus card padding.
              mainAxisExtent: 172,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemBuilder: (context, index) {
              final topic = topics[index];
              final saved = _savedFor(topic);

              return _TopicCard(
                topic: topic,
                saved: saved,
                onAdd: () => saved.isEmpty
                    ? _openTopic(topic)
                    : _openSaved(topic, saved),
              );
            },
          ),
      ],
    );
  }
}

class _TopicCard extends StatelessWidget {
  const _TopicCard({
    required this.topic,
    required this.saved,
    required this.onAdd,
  });

  final ConnectedTopic topic;
  final List<_SavedConnection> saved;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final hasSaved = saved.isNotEmpty;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onAdd,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(topic.icon, size: 21),
                  ),
                  const Spacer(),
                  if (hasSaved)
                    Icon(
                      Icons.check_circle,
                      color: Theme.of(context).colorScheme.primary,
                      size: 20,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                topic.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              if (hasSaved)
                Text(
                  saved.length == 1
                      ? (saved.first.candidate?.title.isNotEmpty == true
                          ? saved.first.candidate!.title
                          : '1 saved entry')
                      : '${saved.length} saved entries',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                )
              else
                Text(
                  '+ Add details',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SavedConnection {
  const _SavedConnection({
    required this.link,
    required this.candidate,
  });

  final RecordLinkModel link;
  final LinkCandidate? candidate;
}
