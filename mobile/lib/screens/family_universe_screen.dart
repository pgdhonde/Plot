import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/connected_information_registry.dart';
import '../core/family_worlds.dart';
import '../core/features.dart';
import '../models/models.dart';
import '../models/share_models.dart';
import '../state/app_state.dart';
import '../widgets/family_network_map.dart';
import '../widgets/record_form.dart';
import '../widgets/share_widgets.dart';
import 'add_record_screen.dart';
import 'category_detail_screen.dart';
import 'home_shell.dart';
import 'learn_tijori_screen.dart';
import 'living_map_screen.dart';
import 'record_detail_screen.dart';

// Light "network" palette (see family_network_map.dart).
const _sky = Color(0xFFF2F8FF);
const _ink = networkInk;
const _subInk = Color(0xFF2B6A9D);
const _openTask = Color(0xFFC18A4E);

const _recordsPerPage = 8;

/// The family at the centre with its six worlds around it. Tapping a world
/// shows its categories; tapping a category shows its records.
class FamilyUniverseScreen extends StatefulWidget {
  const FamilyUniverseScreen({super.key, this.initialWorld});

  /// Opens straight at this world's categories (e.g. from a Home tile).
  final FamilyWorld? initialWorld;

  @override
  State<FamilyUniverseScreen> createState() => _FamilyUniverseScreenState();
}

class _FamilyUniverseScreenState extends State<FamilyUniverseScreen> {
  late FamilyWorld? _world = widget.initialWorld;
  String? _categoryId;
  int _page = 0;

  /// Whose each record is (decrypted on this device), for the record view.
  final Map<String, String> _whose = {};

  void _showWorlds() => setState(() {
        _world = null;
        _categoryId = null;
      });

  void _showWorld(FamilyWorld world) => setState(() {
        _world = world;
        _categoryId = null;
      });

  void _showCategory(String categoryId) {
    setState(() {
      _categoryId = categoryId;
      _page = 0;
    });
    _loadWhose(categoryId);
  }

  void _back() {
    if (_categoryId != null) {
      setState(() => _categoryId = null);
    } else if (_world != null) {
      _showWorlds();
    }
  }

  Future<void> _loadWhose(String categoryId) async {
    final state = context.read<AppState>();
    for (final r in state.records
        .where((r) => shownCategory(r.category) == categoryId)) {
      if (_whose.containsKey(r.id)) continue;
      try {
        final values = await state.decryptRecord(r);
        final who = values[belongsToField]?.trim() ?? '';
        if (who.isNotEmpty && mounted) setState(() => _whose[r.id] = who);
      } catch (_) {
        return; // this device can't open the records: show without names
      }
    }
  }

  String _categoryLabel(String id, AppState state) {
    for (final w in familyWorlds) {
      for (final c in w.categories) {
        if (c.categoryId == id) return c.label;
      }
    }
    return state.categoryName(id);
  }

  IconData _categoryIcon(String id, AppState state) =>
      ConnectedInformationRegistry.iconForCategory(
        state.categories.where((c) => c.id == id).firstOrNull?.icon ?? '',
      );

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final records = [...state.records, ...state.sharedInFamily];
    int countIn(String id) => records.where((r) => shownCategory(r.category) == id).length;

    late final String eyebrow;
    late final NetworkCentre centre;
    late final List<NetworkNode> nodes;
    List<Widget> actions = const [];
    Widget? pager;

