import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

// The light "network" look: sapphire lines, ion-blue rings, white tiles.
const networkInk = Color(0xFF173B61);
const networkCoreInk = Color(0xFF113B64);
const networkCaption = Color(0xFF6084A1);
const networkAccent = Color(0xFF2282BC);
const networkCode = Color(0xFF5891B7);
const networkTeal = Color(0xFF14B8A6);

/// The soft blue stage the map sits on.
BoxDecoration networkStageDecoration({double radius = 0, bool border = true}) =>
    BoxDecoration(
      borderRadius: radius == 0 ? null : BorderRadius.circular(radius),
      border: border ? Border.all(color: const Color(0xFFC9E0F5)) : null,
      gradient: const RadialGradient(
        center: Alignment(0, 0.04),
        radius: 0.95,
        colors: [
          Color(0xFFDFEFFF),
          Color(0xFFF2F8FF),
          Color(0xFFF8FBFF),
          Color(0xFFEDF5FF),
        ],
        stops: [0, 0.44, 0.78, 1],
      ),
      boxShadow: border
          ? const [
              BoxShadow(
                color: Color(0x13204A7D),
                blurRadius: 44,
                offset: Offset(0, 18),
              ),
            ]
          : null,
    );

/// The hub in the middle of the map.
class NetworkCentre {
  const NetworkCentre({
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

/// One node joined to the hub.
class NetworkNode {
  const NetworkNode({
    required this.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.code,
    required this.onTap,
    this.dot = false,
  });

  final String key;
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;

  /// Small label under the node, e.g. "WORLD" (shown as "N-01 / WORLD").
  final String code;
  final VoidCallback onTap;

  /// Has an open task or reminder.
  final bool dot;
}

/// A hub with nodes in two columns, joined by elbow lines. The lines carry
/// flowing dashes and small moving dots, rings turn around the hub and the
/// nodes appear one after another. Nothing moves when the device asks for
/// reduced motion, and the motion pauses while the map is off screen.
class FamilyNetworkMap extends StatefulWidget {
  const FamilyNetworkMap({
    super.key,
    required this.centre,
    required this.nodes,
  });

  final NetworkCentre centre;
  final List<NetworkNode> nodes;

  @override
  State<FamilyNetworkMap> createState() => _FamilyNetworkMapState();
}

class _FamilyNetworkMapState extends State<FamilyNetworkMap>
    with TickerProviderStateMixin {
  /// Seconds since the motion started (drives every looping effect).
  final _clock = ValueNotifier<double>(0);
  late final Ticker _ticker =
      createTicker((elapsed) => _clock.value = elapsed.inMicroseconds / 1e6);
  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: 550 + 48 * widget.nodes.length),
  );

  bool? _still;
  int? _focused;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still == _still) return;
    _still = still;
    if (still) {
      _ticker.stop();
      _clock.value = 0;
      _entrance.value = 1;
    } else {
      if (!_ticker.isActive) _ticker.start();
      if (_entrance.value == 0) _entrance.forward();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _entrance.dispose();
    _clock.dispose();
    super.dispose();
  }

  void _focus(int? i) {
    if (_focused != i) setState(() => _focused = i);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final size = box.biggest;
      final nodes = widget.nodes;
      final n = nodes.length;
      final wide = size.width >= 640;
      final mini = n > 6;
      final tile = wide ? (mini ? 54.0 : 62.0) : (mini ? 46.0 : 52.0);
      final labelWidth =
          wide ? 150.0 : math.min(108.0, math.max(84.0, size.width * 0.29));
      final orb = wide ? 150.0 : (size.width < 360 ? 96.0 : 108.0);
      final centre = Offset(size.width / 2, size.height * 0.46);
      final colX = wide
          ? math.max(labelWidth / 2 + 30, size.width * 0.19)
          : labelWidth / 2 + 4;

      // Even nodes on the left, odd on the right, spread top to bottom.
      final leftCount = (n + 1) ~/ 2;
      final rightCount = n ~/ 2;
      final top = tile / 2 + 10;
      final bottom = size.height - tile / 2 - (wide ? 66 : 58);
      double yAt(int i, int total) =>
          total == 1 ? centre.dy : top + (bottom - top) * i / (total - 1);
      final points = [
        for (var i = 0; i < n; i++)
          i.isEven
              ? Offset(colX, yAt(i ~/ 2, leftCount))
              : Offset(size.width - colX, yAt(i ~/ 2, rightCount)),
      ];
      final paths = [
        for (final p in points) _elbow(centre, p, tile / 2 + 7),
      ];

      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _NetworkPainter(
                  clock: _clock,
                  reveal: _entrance,
                  centre: centre,
                  orbRadius: orb / 2,
                  paths: paths,
                  colors: [for (final node in nodes) node.color],
                  focused: _focused,
                  moving: _still == false,
                ),
              ),
            ),
          ),
          _CoreView(
            centre: widget.centre,
            at: centre,
            size: orb,
            width: wide ? orb + 70 : orb + 14,
            wide: wide,
          ),
          for (var i = 0; i < n; i++)
            Positioned(
              left: points[i].dx - labelWidth / 2,
              top: points[i].dy - tile / 2,
              width: labelWidth,
              child: _NodeView(
                node: nodes[i],
                index: i,
                tile: tile,
                wide: wide,
                entrance: _entrance,
                start: 48 * i / (550 + 48 * n),
                end: (48 * i + 550) / (550 + 48 * n),
                focused: _focused,
                onHover: _focus,
              ),
            ),
        ],
      );
    });
  }
}

