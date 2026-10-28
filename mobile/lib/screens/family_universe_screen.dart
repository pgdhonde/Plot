import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/connected_information_registry.dart';
import '../core/family_worlds.dart';
import '../models/models.dart';
import '../models/share_models.dart';
import '../state/app_state.dart';
import '../widgets/record_form.dart';
import '../widgets/share_widgets.dart';
import 'add_record_screen.dart';
import 'category_detail_screen.dart';
import 'home_shell.dart';
import 'record_detail_screen.dart';

// Palette taken from the constellation design.
const _sky = Color(0xFFDCE8FB);
const _skyDeep = Color(0xFFCFDFF8);
const _ink = Color(0xFF1B2B4B);
const _subInk = Color(0xFF2E4A78);
const _gold = Color(0xFF8A5A12);
const _goldSoft = Color(0xFFB08A4A);
const _blue = Color(0xFF2F5E9E);
const _recordBlue = Color(0xFF1F6FD1);
const _tile = Color(0xFFE6EEFA);
const _lineSolid = Color(0xFFCFC2A3);
const _lineDotted = Color(0xFFA9B9D6);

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
    for (final r in state.records.where((r) => r.category == categoryId)) {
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
    int countIn(String id) => records.where((r) => r.category == id).length;

    late final String eyebrow;
    late final _Centre centre;
    late final List<_Node> nodes;
    List<Widget> actions = const [];
    Widget? pager;

    final world = _world;
    final categoryId = _categoryId;
    if (world == null) {
      // Level 1: the family and its worlds.
      final family = state.activeFamily?.name ?? 'Your';
      eyebrow = 'FAMILY CONSTELLATION';
      centre = _Centre(
        letter: family.isEmpty ? '?' : family[0].toUpperCase(),
        tag: 'FAMILY',
        title: '$family family',
        subtitle: '${records.length} records · one shared story',
        onTap: () => showFamilySwitcher(context),
      );
      nodes = [
        for (final w in familyWorlds)
          _Node(
            key: w.id,
            icon: w.icon,
            iconColor: _gold,
            title: w.name,
            serif: true,
            subtitle: '${_count(w.categoryIds.map(countIn).fold(0, (a, b) => a + b))}'
                ' · ${w.categories.length} categories',
            onTap: () => _showWorld(w),
          ),
      ];
    } else if (categoryId == null) {
      // Level 2: a world's categories.
      eyebrow = 'CATEGORY CONSTELLATION';
      final ids = [
        for (final c in world.categories) c.categoryId,
        for (final id in world.alsoIncludes)
          if (countIn(id) > 0) id,
      ];
      centre = _Centre(
        icon: world.icon,
        tag: 'WORLD',
        title: world.name,
        subtitle: '${ids.length} categories',
      );
      nodes = [
        for (final id in ids)
          _Node(
            key: id,
            icon: _categoryIcon(id, state),
            iconColor: _blue,
            title: _categoryLabel(id, state),
            subtitle: _count(countIn(id)),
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
          if (r.category == categoryId) r,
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
      centre = _Centre(
        icon: _categoryIcon(categoryId, state),
        tag: 'CATEGORY',
        title: label,
        subtitle: _count(inCategory.length),
      );
      nodes = [
        for (final r in shown)
          _Node(
            key: r.id,
            icon: Icons.description_outlined,
            iconColor: _recordBlue,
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
      canPop: world == null ||
          (world == widget.initialWorld && categoryId == null),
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
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.05),
              radius: 1.0,
              colors: [_sky, _skyDeep],
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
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
                              fontSize: 11,
                              letterSpacing: 2,
                              color: _subInk,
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
                    child: _Constellation(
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
                  for (final t in category.types) Chip(label: Text(t)),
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

// =============================================================================
// Constellation layout
// =============================================================================

class _Centre {
  const _Centre({
    required this.tag,
    required this.title,
    required this.subtitle,
    this.letter,
    this.icon,
    this.onTap,
  });

  final String? letter;
  final IconData? icon;
  final String tag;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
}

class _Node {
  const _Node({
    required this.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.serif = false,
    this.dot = false,
  });

  final String key;
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool serif;
  final bool dot;
}

/// The orb in the middle and nodes placed around it on an oval, each joined
/// to the orb by a thin line (solid on the right, dotted on the left).
class _Constellation extends StatelessWidget {
  const _Constellation({super.key, required this.centre, required this.nodes});

  final _Centre centre;
  final List<_Node> nodes;

  static const _tileSize = 54.0;
  static const _orbSize = 128.0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final size = box.biggest;
      final wide = size.width >= 640;
      final mid = Offset(size.width / 2, size.height / 2 - 14);
      final rx = wide ? size.width * 0.34 : math.max(90.0, size.width / 2 - 62);
      final ry = wide
          ? size.height * 0.36
          : math.max(110.0, math.min(size.height / 2 - 92, rx * 1.75));
      final n = nodes.length;
      final points = [
        for (var i = 0; i < n; i++)
          mid +
              Offset.fromDirection(
                -math.pi / 2 + math.pi / n + i * 2 * math.pi / n,
                1,
              ).scale(rx, ry),
      ];

      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _ConstellationPainter(
                centre: mid,
                rx: rx,
                ry: ry,
                points: points,
              ),
            ),
          ),
          Positioned(
            left: mid.dx - _orbSize / 2,
            top: mid.dy - _orbSize / 2,
            child: _OrbView(centre: centre, size: _orbSize),
          ),
          for (var i = 0; i < n; i++)
            _NodeView(
              node: nodes[i],
              at: points[i],
              // Wide screens follow the design (label beside the tile);
              // phones put it underneath so neighbours never overlap.
              wide: wide,
              tile: _tileSize,
            ),
        ],
      );
    });
  }
}