    final world = _world;
    final categoryId = _categoryId;
    if (world == null) {
      // Level 1: the family and its worlds.
      eyebrow = 'FAMILY CONSTELLATION';
      centre = familyCentre(state, records,
          onTap: () => showFamilySwitcher(context));
      nodes = worldNodes(records, _showWorld);
    } else if (categoryId == null) {
      // Level 2: a world's categories.
      eyebrow = 'CATEGORY CONSTELLATION';
      final ids = [
        for (final c in world.categories) c.categoryId,
        for (final id in world.alsoIncludes)
          if (countIn(id) > 0) id,
      ];
      centre = NetworkCentre(
        icon: world.icon,
        tag: 'WORLD',
        title: world.name,
        subtitle: '${ids.length} categories',
      );
      nodes = [
        for (final id in ids)
          NetworkNode(
            key: id,
            icon: _categoryIcon(id, state),
            color: world.color,
            title: _categoryLabel(id, state),
            subtitle: _count(countIn(id)),
            code: 'MAPPED',
            onTap: () => _showCategory(id),
          ),
      ];
      actions = [_Pill(label: 'All worlds', onTap: _showWorlds)];
    } else {
      // Level 3: a category's records, a page at a time.
      eyebrow = 'RECORD CONSTELLATION';
      final label = _categoryLabel(categoryId, state);
      final inCategory = [
        for (final r in records)
          if (shownCategory(r.category) == categoryId) r,
      ];
      final pages = math.max(1, (inCategory.length / _recordsPerPage).ceil());
      final page = _page.clamp(0, pages - 1);
      final shown = inCategory
          .skip(page * _recordsPerPage)
          .take(_recordsPerPage)
          .toList();
      final open = {
        for (final a in state.activities)
          if (a.status == 'Open') a.recordId,
      };
      final category =
          state.categories.where((c) => c.id == categoryId).firstOrNull;
      // Guests only see what was shared with them; they can't add.
      final canAdd =
          category != null && !(state.activeFamily?.isGuest ?? false);
      void add() => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => AddRecordScreen(category: category!),
          ));
      centre = NetworkCentre(
        icon: _categoryIcon(categoryId, state),
        tag: 'CATEGORY',
        title: label,
        subtitle: _count(inCategory.length),
        onTap: canAdd && inCategory.isEmpty ? add : null,
      );
      nodes = [
        // An empty category offers to add its first record, on the map.
        if (canAdd && inCategory.isEmpty)
          NetworkNode(
            key: 'add',
            icon: Icons.add,
            color: world.color,
            code: 'NEW',
            title: 'Add a record',
            subtitle: 'Your first ${label.toLowerCase()} record',
            onTap: add,
          ),
        for (final r in shown)
          NetworkNode(
            key: r.id,
            icon: Icons.description_outlined,
            color: open.contains(r.id) ? _openTask : world.color,
            code: 'RECORD',
            title: r.title.isEmpty ? label : r.title,
            subtitle: [
              // The category is already in the centre: show the kind.
              if (r.subtype.isNotEmpty) r.subtype else label,
              if (r.ownerName.isNotEmpty)
                r.ownerName
              else if (_whose[r.id] case final who?)
                who,
            ].join(' · '),
            dot: open.contains(r.id),
            onTap: () => _openRecord(r, state),
          ),
      ];
      if (inCategory.length > _recordsPerPage) {
        pager = _Pager(
          from: page * _recordsPerPage + 1,
          to: page * _recordsPerPage + shown.length,
          total: inCategory.length,
          onPrevious: page > 0 ? () => setState(() => _page = page - 1) : null,
          onNext:
              page < pages - 1 ? () => setState(() => _page = page + 1) : null,
        );
      }
      actions = [
        if (canAdd) _Pill(label: 'Add a record', primary: true, onTap: add),
        _Pill(label: 'All worlds', onTap: _showWorlds),
        if (category != null) ...[
          _Pill(
            label: 'Explore records',
            outlined: true,
            external: true,
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => CategoryDetailScreen(category: category),
            )),
          ),
          _Pill(
            label: 'Category overview',
            external: true,
            onTap: () => _showOverview(category, label, inCategory.length),
          ),
        ],
      ];
    }

    return PopScope(
      // Back steps up a level, except where the screen was opened.
      canPop:
          world == null || (world == widget.initialWorld && categoryId == null),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: _sky,
        appBar: AppBar(
          backgroundColor: _sky,
          foregroundColor: _ink,
          title: Text(world == null
              ? 'Family universe'
              : categoryId == null
                  ? world.name
                  : _categoryLabel(categoryId, state)),
        ),
        body: Container(
          decoration: networkStageDecoration(border: false),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                if (world == null && learnAboutTijoriEnabled)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: MapViewSwitch(
                      learn: false,
                      onChanged: (learn) {
                        if (learn) {
                          Navigator.of(context).pushReplacement(
                            MaterialPageRoute(
                                builder: (_) => const LearnTijoriScreen()),
                          );
                        }
                      },
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 12, 0),
                  child: SizedBox(
                    height: 40,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            eyebrow,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 10.5,
                              letterSpacing: 2,
                              fontWeight: FontWeight.w800,
                              color: networkAccent,
                            ),
                          ),
                        ),
                        if (pager != null) pager,
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 320),
                    switchInCurve: Curves.easeOutCubic,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(
                        scale: Tween(begin: 0.94, end: 1.0).animate(animation),
                        child: child,
                      ),
                    ),
                    child: FamilyNetworkMap(
                      key: ValueKey('${world?.id}/$categoryId/$_page'),
                      centre: centre,
                      nodes: nodes,
                    ),
                  ),
                ),
                if (categoryId != null && nodes.any((n) => n.dot))
                  const Padding(
                    padding: EdgeInsets.only(bottom: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _Dot(),
                        SizedBox(width: 6),
                        Text('Has an open task or reminder',
                            style: TextStyle(fontSize: 11.5, color: _subInk)),
                      ],
                    ),
                  ),
                if (actions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 14),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 10,
                      runSpacing: 8,
                      children: actions,
                    ),
                  )
                else
                  const SizedBox(height: 14),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openRecord(Record r, AppState state) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => r.ownerUserId == state.userId
          ? RecordDetailScreen(record: r)
          : SharedRecordScreen(
              item: SharedWithMeItem.fromRecord(
                r,
                familyName: state.activeFamily?.name ?? '',
              ),
            ),
    ));
  }

  void _showOverview(Category category, String label, int count) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: const TextStyle(
                      fontSize: 20, fontWeight: FontWeight.w700, color: _ink)),
              const SizedBox(height: 4),
              Text(_count(count), style: const TextStyle(color: _subInk)),
              const SizedBox(height: 14),
              const Text('Kinds',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final t in typedFormsEnabled &&
                          category.pickableTypes.isNotEmpty
                      ? [for (final p in category.pickableTypes) p.label]
                      : category.types)
                    Chip(label: Text(t)),
                ],
              ),
              const SizedBox(height: 12),
              const Text('What you can note',
                  style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(category.fields.join(' · '),
                  style: const TextStyle(color: _subInk)),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => AddRecordScreen(category: category),
                    ));
                  },
                  icon: const Icon(Icons.add),
                  label: Text('Add to $label'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _count(int n) => '$n ${n == 1 ? 'record' : 'records'}';

/// The family in the centre (the hub of the top level).
NetworkCentre familyCentre(AppState state, List<Record> records,
    {VoidCallback? onTap}) {
  final family = state.activeFamily?.name ?? 'Your';
  final categories = state.visibleCategories.length;
  return NetworkCentre(
    icon: Icons.hub_outlined,
    tag: 'FAMILY CORE',
    title: '$family family',
    subtitle: '${_count(records.length)} · '
        '$categories ${categories == 1 ? 'category' : 'categories'}',
    onTap: onTap,
  );
}

/// The six worlds around the family, with how much each holds.
List<NetworkNode> worldNodes(
    List<Record> records, void Function(FamilyWorld) onTap) {
  int countIn(String id) => records.where((r) => shownCategory(r.category) == id).length;
  return [
    for (final w in familyWorlds)
      NetworkNode(
        key: w.id,
        icon: w.icon,
        color: w.color,
        title: w.name,
        subtitle: _count(w.categoryIds.map(countIn).fold(0, (a, b) => a + b)),
        code: 'MAPPED',
        onTap: () => onTap(w),
      ),
  ];
}

class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) => Container(
        width: 8,
        height: 8,
        decoration: const BoxDecoration(
          color: _openTask,
          shape: BoxShape.circle,
        ),
      );
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.onTap,
    this.outlined = false,
    this.external = false,
    this.primary = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool outlined;

  /// The main action: filled, with a "+".
  final bool primary;

  /// Opens another screen (shows a small ↗).
  final bool external;

  @override
  Widget build(BuildContext context) {
    if (primary) {
      return Material(
        color: networkAccent,
        shape: const StadiumBorder(),
        elevation: 1,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.add, size: 16, color: Colors.white),
                const SizedBox(width: 4),
                Text(label,
                    style: const TextStyle(
                        fontSize: 13,
                        color: Colors.white,
                        fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
      );
    }
    return Material(
      color: Colors.white,
      shape: StadiumBorder(
        side: BorderSide(
          color: outlined ? _subInk.withValues(alpha: 0.6) : Colors.transparent,
        ),
      ),
      elevation: outlined ? 0 : 1,
      shadowColor: const Color(0x332F5E9E),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, style: const TextStyle(fontSize: 13, color: _subInk)),
              if (external) ...[
                const SizedBox(width: 4),
                const Icon(Icons.north_east, size: 13, color: _subInk),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Pager extends StatelessWidget {
  const _Pager({
    required this.from,
    required this.to,
    required this.total,
    required this.onPrevious,
    required this.onNext,
  });

  final int from;
  final int to;
  final int total;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: 'Previous',
          onPressed: onPrevious,
          icon: const Icon(Icons.chevron_left),
        ),
        Text('$from–$to / $total',
            style: const TextStyle(fontSize: 12.5, color: _subInk)),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: 'Next',
          onPressed: onNext,
          style: IconButton.styleFrom(
            backgroundColor: Colors.white.withValues(alpha: 0.7),
          ),
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }
}

/// Home's live family map: the family and its six worlds. A world opens the
/// full map at that world; the family in the centre opens the whole map.
/// A switch at the top shows the "Learn about Tijori" map instead.
class FamilyMapCard extends StatefulWidget {
  const FamilyMapCard({
    super.key,
    required this.greeting,
    required this.onSearch,
  });

  final String greeting;
  final VoidCallback onSearch;

  @override
  State<FamilyMapCard> createState() => _FamilyMapCardState();
}

class _FamilyMapCardState extends State<FamilyMapCard> {
  /// Showing "Learn about Tijori" rather than the family's own map.
  bool _learn = false;

  @override
  Widget build(BuildContext context) {
    final greeting = widget.greeting;
    final onSearch = widget.onSearch;
    final state = context.watch<AppState>();
    final records = [...state.records, ...state.sharedInFamily];
    final wide = MediaQuery.sizeOf(context).width >= 700;
    void open([FamilyWorld? world]) => Navigator.of(context).push(
          MaterialPageRoute(
              builder: (_) => livingFamilyMapEnabled
                  ? const LivingMapScreen()
                  : FamilyUniverseScreen(initialWorld: world)),
        );
    void openLearn() => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const LearnTijoriScreen()),
        );

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: networkStageDecoration(radius: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 10, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: Color(0xFF00BCA6),
                              boxShadow: [
                                BoxShadow(
                                    color: Color(0xFFC7FFF1), spreadRadius: 3),
                              ],
                            ),
                          ),
                          const SizedBox(width: 9),
                          const Flexible(
                            child: Text(
                              'FAMILY KNOWLEDGE NETWORK',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 9.5,
                                letterSpacing: 1.6,
                                fontWeight: FontWeight.w800,
                                color: networkAccent,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        greeting,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF956C41),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text.rich(
                        const TextSpan(
                          text: "Your family's ",
                          children: [
                            TextSpan(
                              text: 'network.',
                              style: TextStyle(color: networkAccent),
                            ),
                          ],
                        ),
                        style: TextStyle(
                          fontSize: wide ? 30 : 25,
                          height: 1.15,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1.2,
                          color: const Color(0xFF213B61),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        records.isEmpty
                            ? "Let's add your family's first record."
                            : 'Tap a world to see what it holds.',
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF6885A2)),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Find anything',
                  onPressed: onSearch,
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFF2B6A9D),
                    side: const BorderSide(color: Color(0xFFBFDAEE)),
                  ),
                  icon: const Icon(Icons.search),
                ),
              ],
            ),
          ),
          if (learnAboutTijoriEnabled)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
              child: MapViewSwitch(
                learn: _learn,
                onChanged: (v) => setState(() => _learn = v),
              ),
            ),
          SizedBox(
            height: wide ? 520 : 440,
            child: _learn && learnAboutTijoriEnabled
                ? LearnMapPreview(onOpen: openLearn)
                : livingFamilyMapEnabled
                    ? const LivingMapPreview()
                    : FamilyNetworkMap(
                        centre: familyCentre(state, records, onTap: open),
                        nodes: worldNodes(records, open),
                      ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Center(
              child: TextButton.icon(
                onPressed: _learn && learnAboutTijoriEnabled ? openLearn : open,
                style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF2B6A9D)),
                icon: const Icon(Icons.open_in_full, size: 16),
                label: Text(_learn && learnAboutTijoriEnabled
                    ? 'Explore the Tijori map'
                    : 'Open the full map'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