/// Centre → node: across, a rounded turn, up or down, and across again.
Path _elbow(Offset c, Offset p, double stopShort) {
  final dir = p.dx < c.dx ? -1.0 : 1.0;
  final elbowX = c.dx + (p.dx - c.dx) * 0.48;
  final dy = p.dy - c.dy;
  final end = p.dx - dir * stopShort;
  final path = Path()..moveTo(c.dx, c.dy);
  if (dy.abs() < 4) return path..lineTo(end, c.dy);
  final r = math.min(12.0, dy.abs() * 0.3);
  final sign = dy.sign;
  return path
    ..lineTo(elbowX - dir * r, c.dy)
    ..quadraticBezierTo(elbowX, c.dy, elbowX, c.dy + sign * r)
    ..lineTo(elbowX, p.dy - sign * r)
    ..quadraticBezierTo(elbowX, p.dy, elbowX + dir * r, p.dy)
    ..lineTo(end, p.dy);
}

/// A darker shade of a node colour, readable on the white tiles.
Color _deepen(Color c) {
  final hsl = HSLColor.fromColor(c);
  return hsl.withLightness(math.min(hsl.lightness, 0.46)).toColor();
}

class _NetworkPainter extends CustomPainter {
  _NetworkPainter({
    required this.clock,
    required this.reveal,
    required this.centre,
    required this.orbRadius,
    required this.paths,
    required this.colors,
    required this.focused,
    required this.moving,
  })  : metrics = [
          for (final p in paths) p.computeMetrics().firstOrNull,
        ],
        super(repaint: Listenable.merge([clock, reveal]));

  final ValueNotifier<double> clock;
  final Animation<double> reveal;
  final Offset centre;
  final double orbRadius;
  final List<Path> paths;
  final List<Color> colors;
  final int? focused;
  final bool moving;
  final List<PathMetric?> metrics;

  static const _ion = Color(0xFF76B3DC);

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.value;
    final shown = reveal.value.clamp(0.0, 1.0);

    canvas.clipRect(Offset.zero & size);
    _grid(canvas, size);
    _scan(canvas, size, t);

    // Orbits (still) and two thin rings turning in opposite directions.
    final w = size.width;
    final orbit = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = const Color(0xFF6D9DC7).withValues(alpha: 0.35);
    _dashedCircle(canvas, centre, math.min(w * .24, 200), 2, 9, 0, orbit);
    _dashedCircle(canvas, centre, math.min(w * .34, 310), 2, 9, 0, orbit);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = _ion.withValues(alpha: 0.35);
    _dashedCircle(
        canvas,
        centre,
        math.max(orbRadius + 6, math.min(w * .155, 125)),
        5,
        13,
        t * 2 * math.pi / 80,
        ring);
    _dashedCircle(
        canvas,
        centre,
        math.max(orbRadius + 18, math.min(w * .19, 159)),
        1,
        11,
        -t * 2 * math.pi / 48,
        ring..color = _ion.withValues(alpha: 0.3));

