import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/door_sounds.dart';
import '../core/vault_doors.dart';
import '../state/app_state.dart';

/// Signs out the way a vault closes: the doors shut over the screen and
/// lock, then the sign-out runs behind them, then the sign-in screen shows.
/// Only for the user's own Sign out; automatic sign-outs happen at once.
Future<void> signOutWithDoors(BuildContext context) async {
  final state = context.read<AppState>();
  await state.doors.close();
  await state.logout();
  state.doors.finishClose();
}

/// Two metal doors over the whole app (above every screen and dialog),
/// driven by AppState.doors: they open after a successful sign-in or
/// sign-up and close on sign-out. A tap skips; with "reduce motion" on,
/// they simply fade.
class VaultDoorsLayer extends StatefulWidget {
  const VaultDoorsLayer({super.key, required this.child});

  final Widget child;

  @override
  State<VaultDoorsLayer> createState() => _VaultDoorsLayerState();
}

class _VaultDoorsLayerState extends State<VaultDoorsLayer>
    with TickerProviderStateMixin {
  VaultDoorsController? _doors;
  late DoorSounds _sounds;

  /// 0 = shut, 1 = fully open (off screen).
  late final AnimationController _slide = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1800));

  /// The lock turning as it unlocks (0 → 1) or locks (1 → 0).
  late final AnimationController _lock = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 550));

  /// The whole overlay's visibility.
  late final AnimationController _show = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 350));

  DoorPhase _phase = DoorPhase.idle;
  bool _still = false;
  int _run = 0; // cancels a sequence when a newer one starts

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _sounds = context.read<AppState>().doorSounds;
    final doors = context.read<AppState>().doors;
    if (doors != _doors) {
      _doors?.removeListener(_onPhase);
      _doors = doors..addListener(_onPhase);
      _onPhase();
    }
  }

  @override
  void dispose() {
    _doors?.removeListener(_onPhase);
    _slide.dispose();
    _lock.dispose();
    _show.dispose();
    super.dispose();
  }

  void _onPhase() {
    final next = _doors!.phase;
    if (next == _phase) return;
    final previous = _phase;
    setState(() => _phase = next);
    final run = ++_run;
    switch (next) {
      case DoorPhase.holding:
        // At once, so nothing of the app shows before the doors.
        _slide.value = 0;
        _lock.value = 0;
        _show.value = 1;
        _sounds.verify();
      case DoorPhase.opening:
        unawaited(_open(run, fromIdle: previous == DoorPhase.idle));
      case DoorPhase.closing:
        unawaited(_close(run));
      case DoorPhase.sealed:
        _slide.value = 0;
        _show.value = 1;
      case DoorPhase.idle:
        unawaited(_hide(run));
    }
  }

  bool _stale(int run) => !mounted || run != _run;

  Future<void> _open(int run, {required bool fromIdle}) async {
    if (fromIdle) {
      _slide.value = 0;
      _lock.value = 0;
      _show.value = 1;
      if (!_still) _sounds.verify();
    }
    if (_still) {
      _sounds.arrival();
      await _show.reverse(from: 1).orCancel.catchError((_) {});
    } else {
      await _lock.forward(from: 0).orCancel.catchError((_) {});
      if (_stale(run)) return;
      _sounds.open();
      // The welcome chord as the doors are half open.
      unawaited(Future<void>.delayed(const Duration(milliseconds: 1000), () {
        if (!_stale(run)) _sounds.arrival();
      }));
      await _slide.forward(from: 0).orCancel.catchError((_) {});
      if (_stale(run)) return;
      _show.value = 0;
    }
    if (_stale(run)) return;
    _doors!.opened();
  }

  Future<void> _close(int run) async {
    _lock.value = 1;
    if (_still) {
      _slide.value = 0;
      _sounds.sealed();
      await _show.forward(from: 0).orCancel.catchError((_) {});
    } else {
      _slide.value = 1;
      _show.value = 1;
      _sounds.close();
      await _slide.reverse(from: 1).orCancel.catchError((_) {});
      if (_stale(run)) return;
      _sounds.sealed();
      await _lock.reverse(from: 1).orCancel.catchError((_) {});
      if (_stale(run)) return;
      // A moment to read "Your Tijori is locked".
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    if (_stale(run)) return;
    _doors!.shut();
  }

  Future<void> _hide(int run) async {
    await _show.reverse(from: _show.value).orCancel.catchError((_) {});
    if (_stale(run)) return;
    _slide.value = 0;
  }

  /// A tap skips to the end of whatever the doors are doing.
  void _skip() {
    switch (_phase) {
      case DoorPhase.opening:
        _run++;
        _slide.stop();
        _lock.stop();
        _show.value = 0;
        _doors!.opened();
      case DoorPhase.closing:
        _run++;
        _slide.stop();
        _lock.stop();
        _slide.value = 0;
        _lock.value = 0;
        _show.value = 1;
        _doors!.shut();
      case DoorPhase.holding || DoorPhase.sealed || DoorPhase.idle:
        break; // still loading or signing out: nothing to skip
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        AnimatedBuilder(
          animation: Listenable.merge([_slide, _lock, _show]),
          builder: (context, _) {
            if (_phase == DoorPhase.idle && _show.value == 0) {
              return const SizedBox.shrink();
            }
            final (title, line) = switch (_phase) {
              DoorPhase.closing || DoorPhase.sealed => (
                  'Your Tijori is locked',
                  'Your private family world is securely sealed.',
                ),
              _ => (
                  'Opening your Tijori',
                  'Your private family space is being unlocked.',
                ),
            };
            // The message shows while the doors are (nearly) shut.
            final message = _phase == DoorPhase.closing
                ? (1 - _lock.value).clamp(0.0, 1.0)
                : (1 - _slide.value * 2).clamp(0.0, 1.0);
            return Opacity(
              opacity: _show.value,
              child: Material(
                type: MaterialType.transparency,
                child: Semantics(
                  liveRegion: true,
                  label: title,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _skip,
                    child: _Doors(
                      open: Curves.easeInOutCubic.transform(_slide.value),
                      lockTurn: _lock.value,
                      title: title,
                      line: line,
                      messageOpacity: message,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _Doors extends StatelessWidget {
  const _Doors({
    required this.open,
    required this.lockTurn,
    required this.title,
    required this.line,
    required this.messageOpacity,
  });

  /// 0 = shut, 1 = fully open.
  final double open;
  final double lockTurn;
  final String title;
  final String line;
  final double messageOpacity;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final h = box.maxHeight;
      final half = w / 2;
      final shift = half * 1.06 * open;
      // The lock fades and shrinks away as the doors part.
      final lockFade = (1 - open * 3).clamp(0.0, 1.0);
      final lockSize = math.min(150.0, math.min(w, h) * 0.38);
      return Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned(
            left: -shift,
            top: 0,
            bottom: 0,
            width: half + 1,
            child: const _Door(left: true),
          ),
          Positioned(
            left: half + shift,
            top: 0,
            bottom: 0,
            width: half + 1,
            child: const _Door(left: false),
          ),
          if (lockFade > 0)
            Positioned(
              left: w / 2 - lockSize / 2,
              top: h * 0.42 - lockSize / 2,
              width: lockSize,
              height: lockSize,
              child: Opacity(
                opacity: lockFade,
                child: Transform.scale(
                  scale: 0.7 + 0.3 * lockFade,
                  child: _Lock(turn: lockTurn, size: lockSize),
                ),
              ),
            ),
          Positioned(
            top: h * 0.12,
            left: 0,
            right: 0,
            child: Center(
              child: Opacity(
                opacity: lockFade,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: Colors.white),
                    boxShadow: const [
                      BoxShadow(color: Color(0x35599ABE), blurRadius: 25),
                    ],
                  ),
                  child: const Text('T I J O R I · A I',
                      style: TextStyle(
                          fontSize: 11,
                          letterSpacing: 2.2,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1B658E))),
                ),
              ),
            ),
          ),
          if (messageOpacity > 0)
            Positioned(
              left: 0,
              right: 0,
              bottom: math.max(40, h * 0.1),
              child: Center(
                child: Opacity(
                  opacity: messageOpacity,
                  child: _Message(title: title, line: line),
                ),
              ),
            ),
        ],
      );
    });
  }
}