class _ConstellationPainter extends CustomPainter {
  _ConstellationPainter({
    required this.centre,
    required this.rx,
    required this.ry,
    required this.points,
  });

  final Offset centre;
  final double rx;
  final double ry;
  final List<Offset> points;

  @override
  void paint(Canvas canvas, Size size) {
    // Faint, tilted orbits.
    final orbit = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0xFFB8C9E6).withValues(alpha: 0.55);
    void tiltedOval(double w, double h, double tilt) {
      canvas.save();
      canvas.translate(centre.dx, centre.dy);
      canvas.rotate(tilt);
      canvas.drawOval(
          Rect.fromCenter(center: Offset.zero, width: w, height: h), orbit);
      canvas.restore();
    }

    tiltedOval(rx * 2.35, ry * 1.55, -0.32);
    tiltedOval(rx * 1.95, ry * 1.9, 0.18);
    tiltedOval(rx * 0.95, ry * 0.62, -0.28);

    // Soft halo behind the orb.
    canvas.drawCircle(
      centre,
      100,
      Paint()
        ..shader = RadialGradient(colors: [
          const Color(0xFFB9CDF2).withValues(alpha: 0.7),
          const Color(0xFFB9CDF2).withValues(alpha: 0),
        ]).createShader(Rect.fromCircle(center: centre, radius: 100)),
    );

    // Lines from the centre: solid to the right, dotted to the left.
    final solid = Paint()
      ..color = _lineSolid
      ..strokeWidth = 1.3;
    final dotted = Paint()
      ..color = _lineDotted
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;
    for (final p in points) {
      if (p.dx >= centre.dx) {
        canvas.drawLine(centre, p, solid);
      } else {
        final length = (p - centre).distance;
        final step = (p - centre) / length;
        for (var d = 0.0; d < length; d += 7) {
          canvas.drawLine(centre + step * d,
              centre + step * math.min(d + 2.5, length), dotted);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_ConstellationPainter old) =>
      old.centre != centre || old.points != points;
}

class _OrbView extends StatelessWidget {
  const _OrbView({required this.centre, required this.size});

  final _Centre centre;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: centre.onTap,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFFE2CC93), width: 1.5),
                gradient: const RadialGradient(
                  center: Alignment(-0.35, -0.45),
                  radius: 1.05,
                  colors: [
                    Color(0xFFFFF8E2),
                    Color(0xFFF3E6BD),
                    Color(0xFFD9D3C0),
                    Color(0xFF9FB0C8),
                  ],
                  stops: [0.0, 0.45, 0.78, 1.0],
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x553D63A8),
                    blurRadius: 30,
                    offset: Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (centre.letter != null)
                    Text(
                      centre.letter!,
                      style: const TextStyle(
                        fontFamily: 'serif',
                        fontSize: 44,
                        height: 1,
                        color: _gold,
                      ),
                    )
                  else
                    Icon(centre.icon, size: 40, color: _gold),
                  const SizedBox(height: 8),
                  Text(
                    centre.tag,
                    style: const TextStyle(
                      fontSize: 11,
                      letterSpacing: 1.6,
                      fontWeight: FontWeight.w700,
                      color: _goldSoft,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            centre.title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, color: Color(0xFF51637F)),
          ),
          const SizedBox(height: 3),
          Text(
            centre.subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: _subInk,
            ),
          ),
        ],
      ),
    );
  }
}

