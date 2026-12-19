import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/connected_information_registry.dart';
import '../core/features.dart' show shownCategory;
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
///
/// One card per pillar of family life (Finance, Health & Care …), each with
/// its categories as tiles.
class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key, this.onOpenTodo});

  /// Switches to Family To-Do.
  final VoidCallback? onOpenTodo;

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

/// How a pillar looks on Kya Hai: the chip's short name and icon, the
/// card's title, icon and colours.
class _Look {
  const _Look(this.chip, this.chipIcon, this.title, this.icon, this.color,
      this.soft);
  final String chip;
  final IconData chipIcon;
  final String? title;
  final IconData icon;
  final Color color;
  final Color soft;
}

const _looks = {
  'finances': _Look('Finances', Icons.bar_chart_rounded, 'Finance',
      Icons.account_balance_outlined, Color(0xFF3B4FD8), Color(0xFFECEEFD)),
  'property': _Look('Property', Icons.home_outlined, null,
      Icons.home_outlined, Color(0xFF6A4FE0), Color(0xFFEFEAFD)),
  'insurance': _Look('Insurance & Bills', Icons.shield_outlined, null,
      Icons.verified_user_outlined, Color(0xFF14A38B), Color(0xFFE0F5F1)),
  'people': _Look('Family', Icons.groups_outlined, null,
      Icons.groups_outlined, Color(0xFF1FA463), Color(0xFFE3F6EC)),
  'records': _Look('Legal', Icons.balance_outlined, 'Legal & Digital',
      Icons.balance_outlined, Color(0xFFD18B00), Color(0xFFFFF3DA)),
  'legacy': _Look('Legacy', Icons.favorite_border, null,
      Icons.all_inclusive, Color(0xFF5B4FE0), Color(0xFFEDEBFD)),
  'health': _Look('Health', Icons.monitor_heart_outlined, null,
      Icons.monitor_heart_outlined, Color(0xFF1FA463), Color(0xFFE3F6EC)),
  'work': _Look('Work', Icons.business_center_outlined, null,
      Icons.business_center_outlined, Color(0xFF2E7BE6), Color(0xFFE5F0FD)),
};

_Look _lookOf(LifePillar p) =>
    _looks[p.id] ??
    _Look(p.name, p.icon, null, p.icon, p.color,
        p.color.withValues(alpha: 0.12));

const _blue = Color(0xFF2F5BEA);
const _pillLine = Color(0xFFDDE3F0);

class _CategoriesScreenState extends State<CategoriesScreen> {
  String _query = '';

  /// The category search box, behind the filter button.
  bool _searching = false;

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
    // Records shown on the cards: everyone's, or only the chosen person's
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
    List<Category> categoriesOf(LifePillar p) {
      final list = [
        for (final id in p.categoryIds)
          if (byId[id] case final c?)
            if ((q.isEmpty || c.name.toLowerCase().contains(q)) &&
                // With a person or tag chosen, only categories with
                // matching records.
                (!narrowed || (perCategory[c.id] ?? 0) > 0))
              c,
      ];
      // Categories with records first, then the rest in the usual order.
      final order = {for (var i = 0; i < list.length; i++) list[i].id: i};
      return list
        ..sort((a, b) {
          final byCount =
              (perCategory[b.id] ?? 0).compareTo(perCategory[a.id] ?? 0);
          return byCount != 0 ? byCount : order[a.id]!.compareTo(order[b.id]!);
        });
    }

    final shown = [
      for (final p in visible)
        if (categoriesOf(p) case final list when list.isNotEmpty) (p, list),
    ];
    final shownCount = shown.fold<int>(0, (n, s) => n + s.$2.length);
    final shownIds = {
      for (final s in shown) ...s.$2.map((c) => c.id),
    };
    final recordCount =
        mine.where((r) => shownIds.contains(shownCategory(r.category))).length;
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 760;

