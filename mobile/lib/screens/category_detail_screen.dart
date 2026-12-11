import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/record_title.dart';
import '../core/features.dart';
import '../core/connected_information_registry.dart';
import '../core/life_pillars.dart';
import '../core/record_tags.dart';
import '../core/record_whose.dart';
import '../models/models.dart';
import '../models/share_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/active_filters.dart';
import '../widgets/activity_widgets.dart';
import '../widgets/record_form.dart';
import '../widgets/record_tags_card.dart' show TagPill;
import '../widgets/share_widgets.dart';
import '../widgets/tijori_ui.dart';
import 'add_record_screen.dart';
import 'record_detail_screen.dart';

const _attentionBelow = 50;

/// A category's inventory: every record in it as a card with whose it is,
/// its value, readiness, what to do next and who does it. Names and values
/// are decrypted on this device only.
class CategoryDetailScreen extends StatefulWidget {
  const CategoryDetailScreen(
      {super.key,
      required this.category,
      this.initialPerson,
      this.initialTag});
  final Category category;

  /// Opens already filtered to this person (from Kya Hai's filter).
  final WhosePerson? initialPerson;

  /// Opens already filtered to this tag (from Kya Hai's filter).
  final String? initialTag;

  @override
  State<CategoryDetailScreen> createState() => _CategoryDetailScreenState();
}

class _CategoryDetailScreenState extends State<CategoryDetailScreen> {
  final _search = TextEditingController();

  /// [_all] or a [WhosePerson.key].
  late String _whose = widget.initialPerson?.key ?? _all;

  /// Each record's "Belongs to" value, read on this device ('' when unset).
  final _belongs = <String, String>{};

  /// Each record's tags, read on this device.
  final _tags = <String, List<String>>{};

  /// The chosen tag's [tagKey]; null shows every record.
  late String? _tag =
      widget.initialTag == null ? null : tagKey(widget.initialTag!);
  String _attention = _all;
  String _sort = _sortAttention;

  /// Decrypted values, documents and shares per record (loaded in the
  /// background; missing until known).
  final _values = <String, Map<String, String>>{};
  final _docs = <String, int>{};
  final _shares = <String, int>{};

  static const _all = 'All';
  static const _needs = 'Needs attention';
  static const _ready = 'In good shape';
  static const _sortAttention = 'Attention first';
  static const _sortReady = 'Lowest readiness';
  static const _sortName = 'Name';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// One record at a time, so a long list doesn't flood the server. A
  /// count that can't be fetched shows as "–" rather than loading forever.
  Future<void> _load() async {
    final state = context.read<AppState>();
    final own = state.recordsForCategory(widget.category.id);
    // Whose each record is first (one small detail each, usually already
    // read by Kya Hai), so the person filter is right straight away.
    for (final r in [...own, ...state.sharedForCategory(widget.category.id)]) {
      if (!mounted) return;
      final who = await state.readRecordField(r, belongsToField);
      final tags = await state.readRecordField(r, tagsField);
      if (mounted) {
        setState(() {
          if (who != null) _belongs[r.id] = who;
          if (tags != null) _tags[r.id] = parseTags(tags);
        });
      }
    }
    for (final r in own) {
      if (!mounted) return;
      try {
        final values = await state.decryptRecord(r);
        if (mounted) setState(() => _values[r.id] = values);
      } catch (_) {
        // This device can't open the record: show it without the details.
      }
    }
    for (final r in own) {
      if (!mounted) return;
      var docs = -1, shares = -1;
      try {
        // Only the count: no need to open (decrypt) the files here.
        docs = (await state.api.get('/records/${r.id}/attachments') as List)
            .length;
      } catch (_) {}
      try {
        shares = (await state.loadRecordShares(r.id)).length;
      } catch (_) {}
      if (mounted) {
        setState(() {
          _docs[r.id] = docs;
          _shares[r.id] = shares;
        });
      }
    }
  }