class _NodeView extends StatelessWidget {
  const _NodeView({
    required this.node,
    required this.at,
    required this.wide,
    required this.tile,
  });

  final _Node node;
  final Offset at;
  final bool wide;
  final double tile;

  @override
  Widget build(BuildContext context) {
    final titleStyle = TextStyle(
      fontFamily: node.serif ? 'serif' : null,
      fontSize: node.serif ? (wide ? 21 : 15) : (wide ? 15 : 12.5),
      height: 1.2,
      color: _ink,
    );
    const subStyle = TextStyle(
      fontSize: 10.5,
      fontWeight: FontWeight.w600,
      color: _subInk,
    );
    final tileView = Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: tile,
          height: tile,
          decoration: BoxDecoration(
            color: _tile,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.8)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x332F5E9E),
                blurRadius: 18,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: Icon(node.icon, color: node.iconColor, size: 26),
        ),
        if (node.dot) const Positioned(left: -3, top: -3, child: _Dot()),
      ],
    );
    final align = wide ? TextAlign.left : TextAlign.center;
    final label = Column(
      crossAxisAlignment:
          wide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          node.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: titleStyle,
        ),
        const SizedBox(height: 3),
        Text(
          node.subtitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: subStyle,
        ),
      ],
    );

    final Widget body;
    final double left;
    final double width;
    if (wide) {
      const labelWidth = 190.0;
      width = tile + 12 + labelWidth;
      left = at.dx - tile / 2;
      body = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          tileView,
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: label,
            ),
          ),
        ],
      );
    } else {
      width = 112;
      left = at.dx - width / 2;
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: [tileView, const SizedBox(height: 6), label],
      );
    }
    return Positioned(
      left: left,
      top: at.dy - tile / 2,
      width: width,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: node.onTap,
        child: Semantics(
          button: true,
          label: '${node.title}, ${node.subtitle}',
          child: body,
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) => Container(
        width: 8,
        height: 8,
        decoration: const BoxDecoration(
          color: Color(0xFFC07A12),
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
  });

  final String label;
  final VoidCallback onTap;
  final bool outlined;

  /// Opens another screen (shows a small ↗).
  final bool external;

  @override
  Widget build(BuildContext context) {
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
              Text(label,
                  style: const TextStyle(fontSize: 13, color: _subInk)),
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

/// Card that opens the family universe.
class UniverseEntryCard extends StatelessWidget {
  const UniverseEntryCard({super.key});

  @override
  Widget build(BuildContext context) {
    return Material(
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [_sky, _skyDeep],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: InkWell(
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const FamilyUniverseScreen()),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0xFFE2CC93)),
                    gradient: const RadialGradient(
                      center: Alignment(-0.35, -0.45),
                      colors: [Color(0xFFFFF8E2), Color(0xFFE9DBB0)],
                    ),
                  ),
                  child: const Icon(Icons.blur_circular, color: _gold),
                ),
                const SizedBox(width: 14),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Explore your family universe',
                        style: TextStyle(
                          fontFamily: 'serif',
                          color: _ink,
                          fontSize: 16.5,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'Six worlds around your family — tap through to '
                        'every record.',
                        style: TextStyle(color: _subInk, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: _subInk),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
