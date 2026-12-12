import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/features.dart';
import '../core/connected_information_registry.dart';
import '../core/life_pillars.dart';
import '../core/record_tags.dart';
import '../core/record_whose.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/active_filters.dart';
import '../widgets/home_widgets.dart' show showAddRecordPicker;
import '../widgets/record_form.dart' show belongsToField;
import '../widgets/tijori_ui.dart';
import 'category_detail_screen.dart';
import 'search_screen.dart';

/// Kya Hai — everything the family has, by category, with the records'
/// instructions, people and progress one tap away.
class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key, this.onOpenTodo});

  /// Switches to Family To-Do.
  final VoidCallback? onOpenTodo;

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  String _query = '';

  /// The chosen pillar's id; null shows all of them.
  String? _pillar;

  /// The chosen person's key; null shows everyone's records.
  String? _person;

  /// The chosen tag's [tagKey]; null shows every tag.
  String? _tag;

  /// Each record's "Belongs to" value, read on this device and kept in
  /// memory ('' when unset). Keyed by record id.
  final Map<String, String> _belongs = {};

  /// Each record's tags, read the same way.
  final Map<String, List<String>> _tagsOf = {};

  /// The record objects [_belongs] was read from; a reloaded or edited
  /// record is a new object and is read again.
  final Map<String, Record> _readFrom = {};
  bool _reading = false;

  /// Some record couldn't be opened here (e.g. a browser not linked yet).
  bool _cannotRead = false;

  /// Reads whose each record is, one small detail at a time.
  Future<void> _readWhose(List<Record> all) async {
    if (_reading) return;
    _reading = true;
    final state = context.read<AppState>();
    try {
      for (final r in all) {
        if (!mounted) return;
        if (identical(_readFrom[r.id], r)) continue;
        final who = await state.readRecordField(r, belongsToField);
        final tags = await state.readRecordField(r, tagsField);
        if (!mounted) return;
        setState(() {
          _readFrom[r.id] = r;
          if (who == null) {
            _cannotRead = true;
          } else {
            _belongs[r.id] = who;
          }
          if (tags != null) _tagsOf[r.id] = parseTags(tags);
        });
      }
    } finally {
      _reading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cats = state.visibleCategories;
    if (cats.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final all = [...state.records, ...state.sharedInFamily];
    if (all.any((r) => !identical(_readFrom[r.id], r)) && !_reading) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _readWhose(all));
    }
    final resolver = WhoseResolver(
      myUserId: state.userId ?? '',
      myName: state.displayName,
      contacts: state.contacts,
    );
    final personOf = {
      for (final r in all)
        r.id: resolver.resolve(
          ownerUserId: r.ownerUserId,
          ownerName: r.ownerName,
          belongsTo: _belongs[r.id] ?? '',
        ),
    };
    final people = whoseChoices(resolver, personOf.values);
    final person = people.where((p) => p.key == _person).firstOrNull;
    final tags = allTags([for (final r in all) _tagsOf[r.id] ?? const []]);
    final tag = tags.where((t) => tagKey(t) == _tag).firstOrNull;
    bool tagged(Record r) =>
        tag == null ||
        (_tagsOf[r.id] ?? const []).any((t) => tagKey(t) == _tag);
    // Records shown on the tiles: everyone's, or only the chosen person's
    // and/or only those with the chosen tag.
    final mine = [
      for (final r in all)
        if ((person == null || personOf[r.id] == person) && tagged(r)) r,
    ];
    final narrowed = person != null || tag != null;
    final perCategory = <String, int>{};
    for (final r in mine) {
      final id = shownCategory(r.category);
      perCategory[id] = (perCategory[id] ?? 0) + 1;
    }
    final q = _query.trim().toLowerCase();
    final scores = {
      for (final c in state.readiness.byCategory) c.categoryId: c.score,
    };
    final byId = {for (final c in cats) c.id: c};
    final placed = {for (final p in lifePillars) ...p.categoryIds};
    // The eight pillars, plus "Other" for anything the server adds later.
    final pillars = [
      for (final p in lifePillars)
        if (p.categoryIds.any(byId.containsKey)) p,
      if (cats.any((c) => !placed.contains(c.id)))
        LifePillar(
          id: 'other',
          name: 'Other',
          description: '',
          icon: Icons.category_outlined,
          color: TijoriTheme.accent,
          categoryIds: [
            for (final c in cats)
              if (!placed.contains(c.id)) c.id,
          ],
        ),
    ];
    final selected = pillars.where((p) => p.id == _pillar).firstOrNull;
    final visible = selected == null ? pillars : [selected];
    List<Category> categoriesOf(LifePillar p) => [
          for (final id in p.categoryIds)
            if (byId[id] case final c?)
              if ((q.isEmpty || c.name.toLowerCase().contains(q)) &&
                  // With a person or tag chosen, only categories with
                  // matching records.
                  (!narrowed || (perCategory[c.id] ?? 0) > 0))
                c,
        ];
    final shownCount =
        visible.fold<int>(0, (n, p) => n + categoriesOf(p).length);
    final shownIds = {
      for (final p in visible) ...categoriesOf(p).map((c) => c.id),
    };
    final recordCount =
        mine.where((r) => shownIds.contains(shownCategory(r.category))).length;
    final wide = MediaQuery.sizeOf(context).width >= 760;

    final actions = [
      OutlinedButton.icon(
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const SearchScreen())),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        icon: const Icon(Icons.search, size: 18),
        label:
            const Text('Search', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      FilledButton.icon(
        onPressed: () => showAddRecordPicker(context),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Add record',
            style: TextStyle(fontWeight: FontWeight.w800)),
      ),
    ];

    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('KYA HAI · FAMILY INFORMATION',
            style: TextStyle(
                fontSize: 11,
                letterSpacing: 1.3,
                fontWeight: FontWeight.w800,
                color: Color(0xFF6B7FA3))),
        const SizedBox(height: 6),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(selected?.name ?? 'All categories',
                style: TextStyle(
                    fontSize: wide ? 34 : 28,
                    height: 1.1,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1.2,
                    color: TijoriTheme.ink)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFEAF0FC),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                  '$shownCount ${shownCount == 1 ? 'category' : 'categories'}'
                  ' · $recordCount ${recordCount == 1 ? 'record' : 'records'}',
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF2B4FA8))),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          narrowed
              ? '${[
                  if (person != null)
                    person.isMe
                        ? 'Everything in your name'
                        : 'Everything that belongs to ${person.label}',
                  if (tag != null)
                    person == null
                        ? 'Everything tagged "$tag"'
                        : 'tagged "$tag"',
                ].join(', ')}.'
              : selected?.description.isNotEmpty == true
                  ? selected!.description
                  : 'Everything your family needs, organised in one place.',
          style: const TextStyle(color: TijoriTheme.muted, fontSize: 13.5),
        ),
      ],
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 110),
      children: [
        ContentWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: title),
                    const SizedBox(width: 16),
                    actions[0],
                    const SizedBox(width: 10),
                    actions[1],
                  ],
                )
              else ...[
                title,
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(child: actions[0]),
                    const SizedBox(width: 10),
                    Expanded(child: actions[1]),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              const Divider(height: 1, color: TijoriTheme.line),
              const SizedBox(height: 14),
              // One chip per pillar; "All" shows every pillar in turn.
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _PillarChip(
                      label: 'All',
                      selected: selected == null,
                      onTap: () => setState(() => _pillar = null),
                    ),
                    for (final p in pillars)
                      _PillarChip(
                        label: p.name,
                        selected: selected?.id == p.id,
                        onTap: () => setState(() => _pillar = p.id),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Builder(builder: (context) {
                final searchBox = TextField(
                  onChanged: (v) => setState(() => _query = v),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search categories…',
                    isDense: true,
                  ),
                );
                final whose = _WhoseDropdown(
                  people: people,
                  value: person?.key,
                  enabled: !_cannotRead,
                  onChanged: (k) => setState(() => _person = k),
                );
                final tagBox = _TagDropdown(
                  tags: tags,
                  value: tag == null ? null : tagKey(tag),
                  enabled: !_cannotRead,
                  onChanged: (k) => setState(() => _tag = k),
                );
                return wide
                    ? Row(children: [
                        Expanded(flex: 3, child: searchBox),
                        const SizedBox(width: 10),
                        Expanded(flex: 2, child: whose),
                        const SizedBox(width: 10),
                        Expanded(flex: 2, child: tagBox),
                      ])
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          searchBox,
                          const SizedBox(height: 10),
                          Row(children: [
                            Expanded(child: whose),
                            const SizedBox(width: 8),
                            Expanded(child: tagBox),
                          ]),
                        ],
                      );
              }),
              ActiveFilters(
                filters: [
                  if (person != null)
                    ActiveFilter('Family: ${person.label}',
                        () => setState(() => _person = null)),
                  if (tag != null)
                    ActiveFilter(
                        'Tag: $tag', () => setState(() => _tag = null)),
                ],
                onClearAll: () => setState(() {
                  _person = null;
                  _tag = null;
                }),
              ),
              if (_cannotRead)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text('Link this device to filter by person.',
                      style:
                          TextStyle(color: TijoriTheme.muted, fontSize: 12.5)),
                ),
              if (shownCount == 0)
                Padding(
                  padding: const EdgeInsets.only(top: 22),
                  child: Text(
                      person != null && tag == null && q.isEmpty
                          ? (person.isMe
                              ? 'Nothing is in your name yet.'
                              : 'Nothing belongs to ${person.label} yet.')
                          : narrowed && q.isEmpty
                              ? 'No records match these filters.'
                              : 'No categories match.',
                      style: const TextStyle(color: TijoriTheme.muted)),
                ),
              for (final p in visible)
                if (categoriesOf(p).isNotEmpty) ...[
                  if (selected == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 22, bottom: 10),
                      child: Overline(p.name),
                    )
                  else
                    const SizedBox(height: 18),
                  GridView(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    // Fixed tile height; wider screens (tablets, desktop) get
                    // more columns rather than taller tiles. Phones show two.
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 260,
                      mainAxisExtent: 158,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                    ),
                    children: [
                      for (final c in categoriesOf(p))
                        _CategoryTile(
                          category: c,
                          score: narrowed ? null : scores[c.id],
                          count: narrowed ? perCategory[c.id] ?? 0 : null,
                          person: person,
                          tag: tag,
                        ),
                    ],
                  ),
                ],
            ],
          ),
        ),
      ],
    );
  }
}