    // Lines, flowing dashes, travelling dots and end points.
    for (var i = 0; i < paths.length; i++) {
      final metric = metrics[i];
      if (metric == null) continue;
      final dim = focused == null || focused == i ? 1.0 : 0.12;
      final on = focused == i;
      final c = colors[i];
      final a = dim * shown;
      canvas.drawPath(
        paths[i],
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 10
          ..color = c.withValues(alpha: (on ? 0.38 : 0.14) * a)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      canvas.drawPath(
        paths[i],
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = on ? 3.3 : 1.8
          ..color = c.withValues(alpha: (on ? 1 : 0.7) * a),
      );
      // Dashes 3 long, 11 apart, moving outwards.
      final dash = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = on ? 2 : 1
        ..color = c.withValues(alpha: (on ? 1 : 0.57) * a);
      final phase = (t / 16 * 180) % 14;
      for (var d = phase - 14; d < metric.length; d += 14) {
        final from = math.max(0.0, d);
        final to = math.min(metric.length, d + 3);
        if (to > from) canvas.drawPath(metric.extractPath(from, to), dash);
      }
      if (moving) {
        for (var k = 0; k < 2; k++) {
          final period = 3.4 + (i % 3) * 0.7;
          final progress = ((t + i * 0.63 + k * 1.8) / period) % 1;
          final at =
              metric.getTangentForOffset(progress * metric.length)?.position;
          if (at == null) continue;
          final pa = (focused == null || on ? 0.9 : 0.15) * shown;
          final r = k == 0 ? 3.0 : 1.9;
          canvas.drawCircle(
              at,
              r + 3,
              Paint()
                ..color = const Color(0xFF4CD5FF).withValues(alpha: 0.35 * pa)
                ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
          canvas.drawCircle(
              at,
              r,
              Paint()
                ..color = (k == 0 ? c : Colors.white).withValues(alpha: pa));
          canvas.drawCircle(
              at,
              r,
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = k == 0 ? 1.2 : 0.8
                ..color = c.withValues(alpha: pa));
        }
      }
      final end = metric.getTangentForOffset(metric.length)!.position;
      canvas.drawCircle(
          end, 4.5, Paint()..color = Colors.white.withValues(alpha: a));
      canvas.drawCircle(
          end,
          4.5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = c.withValues(alpha: a));
      canvas.drawCircle(end, 1.7, Paint()..color = c.withValues(alpha: a));
    }

    _core(canvas, t);
  }

  /// Faint square grid that fades out towards the edges.
  void _grid(Canvas canvas, Size size) {
    final paint = Paint()
      ..strokeWidth = 1
      ..shader = RadialGradient(colors: [
        const Color(0xFF75A6D3).withValues(alpha: 0.13),
        const Color(0xFF75A6D3).withValues(alpha: 0),
      ]).createShader(Rect.fromCircle(
          center: centre, radius: math.max(size.width, size.height) * 0.62));
    for (var x = 0.0; x <= size.width; x += 34) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = 0.0; y <= size.height; y += 34) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  /// A slow radar-like sweep around the hub.
  void _scan(Canvas canvas, Size size, double t) {
    final radius = math.max(size.width, size.height) * 0.6;
    canvas.save();
    canvas.translate(centre.dx, centre.dy);
    canvas.rotate(t * 2 * math.pi / 55);
    canvas.drawCircle(
      Offset.zero,
      radius,
      Paint()
        ..shader = SweepGradient(
          colors: [
            Colors.transparent,
            const Color(0xFF77D8FC).withValues(alpha: 0.12),
            Colors.transparent,
            Colors.transparent,
            const Color(0xFFA1C5EE).withValues(alpha: 0.09),
            Colors.transparent,
          ],
          stops: const [0, 0.045, 0.105, 0.47, 0.52, 0.59],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: radius)),
    );
    canvas.restore();
  }

