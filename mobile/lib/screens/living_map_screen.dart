import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/connected_information_registry.dart';
import '../core/features.dart';
import '../core/life_pillars.dart';
import '../core/living_map_layout.dart';
import '../models/activity_models.dart';
import '../models/models.dart';
import '../models/share_models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/home_widgets.dart' show showAddRecordPicker;
import '../widgets/record_form.dart' show belongsToField;
import '../widgets/share_widgets.dart';
import 'add_record_screen.dart';
import 'home_shell.dart' show showFamilySwitcher;
import 'learn_tijori_screen.dart';
import 'record_detail_screen.dart';

const _navy = Color(0xFF0C306A);
const _ink = Color(0xFF16243B);
const _muted = Color(0xFF708098);

// --- Data -----------------------------------------------------------------

/// The family's records, organised for the map, with the member filter and
/// search applied. [values] holds records already opened on this device.
LivingData buildLivingData(
  AppState state, {
  String? member,
  String query = '',
  Map<String, Map<String, String>> values = const {},
}) {
  final cats = state.visibleCategories;
  final byId = {for (final c in cats) c.id: c};
  final placed = {for (final p in lifePillars) ...p.categoryIds};
  final pillars = <LivingPillar>[
    for (final p in lifePillars)
      if (p.categoryIds.any(byId.containsKey))
        LivingPillar(p, [
          for (final id in p.categoryIds)
            if (byId[id] case final c?) c,
        ]),
    if (cats.any((c) => !placed.contains(c.id)))
      LivingPillar(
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
        [
          for (final c in cats)
            if (!placed.contains(c.id)) c,
        ],
      ),
  ];

  // Mine and those shared with me in this family, once each.
  final all = <String, Record>{
    for (final r in [...state.records, ...state.sharedInFamily]) r.id: r,
  }.values;
  final q = query.trim().toLowerCase();
  bool keep(Record r) {
    if (member != null && r.ownerUserId != member) return false;
    if (q.isEmpty) return true;
    final cat = byId[r.category]?.name ?? '';
    return '${r.title} ${r.subtype} $cat'.toLowerCase().contains(q);
  }

  final byCategory = <String, List<Record>>{};
  for (final r in all.where(keep)) {
    byCategory.putIfAbsent(shownCategory(r.category), () => []).add(r);
  }
  for (final list in byCategory.values) {
    list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }

  final tasks = <String, List<ActivityItem>>{};
  for (final a in state.activities) {
    if (a.isDone) continue;
    tasks.putIfAbsent(a.recordId, () => []).add(a);
  }
  for (final list in tasks.values) {
    list.sort(
        (a, b) => (a.due ?? DateTime(9999)).compareTo(b.due ?? DateTime(9999)));
  }

  String ownerOf(Record r) => r.ownerUserId == state.userId
      ? 'You'
      : (r.ownerName.isEmpty ? 'A family member' : r.ownerName);

  return LivingData(
    familyName: '${state.activeFamily?.name ?? 'Your'} family',
    pillars: pillars,
    recordsIn: (id) => byCategory[id] ?? const [],
    openTasksFor: (id) => tasks[id] ?? const [],
    categoryIcon: (c) => ConnectedInformationRegistry.iconForCategory(c.icon),
    factsFor: (r) {
      final v = values[r.id] ?? const {};
      String? field(bool Function(String key) test) {
        for (final e in v.entries) {
          if (test(e.key.toLowerCase()) &&
              e.value.trim().isNotEmpty &&
              e.value != AppState.unreadableValue) {
            return e.value.trim();
          }
        }
        return null;
      }

      final open = tasks[r.id] ?? const <ActivityItem>[];
      final next = open.firstOrNull;
      return [
        LivingFact('Category', byId[r.category]?.name ?? r.category),
        if (r.subtype.isNotEmpty) LivingFact('Type', r.subtype),
        if (field((k) => k == belongsToField.toLowerCase()) case final who?)
          LivingFact('Belongs to', who),
        LivingFact('Added by', ownerOf(r)),
        if (field((k) => k.contains('nominee')) case final n?)
          LivingFact('Nominee', n),
        LivingFact(
            'Next task',
            next == null
                ? 'Nothing open'
                : (next.readable ? next.title : 'A task')),
        if (next != null)
          LivingFact('Who does it',
              next.assigneeName.isEmpty ? 'Not assigned' : next.assigneeName),
        if (next != null)
          LivingFact(
              'When',
              next.due == null
                  ? 'No date'
                  : DateFormat('d MMM yyyy').format(next.due!)),
        LivingFact('Open tasks', '${open.length}'),
      ];
    },
  );
}