class _PillarChip extends StatelessWidget {
  const _PillarChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: selected ? const Color(0xFFEAF0FC) : Colors.white,
        shape: StadiumBorder(
          side: BorderSide(
              color: selected ? const Color(0xFF8DA6E8) : TijoriTheme.line),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            child: Text(label,
                style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: selected
                        ? const Color(0xFF2B4FA8)
                        : const Color(0xFF34405A))),
          ),
        ),
      ),
    );
  }
}

/// "Whose: Everyone / Me (Pournima) / Asha (Spouse) …" on Kya Hai.
class _WhoseDropdown extends StatelessWidget {
  const _WhoseDropdown({
    required this.people,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final List<WhosePerson> people;
  final String? value;
  final bool enabled;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String?>(
      key: const Key('kya-hai-whose'),
      // ignore: deprecated_member_use
      value: value,
      isExpanded: true,
      decoration: const InputDecoration(
        isDense: true,
        labelText: 'Whose',
        prefixIcon: Icon(Icons.person_outline),
      ),
      items: [
        const DropdownMenuItem<String?>(value: null, child: Text('Everyone')),
        for (final p in people)
          DropdownMenuItem<String?>(
            value: p.key,
            child: Text(p.label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: enabled ? onChanged : null,
    );
  }
}

/// "Tag: Any tag / Monetise / Renew …" on Kya Hai.
class _TagDropdown extends StatelessWidget {
  const _TagDropdown({
    required this.tags,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final List<String> tags;
  final String? value;
  final bool enabled;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String?>(
      key: const Key('kya-hai-tag'),
      // ignore: deprecated_member_use
      value: value,
      isExpanded: true,
      decoration: const InputDecoration(
        isDense: true,
        labelText: 'Tag',
        prefixIcon: Icon(Icons.sell_outlined),
      ),
      items: [
        const DropdownMenuItem<String?>(value: null, child: Text('Any tag')),
        for (final t in tags)
          DropdownMenuItem<String?>(
            value: tagKey(t),
            child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: enabled && tags.isNotEmpty ? onChanged : null,
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile(
      {required this.category,
      this.score,
      this.count,
      this.person,
      this.tag});
  final Category category;

  /// Readiness of this category, when it has records.
  final int? score;

  /// The chosen person's records here; null counts my own as before.
  final int? count;
  final WhosePerson? person;
  final String? tag;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final count = this.count ?? state.recordsForCategory(category.id).length;
    return Surface(
      radius: 18,
      padding: const EdgeInsets.all(15),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
            builder: (_) => CategoryDetailScreen(
                category: category, initialPerson: person, initialTag: tag)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CategoryBadge(
                categoryId: category.id,
                icon:
                    ConnectedInformationRegistry.iconForCategory(category.icon),
                size: 40,
                bg: const Color(0xFFF1F3FD),
              ),
              const Spacer(),
              const Icon(Icons.north_east, size: 15, color: Color(0xFF8994A7)),
            ],
          ),
          const Spacer(),
          Text(category.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontWeight: FontWeight.w800, fontSize: 14, height: 1.2)),
          const SizedBox(height: 3),
          Text(
            count == 0
                ? 'Not started'
                : '$count ${count == 1 ? 'record' : 'records'}'
                    '${score == null || !readinessEnabled ? '' : ' · $score% ready'}',
            style: const TextStyle(color: Color(0xFF939CAD), fontSize: 11.5),
          ),
          if (readinessEnabled && this.count == null) ...[
            const SizedBox(height: 8),
            ProgressTrack(value: (score ?? 0) / 100, height: 5),
          ],
        ],
      ),
    );
  }
}