    // Pillar chips: "All", one per pillar, and a menu of them all.
    final chips = Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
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
                    label: _lookOf(p).chip,
                    icon: _lookOf(p).chipIcon,
                    selected: selected?.id == p.id,
                    onTap: () => setState(() => _pillar = p.id),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 4),
        PopupMenuButton<String?>(
          key: const Key('kya-hai-pillar-menu'),
          tooltip: 'Choose a group',
          onSelected: (id) => setState(() => _pillar = id),
          itemBuilder: (_) => [
            const PopupMenuItem<String?>(value: null, child: Text('All')),
            for (final p in pillars)
              PopupMenuItem<String?>(value: p.id, child: Text(p.name)),
          ],
          child: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: _pillLine),
            ),
            child: const Icon(Icons.keyboard_arrow_down_rounded,
                color: TijoriTheme.ink),
          ),
        ),
      ],
    );

    final filterButton = Material(
      color: _searching || q.isNotEmpty
          ? const Color(0xFFDCE4FD)
          : const Color(0xFFEDF1FC),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        key: const Key('kya-hai-search-toggle'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => setState(() {
          _searching = !_searching;
          if (!_searching) _query = '';
        }),
        child: const SizedBox(
          width: 50,
          height: 50,
          child: Tooltip(
            message: 'Search categories',
            child: Icon(Icons.filter_alt_outlined, color: TijoriTheme.ink),
          ),
        ),
      ),
    );
    final filters = Row(
      children: [
        filterButton,
        const SizedBox(width: 10),
        Expanded(
          flex: 11,
          child: _WhoseDropdown(
            people: people,
            value: person?.key,
            enabled: !_cannotRead,
            onChanged: (k) => setState(() => _person = k),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 9,
          child: _TagDropdown(
            tags: tags,
            value: tag == null ? null : tagKey(tag),
            enabled: !_cannotRead,
            onChanged: (k) => setState(() => _tag = k),
          ),
        ),
      ],
    );

    final columns = selected != null || width < 330
        ? 1
        : (width / 330).floor().clamp(2, 4);
    final cards = [
      for (final (p, list) in shown)
        _PillarCard(
          pillar: p,
          categories: list,
          counts: perCategory,
          expanded: selected != null,
          person: person,
          tag: tag,
          onOpen: () => setState(() => _pillar = p.id),
        ),
    ];

    return ListView(
      padding: EdgeInsets.fromLTRB(14, wide ? 20 : 8, 14, 110),
      children: [
        ContentWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // On phones the app bar has search and "+"; wider screens get
              // them here too.
              if (wide) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(
                              builder: (_) => const SearchScreen())),
                      icon: const Icon(Icons.search, size: 18),
                      label: const Text('Search'),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      onPressed: () => showAddRecordPicker(context),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Add record'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              chips,
              const SizedBox(height: 16),
              filters,
              if (_searching) ...[
                const SizedBox(height: 12),
                TextField(
                  key: const Key('kya-hai-search'),
                  autofocus: true,
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: 'Search categories…',
                    isDense: true,
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide: const BorderSide(color: _pillLine),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide: const BorderSide(color: _pillLine),
                    ),
                  ),
                ),
              ],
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
              const SizedBox(height: 12),
              Text(
                '$shownCount ${shownCount == 1 ? 'category' : 'categories'}'
                ' · $recordCount ${recordCount == 1 ? 'record' : 'records'}',
                style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: TijoriTheme.muted),
              ),
              if (narrowed)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '${[
                      if (person != null)
                        person.isMe
                            ? 'Everything in your name'
                            : 'Everything that belongs to ${person.label}',
                      if (tag != null)
                        person == null
                            ? 'Everything tagged "$tag"'
                            : 'tagged "$tag"',
                    ].join(', ')}.',
                    style: const TextStyle(
                        color: TijoriTheme.muted, fontSize: 12.5),
                  ),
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
              const SizedBox(height: 12),
              // The cards, [columns] to a row; cards in a row match heights.
              if (columns == 1)
                for (final card in cards)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 14), child: card)
              else
              for (var i = 0; i < cards.length; i += columns)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var j = i; j < i + columns; j++) ...[
                          if (j > i) const SizedBox(width: 12),
                          Expanded(
                            child: j < cards.length
                                ? cards[j]
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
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
    this.icon,
  });

  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : TijoriTheme.ink;
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(30),
          gradient: selected
              ? const LinearGradient(
                  colors: [Color(0xFF4F6BF5), Color(0xFF2F4FE0)])
              : null,
          color: selected ? null : Colors.white,
          border: selected ? null : Border.all(color: _pillLine),
          boxShadow: const [
            BoxShadow(
                color: Color(0x0F1F3C88), blurRadius: 10, offset: Offset(0, 3)),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(30),
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: icon == null ? 22 : 16, vertical: 11),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 20, color: fg),
                    const SizedBox(width: 8),
                  ],
                  Text(label,
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: fg)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The rounded white look of the Whose and Tag pickers.
InputDecoration _pill(IconData icon) => InputDecoration(
      isDense: true,
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.fromLTRB(0, 14, 4, 14),
      prefixIcon: Icon(icon, size: 19, color: TijoriTheme.ink),
      prefixIconConstraints: const BoxConstraints(minWidth: 38),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(30),
        borderSide: const BorderSide(color: _pillLine),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(30),
        borderSide: const BorderSide(color: _pillLine),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(30),
        borderSide: const BorderSide(color: _pillLine),
      ),
    );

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
      borderRadius: BorderRadius.circular(16),
      icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
      decoration: _pill(Icons.people_outline),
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
      borderRadius: BorderRadius.circular(16),
      icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
      decoration: _pill(Icons.sell_outlined),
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