  void _reset() => setState(() {
        _search.clear();
        _whose = _all;
        _tag = null;
        _attention = _all;
        _sort = _sortAttention;
      });

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final category = widget.category;
    final pillar = lifePillars
        .where((p) => p.categoryIds.contains(category.id))
        .firstOrNull;
    final resolver = WhoseResolver(
      myUserId: state.userId ?? '',
      myName: state.displayName,
      contacts: state.contacts,
    );
    final views = [
      for (final r in state.recordsForCategory(category.id))
        _view(state, r, resolver, shared: false),
      for (final r in state.sharedForCategory(category.id))
        _view(state, r, resolver, shared: true),
    ];
    // People with records here, plus the one chosen on Kya Hai (kept while
    // the records are still being read).
    final people = <String, String>{
      for (final v in views) v.person.key: v.person.label,
      if (widget.initialPerson case final p?) p.key: p.label,
    };
    final whoseOptions = people.keys.toList()
      ..sort((a, b) => a == 'me'
          ? -1
          : b == 'me'
              ? 1
              : people[a]!.toLowerCase().compareTo(people[b]!.toLowerCase()));
    if (_whose != _all && !people.containsKey(_whose)) _whose = _all;

    // This category's tags, with how many records carry each.
    final tagCounts = <String, int>{};
    final tagNames = <String, String>{};
    for (final v in views) {
      for (final t in v.tags) {
        tagCounts[tagKey(t)] = (tagCounts[tagKey(t)] ?? 0) + 1;
        tagNames.putIfAbsent(tagKey(t), () => t);
      }
    }
    if (widget.initialTag case final t? when !tagNames.containsKey(tagKey(t))) {
      tagNames[tagKey(t)] = t; // still being read
    }
    final tagList = tagNames.keys.toList()..sort();

    final query = _search.text.trim().toLowerCase();
    final shown = [
      for (final v in views)
        if ((query.isEmpty ||
                v.title.toLowerCase().contains(query) ||
                v.whose.toLowerCase().contains(query) ||
                v.tags.any((t) => tagKey(t).contains(query)) ||
                v.record.subtype.toLowerCase().contains(query)) &&
            (_whose == _all || v.person.key == _whose) &&
            (_tag == null || v.tags.any((t) => tagKey(t) == _tag)) &&
            (_attention == _all || (_attention == _needs) == v.needsAttention))
          v,
    ]..sort(switch (_sort) {
        _sortName => (a, b) =>
            a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        _sortReady => (a, b) => a.score.compareTo(b.score),
        _ => (a, b) => a.needsAttention != b.needsAttention
            ? (a.needsAttention ? -1 : 1)
            : a.score.compareTo(b.score),
      });
    final attention = views.where((v) => v.needsAttention).length;
    final filtered = query.isNotEmpty ||
        _whose != _all ||
        _tag != null ||
        _attention != _all ||
        _sort != _sortAttention;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final accent = pillar?.color ?? TijoriTheme.accent;

    void addRecord() => Navigator.of(context).push(
          MaterialPageRoute(
              builder: (_) => AddRecordScreen(category: category)),
        );
    void toDashboard() =>
        Navigator.of(context).popUntil((route) => route.isFirst);