/// One brushed-metal door, its inner frame and the glowing seam edge.
class _Door extends StatelessWidget {
  const _Door({required this.left});

  final bool left;

  @override
  Widget build(BuildContext context) {
    final colors = [
      const Color(0xFF8BAAC0),
      const Color(0xFFE3F4FC),
      Colors.white,
      const Color(0xFFBFD8E8),
      const Color(0xFFEAF7FF),
      const Color(0xFFA5C4D8),
      const Color(0xFFF4FCFF),
      const Color(0xFFA5C7DB),
    ];
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: left ? colors : colors.reversed.toList(),
          stops: const [0, .07, .22, .34, .5, .67, .82, 1],
        ),
        boxShadow: const [
          BoxShadow(color: Color(0x385B91BD), blurRadius: 18),
        ],
      ),
      child: Stack(
        children: [
          const Positioned.fill(child: CustomPaint(painter: _Brushed())),
          // Inner frame.
          Positioned.fill(
            child: Container(
              margin: const EdgeInsets.fromLTRB(12, 30, 12, 27),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: const Color(0x8E85AFC6)),
              ),
            ),
          ),
          // The seam: a bright edge where the doors meet.
          Positioned(
            top: 0,
            bottom: 0,
            right: left ? 0 : null,
            left: left ? null : 0,
            width: 14,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: const [
                    Color(0xFF8FBAD4),
                    Color(0xFFE7FCFF),
                    Color(0xFF4D98CF),
                    Color(0xFFF8FFFF),
                  ],
                  begin: left ? Alignment.centerLeft : Alignment.centerRight,
                  end: left ? Alignment.centerRight : Alignment.centerLeft,
                ),
                boxShadow: const [
                  BoxShadow(color: Color(0xFF69C9F8), blurRadius: 25),
                ],
              ),
            ),
          ),
          Positioned(
            top: 0,
            bottom: 0,
            right: left ? 0 : null,
            left: left ? null : 0,
            width: 5,
            child: const ColoredBox(color: Color(0xFF4C9BD5)),
          ),
        ],
      ),
    );
  }
}

