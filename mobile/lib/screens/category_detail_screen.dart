import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/bank_badges.dart';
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
import '../widgets/record_form.dart';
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

  /// The search box, opened from the header.
  bool _searching = false;

  /// Decrypted values, documents and shares per record (loaded in the
  /// background; missing until known).
  final _values = <String, Map<String, String>>{};
  final _docs = <String, int>{};
  final _shares = <String, int>{};

  static const _all = 'All';

  /// The "Shared" chip: records others shared with me.
  static const _sharedOnly = '\u0000shared';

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
        _searching = false;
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
    final anyShared = views.any((v) => v.shared);
    if (_whose == _sharedOnly && !anyShared) _whose = _all;
    if (_whose != _all && _whose != _sharedOnly && !people.containsKey(_whose)) {
      _whose = _all;
    }
    // Short names on the chips ("Asha"), unless two would look the same.
    final short = {for (final k in whoseOptions) k: _shortName(people[k]!)};
    final clash = short.values.toSet().length < short.length;
    String chipLabel(String k) => clash ? people[k]! : short[k]!;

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
                (v.place ?? '').toLowerCase().contains(query) ||
                v.tags.any((t) => tagKey(t).contains(query)) ||
                v.record.subtype.toLowerCase().contains(query)) &&
            (_whose == _all ||
                (_whose == _sharedOnly ? v.shared : v.person.key == _whose)) &&
            (_tag == null || v.tags.any((t) => tagKey(t) == _tag)))
          v,
    ]
      // Those needing attention first, then the lowest readiness.
      ..sort((a, b) => a.needsAttention != b.needsAttention
          ? (a.needsAttention ? -1 : 1)
          : a.score.compareTo(b.score));
    final attention = views.where((v) => v.needsAttention).length;
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final accent = pillar?.color ?? TijoriTheme.accent;

    void addRecord() => Navigator.of(context).push(
          MaterialPageRoute(
              builder: (_) => AddRecordScreen(category: category)),
        );

    final filters = SingleChildScrollView(
      key: const Key('category-people'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _Chip(
            label: 'All',
            selected: _whose == _all,
            onTap: () => setState(() => _whose = _all),
          ),
          for (final k in whoseOptions)
            _Chip(
              label: chipLabel(k),
              icon: Icons.person_outline,
              tooltip: people[k],
              selected: _whose == k,
              onTap: () => setState(() => _whose = k),
            ),
          if (anyShared)
            _Chip(
              label: 'Shared',
              icon: Icons.people_outline,
              selected: _whose == _sharedOnly,
              onTap: () => setState(() => _whose = _sharedOnly),
            ),
          if (tagList.isNotEmpty) ...[
            Container(
              width: 1,
              height: 26,
              margin: const EdgeInsets.only(right: 8),
              color: _line,
            ),
            // "Tags ▾": the menu lists each tag with how many records have it.
            PopupMenuButton<String?>(
              key: const Key('category-tags'),
              tooltip: 'Filter by tag',
              onSelected: (k) => setState(() => _tag = k),
              itemBuilder: (_) => [
                const PopupMenuItem<String?>(
                    value: null, child: Text('All tags')),
                for (final k in tagList)
                  PopupMenuItem<String?>(
                    value: k,
                    child: Text('${tagNames[k]} · ${tagCounts[k] ?? 0}'),
                  ),
              ],
              child: _ChipLook(
                label: _tag == null ? 'Tags' : tagNames[_tag] ?? 'Tags',
                icon: Icons.sell_outlined,
                trailing: Icons.arrow_drop_down,
                selected: _tag != null,
              ),
            ),
          ],
        ],
      ),
    );

    return Scaffold(
      backgroundColor: const Color(0xFFF6F8FD),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF6F8FD),
        surfaceTintColor: Colors.transparent,
        toolbarHeight: 76,
        titleSpacing: 0,
        title: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Icon(
                  ConnectedInformationRegistry.iconForCategory(category.icon),
                  color: accent,
                  size: 26),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (pillar?.name ?? 'Family').toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11,
                        letterSpacing: 0.6,
                        fontWeight: FontWeight.w600,
                        color: TijoriTheme.muted),
                  ),
                  Text(category.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                          color: TijoriTheme.ink)),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            key: const Key('category-search-toggle'),
            tooltip: 'Search records',
            icon: const Icon(Icons.search, size: 26),
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) _search.clear();
            }),
          ),
          const SizedBox(width: 6),
          _AddButton(onPressed: addRecord),
          const SizedBox(width: 14),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
            wide ? 24 : 14, 6, wide ? 24 : 14, 96),
        children: [
          ContentWidth(
            max: 1440,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_searching) ...[
                  TextField(
                    controller: _search,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                      prefixIcon: const Icon(Icons.search, size: 20),
                      hintText: 'Search records',
                      suffixIcon: IconButton(
                        tooltip: 'Close search',
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: () => setState(() {
                          _search.clear();
                          _searching = false;
                        }),
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(30),
                        borderSide: const BorderSide(color: _line),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(30),
                        borderSide: const BorderSide(color: _line),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (views.isNotEmpty) filters,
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
                if (views.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      [
                        shown.length == views.length
                            ? '${views.length} '
                                '${views.length == 1 ? 'record' : 'records'}'
                            : '${shown.length} of ${views.length} records',
                        if (attention > 0)
                          '$attention need${attention == 1 ? 's' : ''} '
                              'attention',
                      ].join(' · '),
                      style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: TijoriTheme.muted),
                    ),
                  ),
                const SizedBox(height: 12),
                if (views.isEmpty)
                  const _Empty(
                    title: 'No records here yet',
                    line: 'Add basic information first; connect documents '
                        'later.',
                  )
                else if (shown.isEmpty)
                  const _Empty(
                    title: 'Nothing matches',
                    line: 'Try another search or clear the filters.',
                  )
                else
                  _CardGrid(
                    children: [
                      for (final v in shown)
                        _RecordCard(
                          view: v,
                          icon: ConnectedInformationRegistry.iconForCategory(
                              category.icon),
                          accent: accent,
                          onDetails: () => _openRecord(state, v),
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

  /// "Asha" from "Asha (Spouse)", "Rajesh" from "Rajesh Dhonde".
  static String _shortName(String label) {
    final name = label.split(' (').first.trim();
    final first = name.split(RegExp(r'\s+')).first;
    return first.isEmpty ? label : first;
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
      bank: r.category == 'bank' ? bankBadgeFor(values) : null,
      place: _placeOf(values),
    );
  }

  /// Where it is: the branch, city or address, as typed (one line).
  static String? _placeOf(Map<String, String>? values) {
    for (final f in const [
      'Branch',
      'City',
      'Address / location',
      'Location',
      'Address',
    ]) {
      final text = values?[f]?.trim() ?? '';
      if (text.isNotEmpty && text != AppState.unreadableValue) {
        return text.split('\n').first;
      }
    }
    return null;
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
    this.bank,
    this.place,
  });

  final Record record;

  /// The branch, city or address, when the record has one.
  final String? place;
  final String title;
  final String whose;

  /// A bank account's badge (the bank's short name), when known.
  final BankBadgeStyle? bank;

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

const _line = Color(0xFFDDE3F0);

/// A person chip ("All", "Asha", "Shared") at the top of the page.
class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.tooltip,
  });

  final String label;
  final IconData? icon;
  final String? tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final chip = Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(30),
          onTap: onTap,
          child: _ChipLook(label: label, icon: icon, selected: selected),
        ),
      ),
    );
    return tooltip == null || tooltip == label
        ? chip
        : Tooltip(message: tooltip!, child: chip);
  }
}

