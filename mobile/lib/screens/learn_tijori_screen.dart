import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/features.dart';
import '../core/learn_tijori.dart';
import '../state/app_state.dart';
import '../widgets/activity_widgets.dart' show showActivityEditor;
import '../widgets/home_widgets.dart' show showAddRecordPicker;
import 'family_universe_screen.dart';
import 'living_map_screen.dart';
import 'people_screen.dart' show showAddPersonSheet;

// The map's own world, as in the mockup: a wide canvas with the centre in
// the middle, five branches each side and a column of topics further out.
const _worldW = 3100.0;
const _worldH = 2050.0;
const _centre = Offset(1550, 1025);
const _rootW = 355.0;
const _rootH = 144.0;
const _branchW = 310.0;
const _branchH = 86.0;
const _topicW = 310.0;
const _topicH = 66.0;
const _rowYs = [310.0, 665.0, 1025.0, 1385.0, 1735.0];
const _blue = Color(0xFF245BD5);
const _ink = Color(0xFF15284A);

Offset _branchPos(LearnBranch b) {
  final side = learnBranches.where((x) => x.left == b.left).toList();
  return Offset(b.left ? 945 : 2155, _rowYs[side.indexOf(b)]);
}

/// Where a branch's topics sit, top to bottom.
List<Offset> _topicPositions(LearnBranch b) {
  final p = _branchPos(b);
  final n = b.topics.length;
  final spacing = n > 10 ? 94.0 : 104.0;
  final first = (p.dy - (n - 1) / 2 * spacing)
      .clamp(140.0, _worldH - (n - 1) * spacing - 120);
  return [
    for (var i = 0; i < n; i++)
      Offset(b.left ? 400 : 2700, first + i * spacing),
  ];
}

/// Opens the app's real add screens from the map's buttons.
Future<void> runLearnAction(BuildContext context, LearnAction action) async {
  final state = context.read<AppState>();
  final family = state.activeFamily;
  void tell(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));
  if (family == null) {
    tell('Create your family first.');
    return;
  }
  switch (action) {
    case LearnAction.family:
      if (!family.isOwner) {
        tell("Only the family's owner can add people.");
        return;
      }
      await showAddPersonSheet(context);
    case LearnAction.asset:
      if (family.isGuest) {
        tell('Switch to your own family to add records.');
        return;
      }
      await showAddRecordPicker(context);
    case LearnAction.task:
      if (family.isGuest) {
        tell('Switch to your own family to add tasks.');
        return;
      }
      if (state.records.isEmpty) {
        tell('Add a record first, then add tasks to it.');
        return;
      }
      await showActivityEditor(context);
    case LearnAction.none:
      return;
  }
}

/// "Your family | Learn about Tijori" switch above the family maps.
class MapViewSwitch extends StatelessWidget {
  const MapViewSwitch(
      {super.key, required this.learn, required this.onChanged});

  final bool learn;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget option(String label, IconData icon, bool value) {
      final on = learn == value;
      return Expanded(
        child: Material(
          color: on ? _blue : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          child: InkWell(
            borderRadius: BorderRadius.circular(11),
            onTap: on ? null : () => onChanged(value),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon,
                      size: 16,
                      color: on ? Colors.white : const Color(0xFF2B5A9C)),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: on ? Colors.white : const Color(0xFF2B5A9C),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFD5E4F5)),
      ),
      child: Row(
        children: [
          option('Your family', Icons.hub_outlined, false),
          const SizedBox(width: 4),
          option('Learn about Tijori', Icons.lightbulb_outline, true),
        ],
      ),
    );
  }
}

