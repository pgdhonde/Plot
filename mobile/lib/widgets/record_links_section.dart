import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/relationship_rules.dart';
import '../models/models.dart';
import '../models/record_link_models.dart';
import '../state/app_state.dart';

class RecordLinksSection extends StatefulWidget {
  const RecordLinksSection({
    super.key,
    required this.record,
  });

  final Record record;

  @override
  State<RecordLinksSection> createState() => _RecordLinksSectionState();
}

class _RecordLinksSectionState extends State<RecordLinksSection> {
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

      final links = await state.loadRecordLinks(
        widget.record.id,
      );

      final candidates = await state.loadLinkCandidates(
        widget.record.id,
      );

      if (!mounted) {
        return;
      }

      setState(() {
        _links = links;
        _candidates = candidates;
      });
    } catch (e) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Unable to load record relationships: $e',
          ),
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

  LinkCandidate? _candidateById(
    String id,
  ) {
    for (final candidate in _candidates) {
      if (candidate.id == id) {
        return candidate;
      }
    }

    return null;
  }

  @override
  Widget build(
    BuildContext context,
  ) {
    return Card(
      margin: const EdgeInsets.symmetric(
        vertical: 12,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.hub_outlined,
                ),
                const SizedBox(
                  width: 10,
                ),
                Expanded(
                  child: Text(
                    'Linked To',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                IconButton(
                  tooltip: 'Add relationship',
                  onPressed: _loading ? null : _openAddLink,
                  icon: const Icon(
                    Icons.add,
                  ),
                ),
              ],
            ),
            const SizedBox(
              height: 8,
            ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(
                  child: CircularProgressIndicator(),
                ),
              )
            else if (_links.isEmpty)
              _emptyState()
            else
              ..._links.map(
                _buildLink,
              ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState() {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: _openAddLink,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          vertical: 14,
        ),
        child: Row(
          children: [
            Icon(
              Icons.add_link,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(
              width: 12,
            ),
            const Expanded(
              child: Text(
                'Connect this with another asset, account, person or service.',
              ),
            ),
            const Icon(
              Icons.chevron_right,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLink(
    RecordLinkModel link,
  ) {
    final otherId = link.otherRecordId(
      widget.record.id,
    );

    final candidate = _candidateById(
      otherId,
    );

    final outgoing = link.isOutgoing(
      widget.record.id,
    );

    final relationshipLabel = outgoing
        ? RelationshipRules.displayName(
            link.relationship,
          )
        : RelationshipRules.inverseDisplayName(
            link.relationship,
          );

    final title = candidate?.title.isNotEmpty == true
        ? candidate!.title
        : 'Linked record';

    final category = candidate?.category ?? '';

    return Padding(
      padding: const EdgeInsets.only(
        bottom: 8,
      ),
      child: Material(
        borderRadius: BorderRadius.circular(12),
        color: Theme.of(context).colorScheme.surfaceContainerLowest,
        child: ListTile(
          leading: CircleAvatar(
            child: Icon(
              _iconForCategory(
                category,
              ),
            ),
          ),
          title: Text(
            title,
          ),
          subtitle: Text(
            '$relationshipLabel'
            '${category.isEmpty ? '' : ' • ${_pretty(category)}'}',
          ),
          trailing: PopupMenuButton<String>(
            onSelected: (value) async {
              if (value == 'remove') {
                await _removeLink(
                  link,
                );
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'remove',
                child: Text(
                  'Remove link',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _removeLink(
    RecordLinkModel link,
  ) async {
    try {
      await context.read<AppState>().deleteRecordLink(
            recordId: widget.record.id,
            linkId: link.id,
          );

      await _load();
    } catch (e) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Unable to remove relationship: $e',
          ),
        ),
      );
    }
  }

  Future<void> _openAddLink() async {
    final candidates = _candidates;

    if (candidates.isEmpty) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Add another record first before creating a relationship.',
          ),
        ),
      );

      return;
    }

    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) {
        return AddRecordLinkSheet(
          sourceRecord: widget.record,
          candidates: candidates,
        );
      },
    );

    if (created == true) {
      await _load();
    }
  }

  IconData _iconForCategory(
    String category,
  ) {
    switch (category.toLowerCase()) {
      case 'property':
        return Icons.home_outlined;

      case 'loan':
        return Icons.account_balance_outlined;

      case 'insurance':
        return Icons.shield_outlined;

      case 'bank_account':
        return Icons.account_balance_wallet_outlined;

      case 'investment':
        return Icons.trending_up;

      case 'vehicle':
        return Icons.directions_car_outlined;

      case 'person':
        return Icons.person_outline;

      case 'service_provider':
        return Icons.handyman_outlined;

      default:
        return Icons.link_outlined;
    }
  }

  String _pretty(
    String value,
  ) {
    return value
        .replaceAll('_', ' ')
        .split(' ')
        .map(
          (word) => word.isEmpty
              ? word
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');
  }
}

// =============================================================================
// Add Relationship Sheet
// =============================================================================

class AddRecordLinkSheet extends StatefulWidget {
  const AddRecordLinkSheet({
    super.key,
    required this.sourceRecord,
    required this.candidates,
  });

  final Record sourceRecord;
  final List<LinkCandidate> candidates;

  @override
  State<AddRecordLinkSheet> createState() => _AddRecordLinkSheetState();
}

class _AddRecordLinkSheetState extends State<AddRecordLinkSheet> {
  LinkCandidate? _selected;
  RelationshipOption? _relationship;
  bool _saving = false;

  String _sourceRecordTitle() {
    final value = widget.sourceRecord.category
        .replaceAll('_', ' ')
        .trim();

    if (value.isEmpty) {
      return 'Current record';
    }

    return value
        .split(' ')
        .map(
          (word) => word.isEmpty
              ? word
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');
  }

  List<RelationshipOption> get _relationshipOptions {
    final selected = _selected;

    if (selected == null) {
      return const [];
    }

    return RelationshipRules.optionsFor(
      sourceCategory: widget.sourceRecord.category,
      targetCategory: selected.category,
    );
  }

  void _selectCandidate(
    LinkCandidate candidate,
  ) {
    final options = RelationshipRules.optionsFor(
      sourceCategory: widget.sourceRecord.category,
      targetCategory: candidate.category,
    );

    setState(() {
      _selected = candidate;
      _relationship = options.isNotEmpty
          ? options.first
          : null;
    });
  }

  Future<void> _save() async {
    final selected = _selected;
    final relationship = _relationship;

    if (selected == null || relationship == null) {
      return;
    }

    setState(() {
      _saving = true;
    });

    try {
      await context.read<AppState>().createRecordLink(
            recordId: widget.sourceRecord.id,
            targetRecordId: selected.id,
            relationship: relationship.value,
          );

      if (!mounted) {
        return;
      }

      Navigator.pop(
        context,
        true,
      );
    } catch (e) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.toString(),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (
        context,
        scrollController,
      ) {
        return Column(
          children: [
            const SizedBox(
              height: 10,
            ),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(99),
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                20,
                20,
                20,
                10,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Add Relationship',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      Navigator.pop(
                        context,
                      );
                    },
                    icon: const Icon(
                      Icons.close,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(
                  20,
                  8,
                  20,
                  30,
                ),
                children: [
                  Text(
                    _sourceRecordTitle(),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(
                    height: 6,
                  ),
                  Text(
                    'Select what this record is connected to.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(
                    height: 24,
                  ),
                  Text(
                    'Select record',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(
                    height: 10,
                  ),
                  ...widget.candidates.map(
                    (candidate) {
                      final selected = _selected?.id == candidate.id;

                      return Card(
                        child: ListTile(
                          onTap: () {
                            _selectCandidate(
                              candidate,
                            );
                          },
                          leading: Icon(
                            _categoryIcon(
                              candidate.category,
                            ),
                          ),
                          title: Text(
                            candidate.title.isNotEmpty
                                ? candidate.title
                                : _pretty(
                                    candidate.category,
                                  ),
                          ),
                          subtitle: Text(
                            _pretty(
                              candidate.category,
                            ),
                          ),
                          trailing: selected
                              ? Icon(
                                  Icons.check_circle,
                                  color: Theme.of(context).colorScheme.primary,
                                )
                              : null,
                        ),
                      );
                    },
                  ),
                  if (_selected != null) ...[
                    const SizedBox(
                      height: 24,
                    ),
                    Text(
                      'Relationship',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(
                      height: 10,
                    ),
                    RadioGroup<RelationshipOption>(
                      groupValue: _relationship,
                      onChanged: (value) {
                        setState(() {
                          _relationship = value;
                        });
                      },
                      child: Column(
                        children: _relationshipOptions
                            .map(
                              (option) => RadioListTile<RelationshipOption>(
                                value: option,
                                title: Text(
                                  option.label,
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ],
                  const SizedBox(
                    height: 30,
                  ),
                  FilledButton.icon(
                    onPressed: _selected == null ||
                            _relationship == null ||
                            _saving
                        ? null
                        : _save,
                    icon: const Icon(
                      Icons.add_link,
                    ),
                    label: Text(
                      _saving
                          ? 'Linking...'
                          : 'Create Relationship',
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  IconData _categoryIcon(
    String category,
  ) {
    switch (category.toLowerCase()) {
      case 'property':
        return Icons.home_outlined;

      case 'loan':
        return Icons.account_balance_outlined;

      case 'insurance':
        return Icons.shield_outlined;

      case 'bank_account':
        return Icons.account_balance_wallet_outlined;

      case 'investment':
        return Icons.trending_up;

      case 'vehicle':
        return Icons.directions_car_outlined;

      case 'person':
        return Icons.person_outline;

      case 'service_provider':
        return Icons.handyman_outlined;

      default:
        return Icons.category_outlined;
    }
  }

  String _pretty(
    String value,
  ) {
    return value
        .replaceAll('_', ' ')
        .split(' ')
        .map(
          (word) => word.isEmpty
              ? word
              : '${word[0].toUpperCase()}${word.substring(1)}',
        )
        .join(' ');
  }
}