/// One pillar: its icon, name and record count, then its categories as
/// tiles — the first two, or all of them once the pillar is chosen.
class _PillarCard extends StatelessWidget {
  const _PillarCard({
    required this.pillar,
    required this.categories,
    required this.counts,
    required this.expanded,
    required this.onOpen,
    this.person,
    this.tag,
  });

  final LifePillar pillar;
  final List<Category> categories;
  final Map<String, int> counts;
  final bool expanded;
  final VoidCallback onOpen;
  final WhosePerson? person;
  final String? tag;

  @override
  Widget build(BuildContext context) {
    final look = _lookOf(pillar);
    final records =
        categories.fold<int>(0, (n, c) => n + (counts[c.id] ?? 0));
    final tiles = expanded ? categories : categories.take(2).toList();
    final more = categories.length - tiles.length;
    Widget tile(Category c) => _CategoryTile(
        category: c,
        records: counts[c.id] ?? 0,
        person: person,
        tag: tag);
    return Container(
      key: ValueKey('kya-hai-pillar-${pillar.id}'),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
              color: Color(0x0D1F3C88), blurRadius: 18, offset: Offset(0, 4)),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: expanded ? null : onOpen,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: look.soft,
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: Icon(look.icon, color: look.color, size: 23),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(look.title ?? pillar.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 14.5,
                                    height: 1.2,
                                    fontWeight: FontWeight.w800,
                                    color: TijoriTheme.ink)),
                            const SizedBox(height: 3),
                            Text(
                                records == 0
                                    ? 'Not started'
                                    : '$records ${records == 1 ? 'record' : 'records'}',
                                maxLines: 1,
                                style: const TextStyle(
                                    fontSize: 12, color: TijoriTheme.muted)),
                          ],
                        ),
                      ),
                      if (!expanded)
                        const Icon(Icons.chevron_right_rounded,
                            size: 20, color: TijoriTheme.ink),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (expanded)
                LayoutBuilder(builder: (context, box) {
                  final per = (box.maxWidth / 170).floor().clamp(2, 6);
                  final w = (box.maxWidth - (per - 1) * 10) / per;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final c in tiles) SizedBox(width: w, child: tile(c)),
                    ],
                  );
                })
              else
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < 2; i++) ...[
                        if (i > 0) const SizedBox(width: 7),
                        Expanded(
                          child: i < tiles.length
                              ? tile(tiles[i])
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ],
                  ),
                ),
              if (more > 0)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    key: ValueKey('kya-hai-more-${pillar.id}'),
                    onPressed: onOpen,
                    style: TextButton.styleFrom(
                      foregroundColor: _blue,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 34),
                    ),
                    child: Text('+$more more',
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 13)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile(
      {required this.category, required this.records, this.person, this.tag});
  final Category category;
  final int records;
  final WhosePerson? person;
  final String? tag;

  @override
  Widget build(BuildContext context) {
    return Material(
      key: ValueKey('kya-hai-tile-${category.id}'),
      color: const Color(0xFFF3F5FA),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
              builder: (_) => CategoryDetailScreen(
                  category: category, initialPerson: person, initialTag: tag)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(3, 11, 3, 11),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(ConnectedInformationRegistry.iconForCategory(category.icon),
                  size: 24, color: const Color(0xFF3A4459)),
              const SizedBox(height: 8),
              Text(category.name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12,
                      height: 1.2,
                      fontWeight: FontWeight.w500,
                      color: TijoriTheme.ink)),
            ],
          ),
        ),
      ),
    );
  }
}