  /// The breathing glow and the turning rings around the hub.
  void _core(Canvas canvas, double t) {
    final b = 0.5 - 0.5 * math.cos(t * 2 * math.pi / 6);
    final r = orbRadius;
    canvas.drawCircle(
        centre,
        r + 18,
        Paint()
          ..color = const Color(0xFF3F98E1).withValues(alpha: 0.30 + 0.14 * b)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 26 + 10 * b));
    canvas.drawCircle(centre, r + 31 + 5 * b,
        Paint()..color = const Color(0xFF82C8FC).withValues(alpha: 0.08));
    canvas.drawCircle(centre, r + 12 + 2 * b,
        Paint()..color = const Color(0xFF6EB8ED).withValues(alpha: 0.15));
    // Dashed ring close to the hub.
    _dashedCircle(
        canvas,
        centre,
        r + 9,
        4,
        4,
        t * 2 * math.pi / 24,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = const Color(0xFF5299D5).withValues(alpha: 0.7));
    // Outer ring with tick marks, turning the other way.
    final tickRing = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0xFF73B4E6).withValues(alpha: 0.42);
    canvas.drawCircle(centre, r + 22, tickRing);
    final ticks = Paint()
      ..strokeWidth = 1.2
      ..color = const Color(0xFF63A1D4).withValues(alpha: 0.75);
    final turn = -t * 2 * math.pi / 50;
    for (var k = 0; k < 24; k++) {
      final a = turn + k * math.pi / 12;
      final dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(centre + dir * (r + 19), centre + dir * (r + 22), ticks);
    }
  }

  static void _dashedCircle(Canvas canvas, Offset c, double r, double dash,
      double gap, double rotation, Paint paint) {
    if (r <= 0) return;
    final count = (2 * math.pi * r / (dash + gap)).floor();
    if (count < 1) return;
    final step = 2 * math.pi / count;
    final sweep = step * dash / (dash + gap);
    final rect = Rect.fromCircle(center: c, radius: r);
    for (var i = 0; i < count; i++) {
      canvas.drawArc(rect, rotation + i * step, sweep, false, paint);
    }
  }

  @override
  bool shouldRepaint(_NetworkPainter old) =>
      old.centre != centre ||
      old.orbRadius != orbRadius ||
      old.focused != focused ||
      old.moving != moving ||
      old.paths.length != paths.length ||
      !_sameColors(old.colors, colors) ||
      !_samePaths(old, this);

  static bool _sameColors(List<Color> a, List<Color> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _samePaths(_NetworkPainter a, _NetworkPainter b) {
    for (var i = 0; i < a.metrics.length; i++) {
      if (a.metrics[i]?.length != b.metrics[i]?.length) return false;
    }
    return true;
  }
}

class _CoreView extends StatelessWidget {
  const _CoreView({
    required this.centre,
    required this.at,
    required this.size,
    required this.width,
    required this.wide,
  });