    final search = TextField(
      controller: _search,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(
        isDense: true,
        prefixIcon: Icon(Icons.search, size: 20),
        hintText: 'Search records',
      ),
    );
    final whoseFilter = _Filter(
      label: 'Whose',
      value: _whose,
      options: [_all, ...whoseOptions],
      labels: people,
      onChanged: (v) => setState(() => _whose = v),
    );
    final attentionFilter = _Filter(
      label: 'Attention',
      value: _attention,
      options: const [_all, _needs, _ready],
      onChanged: (v) => setState(() => _attention = v),
    );
    final sortFilter = _Filter(
      label: 'Sort',
      value: _sort,
      options: const [
        _sortAttention,
        if (readinessEnabled) _sortReady,
        _sortName,
      ],
      onChanged: (v) => setState(() => _sort = v),
    );
    final reset = OutlinedButton(
      onPressed: filtered ? _reset : null,
      child: const Text('Reset'),
    );
    // "Tags: [All] [Monetise · 2] [Sell · 1]": tap one to show only those.
    final tagRow = tagList.isEmpty
        ? null
        : Wrap(
            key: const Key('category-tags'),
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('Tags',
                  style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                      color: TijoriTheme.muted)),
              const SizedBox(width: 2),
              ChoiceChip(
                label: const Text('All'),
                selected: _tag == null,
                onSelected: (_) => setState(() => _tag = null),
              ),
              for (final k in tagList)
                ChoiceChip(
                  avatar: const Icon(Icons.sell_outlined, size: 14),
                  label: Text('${tagNames[k]} · ${tagCounts[k] ?? 0}'),
                  selected: _tag == k,
                  onSelected: (on) => setState(() => _tag = on ? k : null),
                ),
            ],
          );

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: wide ? 76 : kToolbarHeight,
        titleSpacing: 0,
        title: Row(
          children: [
            IconTile(
              ConnectedInformationRegistry.iconForCategory(category.icon),
              size: wide ? 46 : 36,
              bg: accent.withValues(alpha: 0.1),
              fg: accent,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${pillar?.name ?? 'Family'} · family information'
                        .toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 9.5,
                        letterSpacing: 0.8,
                        fontWeight: FontWeight.w800,
                        color: TijoriTheme.muted),
                  ),
                  Text(category.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: wide ? 22 : 17,
                          fontWeight: FontWeight.w800)),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (wide) ...[
            _HeaderButton(
                icon: Icons.arrow_back,
                label: 'Dashboard',
                onPressed: toDashboard,
                primary: true),
            const SizedBox(width: 8),
            _HeaderButton(
                icon: Icons.add, label: 'Add record', onPressed: addRecord),
            const SizedBox(width: 16),
          ],
        ],
      ),
      floatingActionButton: wide
          ? null
          : FloatingActionButton.extended(
              onPressed: addRecord,
              icon: const Icon(Icons.add),
              label: const Text('Add record'),
            ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
            wide ? 24 : 16, wide ? 20 : 14, wide ? 24 : 16, 96),
        children: [
          ContentWidth(
            max: 1440,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text.rich(
                  TextSpan(
                    text: '${category.name} inventory  ',
                    style: TextStyle(
                        fontSize: wide ? 22 : 19,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        color: TijoriTheme.ink),
                    children: [
                      TextSpan(
                        text: '${shown.length} shown · '
                            '$attention need${attention == 1 ? 's' : ''} '
                            'attention',
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0,
                            color: TijoriTheme.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text('Kinds: ${category.types.take(4).join(' · ')}',
                    style: const TextStyle(
                        fontSize: 12, color: TijoriTheme.muted)),
                if (views.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  if (wide)
                    Row(
                      children: [
                        Expanded(flex: 3, child: search),
                        const SizedBox(width: 10),
                        Expanded(flex: 2, child: whoseFilter),
                        const SizedBox(width: 10),
                        Expanded(flex: 2, child: attentionFilter),
                        const SizedBox(width: 10),
                        Expanded(flex: 2, child: sortFilter),
                        const SizedBox(width: 10),
                        reset,
                      ],
                    )
                  else ...[
                    search,
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(child: whoseFilter),
                        const SizedBox(width: 8),
                        Expanded(child: attentionFilter),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(child: sortFilter),
                        const SizedBox(width: 8),
                        reset,
                      ],
                    ),
                  ],
                  if (tagRow != null) ...[
                    const SizedBox(height: 12),
                    tagRow,
                  ],
                  ActiveFilters(
                    filters: [
                      if (_whose != _all && people[_whose] != null)
                        ActiveFilter('Family: ${people[_whose]}',
                            () => setState(() => _whose = _all)),
                      if (_tag != null && tagNames[_tag] != null)
                        ActiveFilter('Tag: ${tagNames[_tag]}',
                            () => setState(() => _tag = null)),
                    ],
                    onClearAll: _reset,
                  ),
                ],
                const SizedBox(height: 16),
                if (views.isEmpty)
                  const _Empty(
                    title: 'No records here yet',
                    line: 'Add basic information first; connect documents '
                        'later.',
                  )
                else if (shown.isEmpty)
                  const _Empty(
                    title: 'Nothing matches',
                    line: 'Try another search or reset the filters.',
                  )
                else
                  _CardGrid(
                    children: [
                      for (final v in shown)
                        _RecordCard(
                          view: v,
                          familyName: state.activeFamily?.name ?? '',
                          onDetails: () => _openRecord(state, v),
                          onTask: v.shared
                              ? null
                              : () => showActivityEditor(context,
                                  recordId: v.record.id),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  _RecordView _view(AppState state, Record r, WhoseResolver resolver,
      {required bool shared}) {
    final values = _values[r.id];
    final person = resolver.resolve(
      ownerUserId: r.ownerUserId,
      ownerName: r.ownerName,
      belongsTo: _belongs[r.id] ?? values?[belongsToField] ?? '',
    );
    final readiness = state.readiness.forRecord(r);
    final open = [
      for (final a in state.activities)
        if (a.recordId == r.id && !a.isDone) a,
    ]..sort(
        (a, b) => (a.due ?? DateTime(9999)).compareTo(b.due ?? DateTime(9999)));
    final whose = person.isMe
        ? (state.displayName.isEmpty ? 'You' : state.displayName)
        : person.label;
    String? value;
    for (final f in valueFieldsByCategory[r.category] ?? const <String>[]) {
      value = formatAmount(values?[f]);
      if (value != null) break;
    }
    final now = DateTime.now();
    final overdue = open.any((a) => a.due != null && a.due!.isBefore(now));
    final next = open.firstOrNull;
    return _RecordView(
      record: r,
      title: recordTitle(r, categoryName: widget.category.name, values: values),
      whose: whose,
      person: person,
      tags: _tags[r.id] ?? parseTags(values?[tagsField]),
      value: value,
      score: readiness.score,
      gaps: readiness.missing.length,
      openTasks: open.length,
      // Without readiness, only an overdue task needs attention.
      needsAttention:
          (readinessEnabled && readiness.score < _attentionBelow) ||
              overdue,
      todo: next != null
          ? (next.readable && next.title.isNotEmpty ? next.title : 'Open task')
          : readiness.missing.isNotEmpty
              ? 'Add ${readiness.missing.first.label.toLowerCase()}'
              : 'Nothing pending',
      doer: next != null && next.assigneeName.isNotEmpty
          ? next.assigneeName
          : whose,
      docs: _docs[r.id],
      sharedWith: _shares[r.id],
      shared: shared,
    );
  }

  void _openRecord(AppState state, _RecordView v) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => v.shared
          ? SharedRecordScreen(
              item: SharedWithMeItem.fromRecord(
                v.record,
                familyName: state.activeFamily?.name ?? '',
              ),
            )
          : RecordDetailScreen(record: v.record),
    ));
  }
}

/// "₹18.0L" style for a typed amount; the text as typed when it isn't a
/// number (if short); null when empty.
String? formatAmount(String? raw) {
  final text = raw?.trim() ?? '';
  if (text.isEmpty || text == AppState.unreadableValue) return null;
  final digits =
      text.replaceAll(RegExp(r'[₹,\s]|rs\.?|inr', caseSensitive: false), '');
  final n = double.tryParse(digits);
  if (n == null) return text.length <= 16 ? text : null;
  if (n >= 1e7) return '₹${(n / 1e7).toStringAsFixed(2)}Cr';
  if (n >= 1e5) return '₹${(n / 1e5).toStringAsFixed(1)}L';
  final whole = n.round().toString();
  // Indian grouping: 12,34,567.
  if (whole.length <= 3) return '₹$whole';
  final last3 = whole.substring(whole.length - 3);
  var rest = whole.substring(0, whole.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '₹${parts.join(',')},$last3';
}

class _RecordView {
  const _RecordView({
    required this.record,
    required this.title,
    required this.whose,
    required this.person,
    required this.tags,
    required this.value,
    required this.score,
    required this.gaps,
    required this.openTasks,
    required this.needsAttention,
    required this.todo,
    required this.doer,
    required this.docs,
    required this.sharedWith,
    required this.shared,
  });

  final Record record;
  final String title;
  final String whose;

  /// Whose it is, for the filter (same people as Kya Hai's filter).
  final WhosePerson person;

  /// The record's own tags.
  final List<String> tags;
  final String? value;
  final int score;
  final int gaps;
  final int openTasks;
  final bool needsAttention;
  final String todo;
  final String doer;
  final int? docs;
  final int? sharedWith;

  /// Someone else's record shared with me.
  final bool shared;
}

class _Filter extends StatelessWidget {
  const _Filter({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.labels = const {},
  });

  final String label;
  final String value;
  final List<String> options;
  final ValueChanged<String> onChanged;

  /// What to show for an option, when it differs from the option itself.
  final Map<String, String> labels;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String>(
      // Re-created when the value changes (e.g. Reset).
      key: ValueKey(value),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(isDense: true, labelText: label),
      items: [
        for (final o in options)
          DropdownMenuItem(
            value: o,
            child: Text(labels[o] ?? o,
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (v) => onChanged(v ?? _CategoryDetailScreenState._all),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.title, required this.line});

  final String title;
  final String line;

  @override
  Widget build(BuildContext context) {
    return Surface(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(line, style: const TextStyle(color: TijoriTheme.muted)),
        ],
      ),
    );
  }
}

class _RecordCard extends StatelessWidget {
  const _RecordCard({
    required this.view,
    required this.familyName,
    required this.onDetails,
    required this.onTask,
  });

  final _RecordView view;
  final String familyName;
  final VoidCallback onDetails;
  final VoidCallback? onTask;

  static const _low = Color(0xFFC0563F);
  static const _mid = Color(0xFFD08A1E);
  static const _good = Color(0xFF2B8A3E);

  @override
  Widget build(BuildContext context) {
    final v = view;
    final scoreColor = v.score < _attentionBelow
        ? _low
        : v.score < 80
            ? _mid
            : _good;
    return Surface(
      radius: 18,
      padding: const EdgeInsets.all(16),
      borderColor:
          v.needsAttention ? const Color(0xFFF1D3CB) : TijoriTheme.line,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  familyName.isEmpty ? 'Family' : '$familyName family',
                  style:
                      const TextStyle(fontSize: 11.5, color: TijoriTheme.muted),
                ),
              ),
              if (readinessEnabled)
                Text('${v.score}%',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: scoreColor)),
            ],
          ),
          const SizedBox(height: 6),
          Text(v.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  color: TijoriTheme.ink)),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  [
                    v.whose,
                    if (v.record.subtype.isNotEmpty) v.record.subtype,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(fontSize: 12.5, color: TijoriTheme.muted),
                ),
              ),
              if (v.value != null)
                Text(v.value!,
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: TijoriTheme.ink)),
            ],
          ),
          if (readinessEnabled) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: v.score / 100,
                minHeight: 6,
                color: scoreColor,
                backgroundColor: const Color(0xFFEDEFF5),
              ),
            ),
          ],
          if (v.tags.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final t in v.tags) TagPill(t)],
            ),
          ],
          if (v.needsAttention || v.openTasks > 0 || v.shared) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (v.needsAttention)
                  const _Tag('Needs attention',
                      fg: Color(0xFFB0412A), bg: Color(0xFFFCEBE7)),
                if (v.openTasks > 0)
                  _Tag(
                      '${v.openTasks} open ${v.openTasks == 1 ? 'task' : 'tasks'}',
                      fg: const Color(0xFF9A6200),
                      bg: const Color(0xFFFFF4DF)),
                if (v.shared)
                  const _Tag('Shared with you',
                      fg: Color(0xFF2F5BC2), bg: Color(0xFFE9EFFE)),
              ],
            ),
          ],
          // Cards in a row share a height: line up the lower halves.
          const Spacer(),
          const Divider(height: 22, color: TijoriTheme.line),
          _Line('Kya Karna Hai', v.todo),
          const SizedBox(height: 4),
          _Line('Kaun Karega', v.doer),
          const SizedBox(height: 12),
          Row(
            children: [
              _Stat(Icons.folder_outlined, v.shared ? '–' : _n(v.docs), 'Docs'),
              const SizedBox(width: 6),
              if (readinessEnabled) ...[
                _Stat(Icons.track_changes, '${v.score}%', 'Ready'),
                const SizedBox(width: 6),
              ],
              _Stat(Icons.group_outlined, v.shared ? '–' : _n(v.sharedWith),
                  'Shared'),
              const SizedBox(width: 6),
              if (readinessEnabled)
                _Stat(Icons.flag_outlined, '${v.gaps}', 'Gaps')
              else
                _Stat(Icons.task_alt, '${v.openTasks}', 'Tasks'),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: onDetails,
                  child: const Text('View details ↗'),
                ),
              ),
              if (onTask != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onTask,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Task'),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  static String _n(int? n) => n == null
      ? '…'
      : n < 0
          ? '–'
          : '$n';
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, {required this.fg, required this.bg});

  final String text;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration:
            BoxDecoration(color: bg, borderRadius: BorderRadius.circular(7)),
        child: Text(text,
            style: TextStyle(
                fontSize: 11, fontWeight: FontWeight.w700, color: fg)),
      );
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.text);

  final String label;
  final String text;

  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(
          children: [
            TextSpan(
                text: '$label  ',
                style: const TextStyle(
                    fontWeight: FontWeight.w800, color: TijoriTheme.ink)),
            TextSpan(
                text: text, style: const TextStyle(color: TijoriTheme.muted)),
          ],
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12.5),
      );
}