// --- Drawing ----------------------------------------------------------------

/// The world canvas for one level: connectors, then nodes, around a centre.
class _LivingCanvas extends StatelessWidget {
  const _LivingCanvas({
    required this.layout,
    required this.onTap,
    this.compact = false,
  });

  final LivingLayout layout;
  final void Function(LivingNode node)? onTap;
  final bool compact;

  static Size canvasSize(LivingLayout l) =>
      Size(2 * (l.reach.width + 80), 2 * (l.reach.height + 80));

  @override
  Widget build(BuildContext context) {
    final size = canvasSize(layout);
    final origin = Offset(size.width / 2, size.height / 2);
    final centreR = compact ? 70.0 : 98.0;
    return SizedBox(
      width: size.width,
      height: size.height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: CustomPaint(painter: _Edges(layout.edges, origin)),
          ),
          Positioned(
            left: origin.dx - centreR,
            top: origin.dy - centreR,
            width: centreR * 2,
            height: centreR * 2,
            child: _Centre(
              title: layout.centreTitle,
              subtitle: layout.centreSubtitle,
              compact: compact,
            ),
          ),
          for (final n in layout.nodes)
            Positioned(
              left: origin.dx + n.at.dx - n.size.width / 2,
              top: origin.dy + n.at.dy - n.size.height / 2,
              width: n.size.width,
              height: n.size.height,
              child: _Node(
                node: n,
                compact: compact,
                onTap: onTap == null ? null : () => onTap!(n),
              ),
            ),
        ],
      ),
    );
  }
}

class _Centre extends StatelessWidget {
  const _Centre(
      {required this.title, required this.subtitle, required this.compact});

  final String title;
  final String subtitle;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final size = title.length > 23
        ? 13.0
        : title.length > 15
            ? 16.0
            : title.length > 11
                ? 19.0
                : 22.0;
    return Container(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: Color(0xFFDBEAFF),
      ),
      padding: EdgeInsets.all(compact ? 9 : 13),
      child: Container(
        decoration: const BoxDecoration(shape: BoxShape.circle, color: _navy),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: compact ? size * 0.8 : size,
                height: 1.1,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: const Color(0xFFC5DCFF),
                  fontSize: compact ? 8.5 : 11,
                  height: 1.25),
            ),
            if (!compact) ...[
              const SizedBox(height: 6),
              const Text('Tap a branch to explore',
                  style: TextStyle(color: Color(0xFFC5DCFF), fontSize: 10)),
            ],
          ],
        ),
      ),
    );
  }
}

class _Node extends StatelessWidget {
  const _Node({required this.node, required this.onTap, this.compact = false});