/// Faint horizontal lines, like brushed steel.
class _Brushed extends CustomPainter {
  const _Brushed();

  @override
  void paint(Canvas canvas, Size size) {
    final light = Paint()
      ..color = Colors.white.withValues(alpha: 0.36)
      ..strokeWidth = 1;
    final shade = Paint()
      ..color = const Color(0xFFB8D2E3).withValues(alpha: 0.22)
      ..strokeWidth = 1;
    for (var y = 26.0; y < size.height; y += 27) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), light);
      canvas.drawLine(Offset(0, y + 1), Offset(size.width, y + 1), shade);
    }
  }

  @override
  bool shouldRepaint(_Brushed old) => false;
}

/// The round lock in the middle: a steel ring, a blue dial and a padlock
/// that turns as it unlocks.
class _Lock extends StatelessWidget {
  const _Lock({required this.turn, required this.size});

  final double turn;
  final double size;

  @override
  Widget build(BuildContext context) {
    final angle = turn * math.pi / 2;
    return Stack(
      fit: StackFit.expand,
      children: [
        // The steel ring and blue dial turn as the lock opens.
        Transform.rotate(angle: angle, child: _ring()),
        Center(
          child: Icon(
            turn > 0.5 ? Icons.lock_open_rounded : Icons.lock_rounded,
            size: size * 0.32,
            color: const Color(0xFFFFF0CB),
            shadows: const [Shadow(color: Color(0xFF9FF3FF), blurRadius: 9)],
          ),
        ),
      ],
    );
  }

  Widget _ring() {
    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const SweepGradient(
          startAngle: 0.6,
          colors: [
            Colors.white,
            Color(0xFF97B7D0),
            Color(0xFFF9FFFF),
            Color(0xFF729FC1),
            Color(0xFFE8F6FF),
            Color(0xFFA4BACB),
            Colors.white,
          ],
        ),
        border: Border.all(color: const Color(0xFFF5FCFF), width: 8),
        boxShadow: const [
          BoxShadow(color: Color(0xFF7DA6C6), spreadRadius: 4),
          BoxShadow(color: Color(0xFFE6F6FF), spreadRadius: 9),
          BoxShadow(color: Color(0xFF7BBAF4), blurRadius: 28, spreadRadius: 6),
        ],
      ),
      padding: EdgeInsets.all(size * 0.12),
      child: Container(
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            center: Alignment(-0.28, -0.5),
            colors: [Color(0xFF398EEB), Color(0xFF0A4B9E)],
            stops: [0, 0.72],
          ),
          border: Border.fromBorderSide(
              BorderSide(color: Color(0xFFD1E8F5), width: 3)),
        ),
        // A small notch shows the dial turning.
        child: Align(
          alignment: const Alignment(0, -0.82),
          child: Container(
            width: 6,
            height: 6,
            decoration: const BoxDecoration(
                color: Color(0xFF9FD8FF), shape: BoxShape.circle),
          ),
        ),
      ),
    );
  }
}

/// The glass card with what is happening, in plain words.
class _Message extends StatelessWidget {
  const _Message({required this.title, required this.line});

  final String title;
  final String line;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 304,
      margin: const EdgeInsets.symmetric(horizontal: 31),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.92),
            const Color(0xFFE7FAFF).withValues(alpha: 0.85),
          ],
        ),
        boxShadow: const [
          BoxShadow(
              color: Color(0x324189B0), blurRadius: 33, offset: Offset(0, 14)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: const Color(0xFFEFFDFF),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFABDEF2)),
            ),
            child: const Icon(Icons.verified_user_outlined,
                size: 19, color: Color(0xFF1780B7)),
          ),
          const SizedBox(height: 8),
          Text(title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  color: Color(0xFF1B648D),
                  decoration: TextDecoration.none)),
          const SizedBox(height: 4),
          Text(line,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 11.5,
                  height: 1.45,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF58869C),
                  decoration: TextDecoration.none)),
        ],
      ),
    );
  }
}