class _Stat extends StatelessWidget {
  const _Stat(this.icon, this.value, this.label);

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFF7F8FC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: TijoriTheme.line),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 13, color: TijoriTheme.accent),
                  const SizedBox(width: 3),
                  Text(value,
                      style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w800)),
                ],
              ),
              const SizedBox(height: 2),
              Text(label,
                  style:
                      const TextStyle(fontSize: 10, color: TijoriTheme.muted)),
            ],
          ),
        ),
      );
}

/// Cards in as many columns as fit (one on a phone, up to four on a wide
/// screen); cards in a row share the tallest one's height.
class _CardGrid extends StatelessWidget {
  const _CardGrid({required this.children});

  final List<Widget> children;

  static const _gap = 14.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final columns = w >= 1180
          ? 4
          : w >= 860
              ? 3
              : w >= 560
                  ? 2
                  : 1;
      final rows = <Widget>[];
      for (var i = 0; i < children.length; i += columns) {
        final row = children.skip(i).take(columns).toList();
        rows.add(Padding(
          padding: const EdgeInsets.only(bottom: _gap),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = 0; j < columns; j++) ...[
                  if (j > 0) const SizedBox(width: _gap),
                  Expanded(child: j < row.length ? row[j] : const SizedBox()),
                ],
              ],
            ),
          ),
        ));
      }
      return Column(children: rows);
    });
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        backgroundColor: primary ? const Color(0xFFE9F1FF) : Colors.white,
        side: BorderSide(
            color: primary ? const Color(0xFFB5CCF5) : TijoriTheme.line),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      icon: Icon(icon, size: 18),
      label: Text(label, style: const TextStyle(fontWeight: FontWeight.w800)),
    );
  }
}
