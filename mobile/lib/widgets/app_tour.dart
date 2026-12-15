import 'package:flutter/material.dart';

import '../theme.dart';

/// One stop of the app tour: a note pointing at a real button.
class TourStep {
  const TourStep({
    required this.id,
    required this.title,
    required this.text,
    required this.target,
  });

  /// For tests and keys, e.g. 'today'.
  final String id;
  final String title;
  final String text;

  /// Where the button is on screen, or null when it isn't shown (then the
  /// step is left out).
  final Rect? Function() target;
}

/// How the tour ended.
enum TourResult { done, skipped, addSomething }

/// The screen rect of the widget with [key], or null if it isn't laid out.
Rect? rectOfKey(GlobalKey key) {
  final box = key.currentContext?.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// Shows the spotlight tour over the current screen: the screen dims, a
/// rounded window shows the real button, and a note explains it. Steps
/// whose button isn't on screen are left out. Ends with "You're all set".
/// Back (or Skip) ends it at once.
Future<TourResult> showAppTour(BuildContext context, List<TourStep> steps) async {
  final shown = [for (final s in steps) if (s.target() != null) s];
  final result = await Navigator.of(context).push<TourResult>(PageRouteBuilder(
    opaque: false,
    barrierDismissible: false,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (_, __, ___) => _Tour(steps: shown),
    transitionsBuilder: (_, a, __, child) =>
        FadeTransition(opacity: a, child: child),
  ));
  return result ?? TourResult.skipped;
}

class _Tour extends StatefulWidget {
  const _Tour({required this.steps});

  final List<TourStep> steps;

  @override
  State<_Tour> createState() => _TourState();
}

class _TourState extends State<_Tour> {
  int _i = 0;

  bool get _atEnd => _i >= widget.steps.length;

  void _close(TourResult r) => Navigator.of(context).pop(r);

  /// Smaller than the app's full-size buttons, to fit the note.
  static final _compact = ButtonStyle(
    minimumSize: WidgetStateProperty.all(const Size(0, 40)),
    padding: WidgetStateProperty.all(
        const EdgeInsets.symmetric(horizontal: 14)),
  );

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final hole = _atEnd ? null : widget.steps[_i].target()?.inflate(6);
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // Taps on the dimmed screen (and the window) do nothing.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: CustomPaint(painter: _Dim(hole)),
            ),
          ),
          if (_atEnd)
            Center(child: _card(context, size, null))
          else
            _placed(context, size, hole),
        ],
      ),
    );
  }

  /// The note above the button when the button is low on screen, else below.
  Widget _placed(BuildContext context, Size size, Rect? hole) {
    final width = (size.width - 32).clamp(0.0, 340.0);
    if (hole == null) return Center(child: _card(context, size, width));
    final left = (hole.center.dx - width / 2).clamp(16.0, size.width - width - 16);
    final below = hole.center.dy < size.height / 2;
    return Positioned(
      left: left,
      width: width,
      top: below ? hole.bottom + 14 : null,
      bottom: below ? null : size.height - hole.top + 14,
      child: _card(context, size, width),
    );
  }

  Widget _card(BuildContext context, Size size, double? width) {
    final n = widget.steps.length;
    final step = _atEnd ? null : widget.steps[_i];
    final title = step?.title ?? "You're all set";
    final text = step?.text ?? 'Start by adding one important thing.';
    return Semantics(
      container: true,
      liveRegion: true,
      label: step == null ? null : 'Tour, step ${_i + 1} of $n',
      child: Container(
        key: ValueKey('tour-${step?.id ?? 'end'}'),
        width: width ?? (size.width - 48).clamp(0.0, 340.0),
        padding: const EdgeInsets.fromLTRB(18, 16, 12, 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: const [
            BoxShadow(
                color: Color(0x33000000), blurRadius: 24, offset: Offset(0, 8)),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF27324A))),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Text(text,
                  style: const TextStyle(
                      fontSize: 13.5, height: 1.35, color: TijoriTheme.muted)),
            ),
            const SizedBox(height: 6),
            if (step == null)
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    style: _compact,
                    onPressed: () => _close(TourResult.done),
                    child: const Text('Done'),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    style: _compact,
                    onPressed: () => _close(TourResult.addSomething),
                    child: const Text('Add something'),
                  ),
                ],
              )
            else
              Row(
                children: [
                  TextButton(
                    style: _compact,
                    onPressed: () => _close(TourResult.skipped),
                    child: const Text('Skip'),
                  ),
                  Expanded(
                    child: Text('${_i + 1} of $n',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 12, color: TijoriTheme.muted)),
                  ),
                  if (_i > 0)
                    TextButton(
                      style: _compact,
                      onPressed: () => setState(() => _i--),
                      child: const Text('Back'),
                    ),
                  FilledButton(
                    style: _compact,
                    onPressed: () => setState(() => _i++),
                    child: const Text('Next'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// The dimmed screen with a rounded window over the button.
class _Dim extends CustomPainter {
  _Dim(this.hole);

  final Rect? hole;

  @override
  void paint(Canvas canvas, Size size) {
    final screen = Path()..addRect(Offset.zero & size);
    if (hole == null) {
      canvas.drawPath(screen, Paint()..color = const Color(0xA6101828));
      return;
    }
    final window = RRect.fromRectAndRadius(hole!, const Radius.circular(14));
    canvas.drawPath(
      Path.combine(PathOperation.difference, screen, Path()..addRRect(window)),
      Paint()..color = const Color(0xA6101828),
    );
    canvas.drawRRect(
      window,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_Dim old) => old.hole != hole;
}