class _ChipLook extends StatelessWidget {
  const _ChipLook({
    required this.label,
    required this.selected,
    this.icon,
    this.trailing,
  });

  final String label;
  final IconData? icon;
  final IconData? trailing;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : TijoriTheme.ink;
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: icon == null ? 18 : 12, vertical: 9),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        gradient: selected
            ? const LinearGradient(
                colors: [Color(0xFF4F6BF5), Color(0xFF2F4FE0)])
            : null,
        color: selected ? null : Colors.white,
        border: selected ? null : Border.all(color: _line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 18, color: fg),
            const SizedBox(width: 6),
          ],
          Text(label,
              style: TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w600, color: fg)),
          if (trailing != null) Icon(trailing, size: 20, color: fg),
        ],
      ),
    );
  }
}

/// The blue "+" in the header: add a record here.
class _AddButton extends StatelessWidget {
  const _AddButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Add record',
      child: Container(
        width: 50,
        height: 50,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF7E8CFB), Color(0xFF3F5CF0)],
          ),
          boxShadow: const [
            BoxShadow(
                color: Color(0x333F5CF0), blurRadius: 14, offset: Offset(0, 6)),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: const Key('category-add'),
            borderRadius: BorderRadius.circular(16),
            onTap: onPressed,
            child: const Icon(Icons.add, color: Colors.white, size: 28),
          ),
        ),
      ),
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