  final NetworkCentre centre;
  final Offset at;
  final double size;
  final double width;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final inner = size * 0.716;
    return Positioned(
      left: at.dx - width / 2,
      top: at.dy - size / 2,
      width: width,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            button: centre.onTap != null,
            label: '${centre.title}, ${centre.subtitle}',
            child: GestureDetector(
              onTap: centre.onTap,
              child: Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFF70A8D5)),
                  gradient: const RadialGradient(
                    center: Alignment(-0.38, -0.54),
                    radius: 0.95,
                    colors: [
                      Colors.white,
                      Color(0xFFF4FBFF),
                      Color(0xFFD3EAFF),
                      Color(0xFFB5D9F5),
                    ],
                    stops: [0, 0.28, 0.66, 1],
                  ),
                ),
                child: Container(
                  width: inner,
                  height: inner,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.fromBorderSide(
                        BorderSide(color: Color(0xFF8FC3EB))),
                    gradient: RadialGradient(
                        colors: [Colors.white, Color(0xFFE3F3FF)]),
                    boxShadow: [
                      BoxShadow(
                        color: Color(0x243895D6),
                        blurRadius: 14,
                        offset: Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (centre.letter != null)
                        Text(
                          centre.letter!,
                          style: TextStyle(
                            fontSize: size * 0.27,
                            height: 1,
                            fontWeight: FontWeight.w800,
                            color: const Color(0xFF1D72AA),
                          ),
                        )
                      else
                        Icon(centre.icon,
                            size: size * 0.27, color: const Color(0xFF1D72AA)),
                      SizedBox(height: size * 0.05),
                      Text(
                        centre.tag,
                        style: TextStyle(
                          fontSize: wide ? 8 : 7,
                          letterSpacing: 1.8,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF427BAA),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SizedBox(height: wide ? 16 : 12),
          Text(
            centre.title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: wide ? 17 : 14,
              height: 1.2,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              color: networkCoreInk,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            centre.subtitle,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: wide ? 10.5 : 9.5,
              color: const Color(0xFF5781A2),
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
    required this.index,
    required this.tile,
    required this.wide,
    required this.entrance,
    required this.start,
    required this.end,
    required this.focused,
    required this.onHover,
  });

  final NetworkNode node;
  final int index;
  final double tile;
  final bool wide;
  final Animation<double> entrance;
  final double start;
  final double end;
  final int? focused;
  final ValueChanged<int?> onHover;

  @override
  Widget build(BuildContext context) {
    final c = node.color;
    final ink = _deepen(c);
    final on = focused == index;
    final tileView = AnimatedScale(
      scale: on ? 1.08 : 1,
      duration: const Duration(milliseconds: 220),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Two soft, slightly offset halo rings behind the tile.
          for (final (dx, dy, alpha) in const [
            (0.0, 0.0, 0.32),
            (0.06, -0.05, 0.18),
          ])
            Positioned(
              left: -tile * 0.16 + tile * dx,
              top: -tile * 0.16 + tile * dy,
              width: tile * 1.32,
              height: tile * 1.32,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: c.withValues(alpha: alpha), width: 1.2),
                  ),
                ),
              ),
            ),
          Container(
            width: tile,
            height: tile,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(tile * 0.3),
              border: Border.all(
                  color: Color.lerp(const Color(0xFFBADCF4), c, 0.35)!),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Colors.white,
                  const Color(0xFFF5FAFF),
                  Color.lerp(const Color(0xFFE3F2FF), c, 0.14)!,
                ],
                stops: const [0, 0.4, 1],
              ),
              boxShadow: [
                const BoxShadow(
                  color: Color(0x243B77AF),
                  blurRadius: 25,
                  offset: Offset(0, 10),
                ),
                BoxShadow(
                    color: c.withValues(alpha: on ? 0.15 : 0.08),
                    spreadRadius: on ? 7 : 5),
                BoxShadow(
                    color: c.withValues(alpha: on ? 0.3 : 0.12),
                    blurRadius: on ? 40 : 29),
              ],
            ),
            child: Icon(node.icon, color: ink, size: tile * 0.46),
          ),
          // Thin accent along the top edge.
          Positioned(
            left: tile * 0.15,
            right: tile * 0.15,
            top: -1,
            height: 2,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(2),
                gradient: LinearGradient(colors: [
                  c.withValues(alpha: 0),
                  c.withValues(alpha: 0.8),
                  c.withValues(alpha: 0),
                ]),
              ),
            ),
          ),
          // Status light.
          Positioned(
            right: 6,
            bottom: 6,
            child: Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF23C4B7),
                border: Border.all(color: Colors.white, width: 1.2),
                boxShadow: const [
                  BoxShadow(color: Color(0xFF15D8CB), blurRadius: 6),
                ],
              ),
            ),
          ),
          if (node.dot)
            Positioned(
              left: -4,
              top: -4,
              child: Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFFC07A12),
                  border: Border.all(color: Colors.white, width: 2),
                ),
              ),
            ),
        ],
      ),
    );

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        tileView,
        SizedBox(height: wide ? 12 : 8),
        Text(
          node.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: wide ? 12.5 : 11,
            height: 1.2,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
            color: networkInk,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          node.subtitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: wide ? 9.5 : 8.6,
            height: 1.25,
            color: networkCaption,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 3,
              height: 3,
              decoration: const BoxDecoration(
                color: Color(0xFF2BC5B1),
                boxShadow: [BoxShadow(color: Color(0xFF29C5B1), blurRadius: 5)],
              ),
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                'N-${(index + 1).toString().padLeft(2, '0')} / ${node.code}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: wide ? 7.5 : 6.8,
                  letterSpacing: 1,
                  fontWeight: FontWeight.w700,
                  color: networkCode,
                ),
              ),
            ),
          ],
        ),
      ],
    );

    final appear = CurvedAnimation(
      parent: entrance,
      curve: Interval(start, end.clamp(start, 1.0), curve: Curves.easeOutCubic),
    );
    return MouseRegion(
      onEnter: (_) => onHover(index),
      onExit: (_) => onHover(null),
      child: AnimatedOpacity(
        opacity: focused == null || on ? 1 : 0.3,
        duration: const Duration(milliseconds: 220),
        child: AnimatedBuilder(
          animation: appear,
          builder: (context, child) => Opacity(
            opacity: appear.value,
            child: Transform.scale(
              scale: 0.65 + 0.35 * appear.value,
              child: child,
            ),
          ),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: node.onTap,
            child: Semantics(
              button: true,
              label: '${node.title}, ${node.subtitle}',
              excludeSemantics: true,
              child: body,
            ),
          ),
        ),
      ),
    );
  }
}
