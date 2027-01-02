import 'dart:async';

import 'package:flutter/material.dart';

import '../core/transfer_progress.dart';
import '../theme.dart';

/// Shows [progress] in a panel over the screen while a large file goes up
/// or down. Back and taps outside don't close it: the work can't be paused,
/// and leaving the screen may stop it. Returns the function that closes it
/// (safe to call more than once); call it when the work ends or fails.
VoidCallback showTransferPanel(BuildContext context, TransferProgress progress) {
  final navigator = Navigator.of(context);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: TransferPanel(progress: progress),
    ),
  );
  unawaited(navigator.push(route));
  return () {
    if (route.isActive) navigator.removeRoute(route);
  };
}

/// The panel itself: the title, the file, each step (done, now, waiting),
/// a bar with MB and time left for the current step, a retry countdown,
/// and the "keep Tijori open" note.
class TransferPanel extends StatefulWidget {
  const TransferPanel({super.key, required this.progress});

  final TransferProgress progress;

  @override
  State<TransferPanel> createState() => _TransferPanelState();
}

class _TransferPanelState extends State<TransferPanel> {
  /// Ticks once a second so time left and the retry countdown move even
  /// when no piece arrives.
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    widget.progress.addListener(_changed);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _changed());
  }

  @override
  void dispose() {
    _tick?.cancel();
    widget.progress.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  static const _retryColor = Color(0xFFC48A1C);

  @override
  Widget build(BuildContext context) {
    final p = widget.progress;
    return AlertDialog(
      key: const ValueKey('transfer-panel'),
      title: Text(p.title),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (p.fileLine.isNotEmpty) ...[
              Text(p.fileLine,
                  key: const ValueKey('transfer-file'),
                  style: const TextStyle(
                      fontSize: 12.5, color: TijoriTheme.muted)),
              const SizedBox(height: 14),
            ],
            for (var i = 0; i < p.steps.length; i++) _step(p, i),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: TijoriTheme.bg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(p.keepOpen,
                  style: const TextStyle(fontSize: 12.5, height: 1.4)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _step(TransferProgress p, int i) {
    final s = p.steps[i];
    final done = i < p.step;
    final now = i == p.step;
    final retryUntil = now ? p.retryUntil : null;
    final retryIn = retryUntil == null
        ? null
        : (retryUntil.difference(p.now()).inMilliseconds / 1000).ceil();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _dot(i, done: done, now: now),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight:
                          done || now ? FontWeight.w600 : FontWeight.w400,
                      color: done || now ? TijoriTheme.ink : TijoriTheme.muted,
                    )),
                if (done && s.doneLabel != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(s.doneLabel!,
                        style: const TextStyle(
                            fontSize: 12, color: TijoriTheme.muted)),
                  ),
                if (now) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      key: const ValueKey('transfer-bar'),
                      minHeight: 6,
                      value: s.bytes ? p.fraction : null,
                      backgroundColor: TijoriTheme.line,
                      color: retryIn != null ? _retryColor : TijoriTheme.accent,
                    ),
                  ),
                  if (s.bytes) ...[
                    const SizedBox(height: 4),
                    Text(p.bytesLine,
                        key: const ValueKey('transfer-bytes'),
                        style: const TextStyle(
                            fontSize: 12, color: TijoriTheme.muted)),
                  ],
                  if (retryIn != null)
                    Container(
                      key: const ValueKey('transfer-retry'),
                      margin: const EdgeInsets.only(top: 6),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF3D6),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        retryIn > 0
                            ? 'Weak signal. Trying again in $retryIn s… '
                                '(nothing sent so far is lost)'
                            : 'Weak signal. Trying again… '
                                '(nothing sent so far is lost)',
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF8A5A00)),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _dot(int i, {required bool done, required bool now}) {
    return Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: done
            ? TijoriTheme.accent
            : now
                ? TijoriTheme.softAccent
                : TijoriTheme.line,
        border: now ? Border.all(color: TijoriTheme.accent, width: 2) : null,
      ),
      child: done
          ? const Icon(Icons.check, size: 14, color: Colors.white)
          : Text('${i + 1}',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: now ? TijoriTheme.accent : TijoriTheme.muted,
              )),
    );
  }
}