/// The small version shown in Home's map card: the centre and its ten
/// branches. Tapping anywhere opens the full map.
class LearnMapPreview extends StatelessWidget {
  const LearnMapPreview({super.key, required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final left = learnBranches.where((b) => b.left).toList();
    final right = learnBranches.where((b) => !b.left).toList();
    Widget chip(LearnBranch b) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: b.color.withValues(alpha: 0.4)),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x141C3863),
                  blurRadius: 10,
                  offset: Offset(0, 4)),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                    color: b.soft, borderRadius: BorderRadius.circular(8)),
                child: Icon(b.icon, size: 16, color: b.color),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  b.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 10.5,
                      height: 1.15,
                      fontWeight: FontWeight.w800,
                      color: _ink),
                ),
              ),
            ],
          ),
        );
    Widget column(List<LearnBranch> bs) => Column(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [for (final b in bs) chip(b)],
        );

    return GestureDetector(
      onTap: onOpen,
      behavior: HitTestBehavior.opaque,
      child: CustomPaint(
        painter: _PreviewLines(),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
          child: Row(
            children: [
              Expanded(child: column(left)),
              const SizedBox(width: 10),
              SizedBox(
                width: 92,
                child: Center(
                  child: Container(
                    width: 92,
                    height: 92,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        colors: [Color(0xFF1745A7), Color(0xFF2F70E2)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      boxShadow: [
                        BoxShadow(
                            color: _blue.withValues(alpha: 0.3),
                            blurRadius: 22,
                            offset: const Offset(0, 8)),
                      ],
                    ),
                    child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.account_balance,
                            color: Colors.white, size: 26),
                        SizedBox(height: 4),
                        Text('Tijori.ai',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: column(right)),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewLines extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final centre = Offset(size.width / 2, size.height / 2);
    final colW = (size.width - 20 - 92 - 20) / 2;
    final ys = [for (var i = 0; i < 5; i++) size.height * (i + 0.5) / 5];
    final lefts = learnBranches.where((b) => b.left).toList();
    final rights = learnBranches.where((b) => !b.left).toList();
    for (var i = 0; i < 5; i++) {
      for (final (bs, x) in [
        (lefts, 10 + colW),
        (rights, size.width - 10 - colW)
      ]) {
        final paint = Paint()
          ..color = bs[i].color.withValues(alpha: 0.55)
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke;
        final mid = (x + centre.dx) / 2;
        canvas.drawPath(
          Path()
            ..moveTo(centre.dx, centre.dy)
            ..lineTo(mid, centre.dy)
            ..lineTo(mid, ys[i])
            ..lineTo(x, ys[i]),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Full-screen "Learn about Tijori" mindmap: drag to move, pinch to zoom,
/// tap a branch for its topics and a topic for what it means.
class LearnTijoriScreen extends StatefulWidget {
  const LearnTijoriScreen({super.key});

  @override
  State<LearnTijoriScreen> createState() => _LearnTijoriScreenState();
}

/// What the information panel shows.
class _Info {
  const _Info({
    required this.kicker,
    required this.title,
    required this.icon,
    required this.description,
    this.color = _blue,
    this.soft = const Color(0xFFE8F2FF),
    this.topics = const [],
    this.branch,
    this.action = LearnAction.none,
  });

  final String kicker;
  final String title;
  final IconData icon;
  final String description;
  final Color color;
  final Color soft;
  final List<LearnTopic> topics;

  /// Set for a branch whose topics can be opened from the panel.
  final LearnBranch? branch;
  final LearnAction action;
}

class _LearnTijoriScreenState extends State<LearnTijoriScreen>
    with SingleTickerProviderStateMixin {
  final _camera = TransformationController();
  late final AnimationController _move = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 380));
  Animation<Matrix4>? _moving;
  final _search = TextEditingController();
  Size _viewport = Size.zero;
  bool _placed = false;

  String? _openId;
  int _topic = -1;
  _Info? _info;

  @override
  void initState() {
    super.initState();
    _move.addListener(() {
      if (_moving != null) _camera.value = _moving!.value;
    });
  }

  @override
  void dispose() {
    _move.dispose();
    _camera.dispose();
    _search.dispose();
    super.dispose();
  }

  LearnBranch? get _open =>
      learnBranches.where((b) => b.id == _openId).firstOrNull;

  // --- Camera -------------------------------------------------------------

  Matrix4 _matrix(Offset world, double z) {
    z = z.clamp(0.13, 2.0);
    final tx = _viewport.width / 2 - world.dx * z;
    final ty = _viewport.height / 2 - world.dy * z;
    // Uniform scale on every axis, so getMaxScaleOnAxis reads it back.
    return Matrix4(z, 0, 0, 0, 0, z, 0, 0, 0, 0, z, 0, tx, ty, 0, 1);
  }

  void _goto(Offset world, double z, {bool animate = true}) {
    final target = _matrix(world, z);
    if (!animate || MediaQuery.of(context).disableAnimations) {
      _camera.value = target;
      return;
    }
    _moving = Matrix4Tween(begin: _camera.value, end: target)
        .animate(CurvedAnimation(parent: _move, curve: Curves.easeOutCubic));
    _move.forward(from: 0);
  }

  void _fit({bool animate = true}) {
    final z = math
        .min(
          math.min(
              (_viewport.width - 35) / 1690, (_viewport.height - 200) / 1700),
          0.9,
        )
        .clamp(0.14, 0.9);
    _goto(_centre, z, animate: animate);
  }

  void _focus(LearnBranch b) {
    final desired = _viewport.width < 680 ? 0.48 : 0.68;
    _goto(Offset(b.left ? 630 : 2470, _branchPos(b).dy), desired);
  }

  void _zoom(double f) {
    final m = _camera.value;
    final z = m.getMaxScaleOnAxis();
    final tx = m.getTranslation();
    final centre = Offset(
        (_viewport.width / 2 - tx.x) / z, (_viewport.height / 2 - tx.y) / z);
    _goto(centre, z * f);
  }

  // --- Taps ---------------------------------------------------------------

  void _tapRoot() {
    setState(() {
      _openId = null;
      _topic = -1;
      _info = const _Info(
        kicker: 'Central concept',
        title: 'Tijori.ai — Your Real Tijori',
        icon: Icons.account_balance,
        description: learnTijoriDescription,
      );
    });
    _fit();
  }

  _Info _branchInfo(LearnBranch b) => _Info(
        kicker: 'Mindmap branch',
        title: b.name,
        icon: b.icon,
        description: '${b.description}. Tap the connected topics to learn '
            'how Tijori.ai helps in real family situations.',
        color: b.color,
        soft: b.soft,
        topics: b.topics,
        branch: b,
      );

  void _tapBranch(LearnBranch b) {
    if (_openId == b.id) {
      setState(() {
        _openId = null;
        _topic = -1;
        _info = _branchInfo(b);
      });
      _fit();
      return;
    }
    setState(() {
      _openId = b.id;
      _topic = -1;
      _info = _branchInfo(b);
    });
    _focus(b);
  }

  void _tapTopic(LearnBranch b, int i) {
    final t = b.topics[i];
    setState(() {
      _topic = i;
      _info = _Info(
        kicker: b.name,
        title: t.title,
        icon: t.icon,
        description: '${t.description}. Use this to organise the right '
            'information, supporting documents, contacts, responsibilities '
            'and next steps for your family.',
        color: b.color,
        soft: b.soft,
        action: t.action,
      );
    });
  }

  void _find() {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus();
    for (final b in learnBranches) {
      if (b.name.toLowerCase().contains(q) ||
          b.description.toLowerCase().contains(q)) {
        setState(() {
          _openId = b.id;
          _topic = -1;
          _info = _branchInfo(b);
        });
        _focus(b);
        return;
      }
    }
    for (final b in learnBranches) {
      final i = b.topics.indexWhere(
          (t) => '${t.title} ${t.description}'.toLowerCase().contains(q));
      if (i >= 0) {
        setState(() => _openId = b.id);
        _tapTopic(b, i);
        _focus(b);
        return;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'No match. Try "senior", "bank", "insurance" or "emergency".')));
  }

  void _back() {
    if (_info != null) {
      setState(() => _info = null);
    } else if (_openId != null) {
      setState(() {
        _openId = null;
        _topic = -1;
      });
      _fit();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  // --- Building -----------------------------------------------------------

  Widget _node({
    required Offset at,
    required double w,
    required double h,
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
    required Color soft,
    required VoidCallback onTap,
    String? count,
    String? trailing,
    bool active = false,
    bool topic = false,
  }) {
    return Positioned(
      left: at.dx - w / 2,
      top: at.dy - h / 2,
      width: w,
      height: h,
      child: Material(
        color: Colors.white,
        elevation: active ? 6 : 2,
        shadowColor: const Color(0x401C3863),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(topic ? 16 : 19),
          side: BorderSide(
              color: active ? color : color.withValues(alpha: 0.35),
              width: active ? 2 : 1.5),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(topic ? 16 : 19),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: topic ? 12 : 16),
            child: Row(
              children: [
                Container(
                  width: topic ? 43 : 55,
                  height: topic ? 43 : 55,
                  decoration: BoxDecoration(
                      color: soft,
                      borderRadius: BorderRadius.circular(topic ? 12 : 16)),
                  child: Icon(icon, color: color, size: topic ? 22 : 28),
                ),
                SizedBox(width: topic ? 10 : 13),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: topic ? 14 : 17,
                              height: 1.15,
                              fontWeight: FontWeight.w800,
                              color: _ink)),
                      const SizedBox(height: 3),
                      Text(subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: topic ? 10.5 : 11.5,
                              height: 1.25,
                              color: const Color(0xFF677792))),
                    ],
                  ),
                ),
                if (count != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Text(count,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: color)),
                  ),
                if (trailing != null)
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration:
                        BoxDecoration(color: soft, shape: BoxShape.circle),
                    child: Text(trailing,
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            color: color)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _world() {
    final open = _open;
    final topics = open == null ? const <Offset>[] : _topicPositions(open);
    return SizedBox(
      width: _worldW,
      height: _worldH,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(painter: _Wires(open: open, topics: topics)),
          ),
          // Centre.
          Positioned(
            left: _centre.dx - _rootW / 2,
            top: _centre.dy - _rootH / 2,
            width: _rootW,
            height: _rootH,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(28),
                onTap: _tapRoot,
                child: Ink(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    gradient: const LinearGradient(
                      colors: [
                        Color(0xFF1745A7),
                        Color(0xFF2F70E2),
                        Color(0xFF42A9DC)
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    boxShadow: [
                      BoxShadow(
                          color: const Color(0xFF1A56AC).withValues(alpha: 0.3),
                          blurRadius: 50,
                          offset: const Offset(0, 18)),
                    ],
                  ),
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    children: [
                      Container(
                        width: 75,
                        height: 75,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(23),
                          border: Border.all(
                              color: Colors.white.withValues(alpha: 0.3)),
                        ),
                        child: const Icon(Icons.account_balance,
                            color: Colors.white, size: 38),
                      ),
                      const SizedBox(width: 16),
                      const Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(learnTijoriTitle,
                                  maxLines: 1,
                                  style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 31,
                                      letterSpacing: -1.2,
                                      fontWeight: FontWeight.w800)),
                            ),
                            SizedBox(height: 4),
                            Text(learnTijoriSubtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: Color(0xFFE1ECFF),
                                    fontSize: 12,
                                    height: 1.4)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          for (final b in learnBranches)
            _node(
              at: _branchPos(b),
              w: _branchW,
              h: _branchH,
              icon: b.icon,
              title: b.name,
              subtitle: b.description,
              color: b.color,
              soft: b.soft,
              count: b.countLabel,
              trailing: _openId == b.id ? '−' : '+',
              active: _openId == b.id,
              onTap: () => _tapBranch(b),
            ),
          if (open != null)
            for (final (i, t) in open.topics.indexed)
              _node(
                at: topics[i],
                w: _topicW,
                h: _topicH,
                icon: t.icon,
                title: t.title,
                subtitle: t.description,
                color: open.color,
                soft: open.soft,
                trailing: t.action == LearnAction.none ? '›' : '↗',
                active: _topic == i,
                topic: true,
                onTap: () => _tapTopic(open, i),
              ),
        ],
      ),
    );
  }

  Widget _infoPanel(_Info info) {
    final buttons = <Widget>[
      if (info.branch != null && _openId != info.branch!.id)
        FilledButton(
          onPressed: () => _tapBranch(info.branch!),
          child: Text('Explore ${info.topics.length} connected topics'),
        ),
      if (info.action != LearnAction.none)
        FilledButton.icon(
          onPressed: () => runLearnAction(context, info.action),
          icon: const Icon(Icons.add, size: 18),
          label: Text(switch (info.action) {
            LearnAction.family => 'Add family member',
            LearnAction.asset => 'Add a record',
            _ => 'Add a task',
          }),
        ),
      OutlinedButton(
          onPressed: () => runLearnAction(context, LearnAction.family),
          child: const Text('+ Family')),
      OutlinedButton(
          onPressed: () => runLearnAction(context, LearnAction.asset),
          child: const Text('+ Record')),
      OutlinedButton(
          onPressed: () => runLearnAction(context, LearnAction.task),
          child: const Text('+ Task')),
    ];
    return Material(
      key: const ValueKey('learn-info'),
      color: Colors.white,
      elevation: 3,
      shadowColor: const Color(0x3312396A),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: Color(0xFFD4E2F5)),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: _viewport.height * 0.46),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                        color: info.soft,
                        borderRadius: BorderRadius.circular(14)),
                    child: Icon(info.icon, color: info.color),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(info.kicker.toUpperCase(),
                            style: TextStyle(
                                fontSize: 10,
                                letterSpacing: 1.3,
                                fontWeight: FontWeight.w800,
                                color: info.color)),
                        const SizedBox(height: 3),
                        Text(info.title,
                            style: const TextStyle(
                                fontSize: 18,
                                height: 1.2,
                                fontWeight: FontWeight.w800,
                                color: _ink)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => setState(() => _info = null),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Text(info.description,
                    style: const TextStyle(
                        fontSize: 13, height: 1.5, color: Color(0xFF536781))),
              ),
              if (info.topics.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                      color: const Color(0xFFF2F7FE),
                      borderRadius: BorderRadius.circular(12)),
                  child: Text(
                    'Connected topics: '
                    '${info.topics.take(5).map((t) => t.title).join(' · ')}'
                    '${info.topics.length > 5 ? ' · +${info.topics.length - 5} more' : ''}',
                    style: const TextStyle(
                        fontSize: 12, height: 1.5, color: Color(0xFF375374)),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: buttons),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    return Scaffold(
      backgroundColor: const Color(0xFFF5F9FF),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF5F9FF),
        foregroundColor: _ink,
        title: const Text('Learn about Tijori'),
        actions: [
          IconButton(
            tooltip: 'Center',
            onPressed: () {
              setState(() {
                _openId = null;
                _topic = -1;
                _info = null;
              });
              _goto(_centre, _viewport.width < 680 ? 0.62 : 0.85);
            },
            icon: const Icon(Icons.center_focus_strong_outlined),
          ),
        ],
      ),
      body: LayoutBuilder(builder: (context, constraints) {
        _viewport = constraints.biggest;
        if (!_placed) {
          _placed = true;
          WidgetsBinding.instance
              .addPostFrameCallback((_) => _fit(animate: false));
        }
        return Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: RadialGradient(
                    center: Alignment(0, -0.1),
                    radius: 1.1,
                    colors: [
                      Colors.white,
                      Color(0xFFEFF6FF),
                      Color(0xFFEAF5FF)
                    ],
                  ),
                ),
                child: InteractiveViewer(
                  transformationController: _camera,
                  constrained: false,
                  minScale: 0.13,
                  maxScale: 2,
                  boundaryMargin: const EdgeInsets.all(double.infinity),
                  child: _world(),
                ),
              ),
            ),
            // Switch and search along the top.
            Positioned(
              left: 12,
              right: 12,
              top: 8,
              child: Column(
                children: [
                  MapViewSwitch(
                    learn: true,
                    onChanged: (learn) {
                      if (!learn) {
                        Navigator.of(context).pushReplacement(
                          MaterialPageRoute(
                              builder: (_) => livingFamilyMapEnabled
                                  ? const LivingMapScreen()
                                  : const FamilyUniverseScreen()),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  Material(
                    color: Colors.white,
                    elevation: 2,
                    shadowColor: const Color(0x222A508C),
                    borderRadius: BorderRadius.circular(14),
                    child: TextField(
                      controller: _search,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _find(),
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'Find topics: senior, bank, emergency…',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: IconButton(
                          tooltip: 'Search',
                          onPressed: _find,
                          icon: const Icon(Icons.keyboard_return),
                        ),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Information panel above the controls.
            Positioned(
              left: 10,
              right: 10,
              bottom: 74,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 650),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 250),
                    transitionBuilder: (child, a) => SlideTransition(
                      position:
                          Tween(begin: const Offset(0, 0.3), end: Offset.zero)
                              .animate(a),
                      child: FadeTransition(opacity: a, child: child),
                    ),
                    child: info == null
                        ? const SizedBox.shrink()
                        : KeyedSubtree(
                            key: ValueKey(info.title),
                            child: _infoPanel(info),
                          ),
                  ),
                ),
              ),
            ),
            // Controls.
            Positioned(
              left: 0,
              right: 0,
              bottom: 12,
              child: Center(
                child: Material(
                  color: Colors.white,
                  elevation: 3,
                  shadowColor: const Color(0x33102E58),
                  surfaceTintColor: Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(19),
                    side: const BorderSide(color: Color(0xFFDCE8F6)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                            tooltip: 'Back',
                            onPressed: _back,
                            icon: const Icon(Icons.arrow_back)),
                        IconButton(
                            tooltip: 'Zoom out',
                            onPressed: () => _zoom(1 / 1.3),
                            icon: const Icon(Icons.remove)),
                        AnimatedBuilder(
                          animation: _camera,
                          builder: (_, __) => SizedBox(
                            width: 44,
                            child: Text(
                              '${(_camera.value.getMaxScaleOnAxis() * 100).round()}%',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF667788)),
                            ),
                          ),
                        ),
                        IconButton(
                            tooltip: 'Zoom in',
                            onPressed: () => _zoom(1.3),
                            icon: const Icon(Icons.add)),
                        IconButton.filled(
                            tooltip: 'Fit all branches',
                            onPressed: _fit,
                            icon: const Icon(Icons.fit_screen_outlined)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      }),
    );
  }
}

/// The connector lines: centre to branches, and an open branch to its
/// topics (dashed), each ending in a dot.
class _Wires extends CustomPainter {
  _Wires({required this.open, required this.topics});

  final LearnBranch? open;
  final List<Offset> topics;

  void _elbow(Canvas canvas, Offset a, Offset b, Color color,
      {bool dashed = false}) {
    final mid = (a.dx + b.dx) / 2;
    final path = Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(mid, a.dy)
      ..lineTo(mid, b.dy)
      ..lineTo(b.dx, b.dy);
    final paint = Paint()
      ..color = color.withValues(alpha: 0.76)
      ..strokeWidth = 4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (!dashed) {
      canvas.drawPath(path, paint);
    } else {
      for (final PathMetric m in path.computeMetrics()) {
        for (var d = 0.0; d < m.length; d += 12) {
          canvas.drawPath(m.extractPath(d, d + 6), paint);
        }
      }
    }
    canvas.drawCircle(b, 7, Paint()..color = Colors.white);
    canvas.drawCircle(b, 5.5, Paint()..color = color);
  }

  @override
  void paint(Canvas canvas, Size size) {
    // The dotted backdrop.
    final dots = Paint()..color = const Color(0x3B9EB7D5);
    for (var x = 12.0; x < size.width; x += 24) {
      for (var y = 12.0; y < size.height; y += 24) {
        canvas.drawCircle(Offset(x, y), 1.2, dots);
      }
    }
    for (final b in learnBranches) {
      final p = _branchPos(b);
      final from = _centre + Offset(b.left ? -_rootW / 2 : _rootW / 2, 0);
      final to = p + Offset(b.left ? _branchW / 2 : -_branchW / 2, 0);
      _elbow(canvas, from, to, b.color);
    }
    final o = open;
    if (o != null) {
      final p = _branchPos(o);
      final from = p + Offset(o.left ? -_branchW / 2 : _branchW / 2, 0);
      for (final t in topics) {
        final to = t + Offset(o.left ? _topicW / 2 : -_topicW / 2, 0);
        _elbow(canvas, from, to, o.color, dashed: true);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _Wires old) =>
      old.open != open || old.topics.length != topics.length;
}
