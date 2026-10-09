import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/connected_information_registry.dart';
import '../models/models.dart';
import '../models/record_link_models.dart';
import '../screens/add_connected_record_screen.dart';
import '../state/app_state.dart';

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

  Future<void> _openTopic(ConnectedTopic topic) async {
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

  @override
  Widget build(BuildContext context) {
    final topics = ConnectedInformationRegistry.topicsFor(
      widget.record.category,
      context.watch<AppState>().categories,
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
            gridDelegate:
                const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 1.08,
            ),
            itemBuilder: (context, index) {
              final topic = topics[index];
              final saved = _savedFor(topic);

              return _TopicCard(
                topic: topic,
                saved: saved,
                onAdd: () => _openTopic(topic),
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