  final LivingNode node;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final n = node;
    if (n.circle) {
      return Material(
        color: Colors.white,
        shape: CircleBorder(side: BorderSide(color: n.color, width: 3)),
        elevation: 3,
        shadowColor: const Color(0x332F5275),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Container(
            margin: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: n.color.withValues(alpha: 0.08),
            ),
            padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (n.icon != null)
                  Icon(n.icon, color: n.color, size: compact ? 20 : 26),
                const SizedBox(height: 3),
                Text(
                  n.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: compact ? 10 : 11.5,
                    height: 1.15,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF183152),
                  ),
                ),
                const SizedBox(height: 3),
                Text(n.subtitle,
                    maxLines: 1,
                    style: TextStyle(
                        fontSize: compact ? 9 : 10,
                        color: const Color(0xFF68809B))),
              ],
            ),
          ),
        ),
      );
    }
    final small = n.size.height < 50;
    final badge = n.badge;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: Material(
            color: n.faint ? n.color.withValues(alpha: 0.06) : Colors.white,
            elevation: n.faint ? 0 : 2,
            shadowColor: const Color(0x261A3664),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(13),
              side: BorderSide(
                  color: n.faint
                      ? n.color.withValues(alpha: 0.5)
                      : const Color(0xFFDBE5F1)),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Row(
                children: [
                  if (!n.faint) Container(width: 5, color: n.color),
                  if (n.icon != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 9),
                      child:
                          Icon(n.icon, size: small ? 17 : 20, color: n.color),
                    ),
                  Expanded(
                    child: Padding(
                      padding:
                          EdgeInsets.fromLTRB(9, 0, badge == null ? 9 : 4, 0),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            n.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: n.title.length > 22 ? 11.5 : 13,
                              fontWeight: FontWeight.w700,
                              color:
                                  n.faint ? n.color : const Color(0xFF1A2C48),
                            ),
                          ),
                          if (n.subtitle.isNotEmpty)
                            Text(
                              n.subtitle,
                              maxLines: small ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 10,
                                  height: 1.25,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF8190A5)),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (badge != null)
          Positioned(
            right: -6,
            top: -9,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: badge == 'Overdue'
                    ? const Color(0xFFFFE9E9)
                    : const Color(0xFFFFF2DA),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white, width: 1.5),
              ),
              child: Text(
                badge,
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  color: badge == 'Overdue'
                      ? const Color(0xFFBB3A45)
                      : const Color(0xFFA46B07),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Edges extends CustomPainter {
  _Edges(this.edges, this.origin);

  final List<LivingEdge> edges;
  final Offset origin;

  @override
  void paint(Canvas canvas, Size size) {
    for (final e in edges) {
      final p = [for (final o in e.points) origin + o];
      final path = Path()..moveTo(p.first.dx, p.first.dy);
      if (e.curve && p.length == 3) {
        path.quadraticBezierTo(p[1].dx, p[1].dy, p[2].dx, p[2].dy);
      } else {
        for (final o in p.skip(1)) {
          path.lineTo(o.dx, o.dy);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = e.color.withValues(alpha: e.sub ? 0.46 : 0.62)
          ..strokeWidth = e.sub ? 1.4 : 2.4
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _Edges old) =>
      old.edges != edges || old.origin != origin;
}

// --- Home card preview ------------------------------------------------------

/// The family and its pillars, small enough for Home's map card. Tapping a
/// pillar opens the full map there; tapping elsewhere opens it at the top.
class LivingMapPreview extends StatelessWidget {
  const LivingMapPreview({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final data = buildLivingData(state);
    final nodes = <LivingNode>[];
    final edges = <LivingEdge>[];
    final n = data.pillars.length;
    final leftCount = (n / 2).ceil();
    for (final (s, list) in [
      data.pillars.take(leftCount).toList(),
      data.pillars.skip(leftCount).toList(),
    ].indexed) {
      final side = s == 0 ? -1.0 : 1.0;
      for (final (k, p) in list.indexed) {
        final m = list.length;
        final y = m <= 1 ? 0.0 : -205 + 410 * k / (m - 1);
        final x = side * ((k == 0 || k == m - 1) ? 128 : 162);
        final d = math.max(1.0, math.sqrt(x * x + y * y));
        edges.add(LivingEdge([
          Offset(x / d * 66, y / d * 66),
          Offset(x * .5, y * .5),
          Offset(x, y),
        ], p.pillar.color, curve: true));
        nodes.add(LivingNode(
          at: Offset(x, y),
          size: const Size(104, 104),
          title: p.pillar.name,
          subtitle: '${data.countIn(p)} records',
          icon: p.pillar.icon,
          color: p.pillar.color,
          target: LivingTarget.pillar(p.pillar.id),
          circle: true,
        ));
      }
    }
    final layout = LivingLayout(
      nodes: nodes,
      edges: edges,
      reach: const Size(150, 220),
      centreTitle: data.familyName,
      centreSubtitle: '${data.total} records',
    );
    void open([LivingTarget target = const LivingTarget.home()]) =>
        Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => LivingMapScreen(initial: target)));
    return GestureDetector(
      onTap: open,
      behavior: HitTestBehavior.opaque,
      child: FittedBox(
        fit: BoxFit.contain,
        child: _LivingCanvas(
          layout: layout,
          compact: true,
          onTap: (n) => open(n.target ?? const LivingTarget.home()),
        ),
      ),
    );
  }
}

// --- Full screen ----------------------------------------------------------------

/// The family's living map: the family, its pillars, their categories, the
/// records in them and each record's key facts — one level at a time, each
/// fitted to the screen.
class LivingMapScreen extends StatefulWidget {
  const LivingMapScreen({super.key, this.initial = const LivingTarget.home()});

  final LivingTarget initial;

  @override
  State<LivingMapScreen> createState() => _LivingMapScreenState();
}

class _LivingMapScreenState extends State<LivingMapScreen> {
  late LivingTarget _at = widget.initial;
  final List<LivingTarget> _history = [];
  final _camera = TransformationController();
  final _search = TextEditingController();
  String _query = '';
  String? _member;
  bool _details = false;
  Size _viewport = Size.zero;
  double _baseZoom = 1;
  LivingTarget? _fittedFor;
  Size? _fittedViewport;
  final Map<String, Map<String, String>> _values = {};

  @override
  void dispose() {
    _camera.dispose();
    _search.dispose();
    super.dispose();
  }

  void _go(LivingTarget t) {
    if (t == _at) return;
    setState(() {
      _history.add(_at);
      _at = t;
      _details = false;
    });
    if (t.level == LivingLevel.record) _open(t.id);
  }

  void _back() {
    if (_details) {
      setState(() => _details = false);
    } else if (_history.isNotEmpty) {
      setState(() => _at = _history.removeLast());
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _home() => setState(() {
        _history.clear();
        _at = const LivingTarget.home();
        _details = false;
      });

  /// Opens a record's values on this device for its facts (nominee, who it
  /// belongs to). Amounts and numbers are never shown on the map.
  Future<void> _open(String id) async {
    if (_values.containsKey(id)) return;
    final state = context.read<AppState>();
    final r = [...state.records, ...state.sharedInFamily]
        .where((r) => r.id == id)
        .firstOrNull;
    if (r == null) return;
    try {
      final v = await state.decryptRecord(r);
      if (mounted) setState(() => _values[id] = v);
    } catch (_) {
      // Not openable on this device: the facts show without them.
    }
  }

  Record? _record(AppState state, String id) => [
        ...state.records,
        ...state.sharedInFamily
      ].where((r) => r.id == id).firstOrNull;

  void _openRecordPage(String id) {
    final state = context.read<AppState>();
    final r = _record(state, id);
    if (r == null) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => r.ownerUserId == state.userId
          ? RecordDetailScreen(record: r)
          : SharedRecordScreen(
              item: SharedWithMeItem.fromRecord(r,
                  familyName: state.activeFamily?.name ?? ''),
            ),
    ));
  }

  Future<void> _add([String? categoryId]) async {
    final state = context.read<AppState>();
    final family = state.activeFamily;
    if (family == null || family.isGuest) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Switch to your own family to add records.')));
      return;
    }
    final category = categoryId == null
        ? null
        : state.categories.where((c) => c.id == categoryId).firstOrNull;
    if (category == null) {
      await showAddRecordPicker(context);
      return;
    }
    await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => AddRecordScreen(category: category)));
  }

  void _tapNode(LivingNode n) {
    switch (n.action) {
      case LivingAction.addRecord:
        _add(n.categoryId);
      case LivingAction.openRecord:
        if (n.target != null) _openRecordPage(n.target!.id);
      case LivingAction.go:
        if (n.target != null) _go(n.target!);
    }
  }

  // --- Camera -----------------------------------------------------------

  static const _bottomSafe = 64.0;

  void _fit(LivingLayout layout) {
    final canvas = _LivingCanvas.canvasSize(layout);
    final w = _viewport.width, h = _viewport.height;
    final visibleW = math.max(80.0, w - 24);
    final visibleH = math.max(85.0, h - 16 - _bottomSafe);
    _baseZoom = math
        .min(
          math.min(visibleW / (2 * layout.reach.width),
              visibleH / (2 * layout.reach.height)),
          1.45,
        )
        .clamp(0.05, 1.45);
    _setZoom(_baseZoom, canvas, centreY: 8 + visibleH / 2);
  }

  void _setZoom(double z, Size canvas, {double? centreY}) {
    final tx = _viewport.width / 2 - canvas.width / 2 * z;
    final cy = centreY ?? (_viewport.height - _bottomSafe) / 2;
    final ty = cy - canvas.height / 2 * z;
    _camera.value = Matrix4(z, 0, 0, 0, 0, z, 0, 0, 0, 0, z, 0, tx, ty, 0, 1);
  }

  void _zoomTo(double times, LivingLayout layout) =>
      _setZoom(_baseZoom * times, _LivingCanvas.canvasSize(layout));

  // --- Details panel --------------------------------------------------------

  Widget _item({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
    String? badge,
  }) =>
      Container(
        margin: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Color(0xFFE4EAF3)),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(11),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10)),
                    child: Icon(icon, size: 19, color: color),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 13)),
                        const SizedBox(height: 2),
                        Text(subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                const TextStyle(fontSize: 11, color: _muted)),
                      ],
                    ),
                  ),
                  if (badge != null)
                    Text(badge,
                        style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: badge == 'Overdue'
                                ? const Color(0xFFBB3A45)
                                : const Color(0xFFA46B07)))
                  else
                    const Icon(Icons.chevron_right, color: Color(0xFF96ABC5)),
                ],
              ),
            ),
          ),
        ),
      );

  Widget _stat(String value, String label) => Expanded(
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF5F8FD),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE8EEF6)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(value,
                  style: const TextStyle(
                      fontSize: 19, fontWeight: FontWeight.w800, color: _ink)),
              Text(label, style: const TextStyle(fontSize: 11, color: _muted)),
            ],
          ),
        ),
      );

  Widget _panel(LivingData data, LivingLayout layout) {
    final state = context.read<AppState>();
    late final String eyebrow;
    late final String title;
    late final String subtitle;
    final body = <Widget>[];
    final openTasks = state.activities.where((a) => !a.isDone).length;
    switch (_at.level) {
      case LivingLevel.home:
        eyebrow = 'Your connected world';
        title = data.familyName;
        subtitle = 'Everything your family keeps in Tijori, by life pillar.';
        body.addAll([
          Row(children: [
            _stat('${data.total}', 'Records'),
            const SizedBox(width: 9),
            _stat('$openTasks', 'Open tasks'),
          ]),
          const SizedBox(height: 18),
          const Text('EXPLORE A LIFE PILLAR',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: .8)),
          const SizedBox(height: 10),
          for (final p in data.pillars)
            _item(
              title: p.pillar.name,
              subtitle: p.categories.map((c) => c.name).join(' · '),
              icon: p.pillar.icon,
              color: p.pillar.color,
              onTap: () => _go(LivingTarget.pillar(p.pillar.id)),
            ),
        ]);
      case LivingLevel.pillar:
        final p = data.pillars.firstWhere((p) => p.pillar.id == _at.id);
        eyebrow = 'Life pillar';
        title = p.pillar.name;
        subtitle = p.pillar.description;
        body.addAll([
          Row(children: [
            _stat('${data.countIn(p)}', 'Records'),
            const SizedBox(width: 9),
            _stat('${p.categories.length}', 'Categories'),
          ]),
          const SizedBox(height: 18),
          for (final c in p.categories)
            _item(
              title: c.name,
              subtitle: '${data.recordsIn(c.id).length} records',
              icon: data.categoryIcon(c),
              color: p.pillar.color,
              badge: data.badgeFor(data.recordsIn(c.id)),
              onTap: () => _go(LivingTarget.category(c.id)),
            ),
        ]);
      case LivingLevel.category:
        final c = data.category(_at.id)!;
        final color = data.pillarOf(c.id)?.pillar.color ?? TijoriTheme.accent;
        final recs = data.recordsIn(c.id);
        eyebrow = '${data.pillarOf(c.id)?.pillar.name ?? ''} · category';
        title = c.name;
        subtitle = 'Tap a record to see its key facts.';
        body.addAll([
          Row(children: [
            _stat('${recs.length}', 'Records'),
            const SizedBox(width: 9),
            _stat(
                '${recs.where((r) => data.openTasksFor(r.id).isNotEmpty).length}',
                'With open tasks'),
          ]),
          const SizedBox(height: 18),
          for (final r in recs)
            _item(
              title: r.title.isEmpty ? r.subtype : r.title,
              subtitle: [
                if (r.subtype.isNotEmpty) r.subtype,
                r.ownerUserId == state.userId ? 'You' : r.ownerName
              ].join(' · '),
              icon: data.categoryIcon(c),
              color: color,
              badge: data.badgeFor([r]),
              onTap: () => _go(LivingTarget.record(r.id)),
            ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: () => _add(c.id),
            icon: const Icon(Icons.add),
            label: Text('Add ${c.name} record'),
          ),
        ]);
      case LivingLevel.record:
        final r = _record(state, _at.id);
        eyebrow = 'Record';
        title = layout.centreTitle;
        subtitle = layout.centreSubtitle;
        body.addAll([
          for (final f in r == null ? const <LivingFact>[] : data.factsFor(r))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 110,
                    child: Text(f.label,
                        style: const TextStyle(fontSize: 12, color: _muted)),
                  ),
                  Expanded(
                    child: Text(f.value,
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () => _openRecordPage(_at.id),
            icon: const Icon(Icons.open_in_new, size: 18),
            label: const Text('Open record'),
          ),
          const SizedBox(height: 8),
          const Text(
            'Amounts and account numbers stay inside the record.',
            style: TextStyle(fontSize: 11, color: _muted),
          ),
        ]);
    }
    return Material(
      color: Colors.white,
      elevation: 8,
      shadowColor: const Color(0x33244670),
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 8, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(eyebrow.toUpperCase(),
                            style: const TextStyle(
                                fontSize: 10,
                                letterSpacing: 1.6,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF5986C7))),
                        const SizedBox(height: 6),
                        Text(title,
                            style: const TextStyle(
                                fontSize: 20,
                                height: 1.15,
                                fontWeight: FontWeight.w800,
                                color: _ink)),
                        const SizedBox(height: 4),
                        Text(subtitle,
                            style:
                                const TextStyle(fontSize: 12, color: _muted)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close details',
                    onPressed: () => setState(() => _details = false),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
                children: body,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --- Building ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final data =
        buildLivingData(state, member: _member, query: _query, values: _values);
    // Members who added records, for the filter.
    final owners = <String, String>{
      for (final r in [...state.records, ...state.sharedInFamily])
        r.ownerUserId: r.ownerUserId == state.userId
            ? 'You'
            : (r.ownerName.isEmpty ? 'A family member' : r.ownerName),
    };
    final wide = MediaQuery.sizeOf(context).width >= 760;

    return PopScope(
      canPop: _history.isEmpty && !_details,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF4F9FF),
        appBar: AppBar(
          backgroundColor: Colors.white,
          foregroundColor: _ink,
          title: const Text('Family map'),
          actions: [
            TextButton.icon(
              onPressed: () => showFamilySwitcher(context),
              icon: const Icon(Icons.family_restroom, size: 18),
              label: Text(state.activeFamily?.name ?? 'Family',
                  overflow: TextOverflow.ellipsis),
            ),
            IconButton(
              tooltip: 'Add record',
              onPressed: _add,
              icon: const Icon(Icons.add_circle_outline),
            ),
          ],
        ),
        body: Column(
          children: [
            Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Column(
                children: [
                  if (learnAboutTijoriEnabled)
                    MapViewSwitch(
                      learn: false,
                      onChanged: (learn) {
                        if (learn) {
                          Navigator.of(context).pushReplacement(
                              MaterialPageRoute(
                                  builder: (_) => const LearnTijoriScreen()));
                        }
                      },
                    ),
                  if (learnAboutTijoriEnabled) const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 42,
                          child: TextField(
                            controller: _search,
                            onChanged: (v) => setState(() => _query = v),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: 'Search records',
                              prefixIcon: const Icon(Icons.search, size: 20),
                              suffixIcon: _query.isEmpty
                                  ? null
                                  : IconButton(
                                      tooltip: 'Clear search',
                                      onPressed: () => setState(() {
                                        _search.clear();
                                        _query = '';
                                      }),
                                      icon: const Icon(Icons.close, size: 18),
                                    ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      PopupMenuButton<String?>(
                        tooltip: 'Filter by member',
                        initialValue: _member,
                        onSelected: (v) => setState(() => _member = v),
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                              value: null, child: Text('Everyone')),
                          for (final e in owners.entries)
                            PopupMenuItem(value: e.key, child: Text(e.value)),
                        ],
                        child: Container(
                          height: 42,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            border: Border.all(color: const Color(0xFFDFE7F1)),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.person_outline, size: 18),
                              const SizedBox(width: 4),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 90),
                                child: Text(
                                  _member == null
                                      ? 'Everyone'
                                      : (owners[_member] ?? 'Member'),
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13),
                                ),
                              ),
                              const Icon(Icons.arrow_drop_down),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(builder: (context, constraints) {
                _viewport = constraints.biggest;
                final tall = _viewport.height > _viewport.width * 1.15;
                final layout = layoutLiving(data, _at, tall: tall);
                if (_fittedFor != _at || _fittedViewport != _viewport) {
                  _fittedFor = _at;
                  _fittedViewport = _viewport;
                  // Each level opens fitted to the screen.
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _fit(layout);
                  });
                }
                final panelW = math.min(400.0, _viewport.width);
                return Stack(
                  children: [
                    Positioned.fill(
                      child: InteractiveViewer(
                        transformationController: _camera,
                        constrained: false,
                        minScale: 0.04,
                        maxScale: 6,
                        boundaryMargin: const EdgeInsets.all(double.infinity),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          child: KeyedSubtree(
                            key: ValueKey(_at),
                            child:
                                _LivingCanvas(layout: layout, onTap: _tapNode),
                          ),
                        ),
                      ),
                    ),
                    // Map buttons.
                    Positioned(
                      left: 8,
                      top: 8,
                      child: Row(
                        children: [
                          _MapButton(
                            label: 'Back',
                            icon: Icons.arrow_back,
                            onTap: _history.isEmpty && !_details ? null : _back,
                          ),
                          const SizedBox(width: 6),
                          _MapButton(
                              icon: Icons.home_outlined,
                              tooltip: 'Map home',
                              onTap: _home),
                        ],
                      ),
                    ),
                    Positioned(
                      right: 8,
                      top: 8,
                      child: _MapButton(
                        label: _at.level == LivingLevel.record
                            ? 'Record details'
                            : 'Explore details',
                        icon: Icons.view_list_outlined,
                        onTap: () => setState(() => _details = !_details),
                      ),
                    ),
                    // Zoom presets.
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 10,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.96),
                            borderRadius: BorderRadius.circular(40),
                            border: Border.all(color: const Color(0xFFE2E9F4)),
                            boxShadow: const [
                              BoxShadow(
                                  color: Color(0x23284979),
                                  blurRadius: 18,
                                  offset: Offset(0, 6)),
                            ],
                          ),
                          child: AnimatedBuilder(
                            animation: _camera,
                            builder: (_, __) {
                              final ratio =
                                  _camera.value.getMaxScaleOnAxis() / _baseZoom;
                              return Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (final z in const [0.5, 1.0, 2.0, 3.0])
                                    _ZoomChip(
                                      label:
                                          '${z == z.roundToDouble() ? z.toInt() : z}×',
                                      selected: (ratio - z).abs() < 0.08,
                                      onTap: () => _zoomTo(z, layout),
                                    ),
                                  IconButton(
                                    tooltip: 'Fit the map',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () => _fit(layout),
                                    icon: const Icon(Icons.fit_screen_outlined),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                    // Details: from the right on wide screens, from the
                    // bottom on phones.
                    if (wide)
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        top: 0,
                        bottom: 0,
                        width: panelW,
                        right: _details ? 0 : -panelW - 20,
                        child: _panel(data, layout),
                      )
                    else
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOutCubic,
                        left: 0,
                        right: 0,
                        height: _viewport.height * 0.72,
                        bottom: _details ? 0 : -_viewport.height,
                        child: ClipRRect(
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(20)),
                          child: _panel(data, layout),
                        ),
                      ),
                  ],
                );
              }),
            ),
            // Every category, for quick jumps.
            Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xFFDBE6F3))),
              ),
              child: SafeArea(
                top: false,
                child: SizedBox(
                  height: 52,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    children: [
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.only(right: 8),
                          child: Text('CATEGORIES',
                              style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.1,
                                  color: Color(0xFF6A809D))),
                        ),
                      ),
                      for (final p in data.pillars)
                        for (final c in p.categories)
                          Padding(
                            padding: const EdgeInsets.only(right: 7),
                            child: _CategoryChip(
                              label: c.name,
                              color: p.pillar.color,
                              count: data.recordsIn(c.id).length,
                              selected: _at.level == LivingLevel.category &&
                                  _at.id == c.id,
                              onTap: () => _go(LivingTarget.category(c.id)),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MapButton extends StatelessWidget {
  const _MapButton({this.label, this.icon, this.tooltip, required this.onTap});

  final String? label;
  final IconData? icon;
  final String? tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final button = Material(
      color: Colors.white.withValues(alpha: 0.96),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFE3EAF4)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Opacity(
          opacity: onTap == null ? 0.35 : 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null)
                  Icon(icon, size: 18, color: const Color(0xFF184781)),
                if (icon != null && label != null) const SizedBox(width: 5),
                if (label != null)
                  Text(label!,
                      style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF184781))),
              ],
            ),
          ),
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

class _ZoomChip extends StatelessWidget {
  const _ZoomChip(
      {required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 1),
        child: Material(
          color: selected ? const Color(0xFF123E86) : Colors.transparent,
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              child: Text(label,
                  style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                      color:
                          selected ? Colors.white : const Color(0xFF4E6483))),
            ),
          ),
        ),
      );
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.label,
    required this.color,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? const Color(0xFF153E83) : const Color(0xFFF8FBFF),
        shape: StadiumBorder(
          side: BorderSide(
              color:
                  selected ? const Color(0xFF153E83) : const Color(0xFFD9E5F2)),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration:
                      BoxDecoration(color: color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
                Text(
                  count == 0 ? label : '$label · $count',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : const Color(0xFF26405E),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