/// One record: the bank's badge (or the category's icon), its name, kind
/// and place, whose it is, and the one thing to know about it.
class _RecordCard extends StatelessWidget {
  const _RecordCard({
    required this.view,
    required this.icon,
    required this.accent,
    required this.onDetails,
  });

  final _RecordView view;
  final IconData icon;
  final Color accent;
  final VoidCallback onDetails;

  @override
  Widget build(BuildContext context) {
    final v = view;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(
              color: Color(0x0F1F3C88), blurRadius: 18, offset: Offset(0, 6)),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('record-card-${v.record.id}'),
          borderRadius: BorderRadius.circular(22),
          onTap: onDetails,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (v.bank != null)
                      BankBadge(v.bank!, size: 46)
                    else
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(icon, color: accent, size: 24),
                      ),
                    const Spacer(),
                    const Icon(Icons.chevron_right_rounded,
                        color: TijoriTheme.ink),
                  ],
                ),
                const SizedBox(height: 10),
                Text(v.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 16,
                        height: 1.2,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                        color: TijoriTheme.ink)),
                if (v.record.subtype.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(v.record.subtype,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12.5, color: TijoriTheme.muted)),
                ],
                if (v.place case final place?) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.location_on_outlined,
                          size: 15, color: TijoriTheme.muted),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(place,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 12.5, color: TijoriTheme.muted)),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                _Person(
                    name: _CategoryDetailScreenState._shortName(v.whose),
                    shared: v.shared),
                if (_status(v) case final s?) ...[
                  const SizedBox(height: 8),
                  s,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The one thing to know: needs attention, open tasks, missing
  /// documents, or all up to date (once the documents are counted).
  static Widget? _status(_RecordView v) {
    if (v.needsAttention) {
      return const _Status('Needs attention', Icons.error,
          fg: Color(0xFFD9480F), bg: Color(0xFFFFF0E3));
    }
    if (v.openTasks > 0) {
      return _Status(
          '${v.openTasks} open ${v.openTasks == 1 ? 'task' : 'tasks'}',
          Icons.check,
          fg: const Color(0xFF2F4FE0),
          bg: const Color(0xFFEAEEFD));
    }
    if (v.shared || v.docs == null || v.docs! < 0) return null;
    return v.docs == 0
        ? const _Status('Documents missing', Icons.description_outlined,
            fg: Color(0xFF2F4FE0), bg: Color(0xFFEAEEFD))
        : const _Status('All up to date', Icons.check,
            fg: Color(0xFF2B8A3E), bg: Color(0xFFE6F6EA));
  }
}

/// Whose it is: initials in a circle, then the name. Records shared with
/// me say so.
class _Person extends StatelessWidget {
  const _Person({required this.name, required this.shared});

  final String name;
  final bool shared;

  static const _colors = [
    Color(0xFF3F5CF0),
    Color(0xFF1FA463),
    Color(0xFFD9480F),
    Color(0xFF7B4FE0),
    Color(0xFF0C8599),
    Color(0xFFC2255C),
  ];

  @override
  Widget build(BuildContext context) {
    final letter = name.isEmpty ? '?' : name.characters.first.toUpperCase();
    final color = _colors[name.hashCode.abs() % _colors.length];
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
      decoration: BoxDecoration(
        color: const Color(0xFFF2F4FA),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: color.withValues(alpha: 0.15),
            child: Text(letter,
                style: TextStyle(
                    fontSize: 11.5, fontWeight: FontWeight.w800, color: color)),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(shared ? '$name · Shared' : name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: TijoriTheme.ink)),
          ),
        ],
      ),
    );
  }
}

class _Status extends StatelessWidget {
  const _Status(this.text, this.icon, {required this.fg, required this.bg});

  final String text;
  final IconData icon;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(7, 6, 10, 6),
        decoration:
            BoxDecoration(color: bg, borderRadius: BorderRadius.circular(30)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: fg),
            const SizedBox(width: 4),
            Flexible(
              child: Text(text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600, color: fg)),
            ),
          ],
        ),
      );
}

/// Cards two to a row on a phone, up to four on a wide screen; cards in a
/// row share the tallest one's height.
class _CardGrid extends StatelessWidget {
  const _CardGrid({required this.children});

  final List<Widget> children;

  static const _gap = 12.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final columns = w >= 1180
          ? 4
          : w >= 860
              ? 3
              : w >= 300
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
