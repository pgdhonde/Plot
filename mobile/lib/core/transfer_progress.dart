import 'package:flutter/foundation.dart';

/// One step of a large file transfer, as the progress panel shows it.
/// [bytes] steps show a bar with MB done and time left; the others (such
/// as "the firm can open it") only show whether they're done.
class TransferStep {
  const TransferStep(this.label, {this.doneLabel, this.bytes = true});

  final String label;

  /// Shown under the step once it's done ("180 MB, encrypted for your
  /// family").
  final String? doneLabel;
  final bool bytes;
}

/// What the progress panel shows while a large file (over 10 MB, ADR-023)
/// goes up or down: the step, the file, MB done, time left and a retry
/// after a dropped connection. Only what the phone already knows; nothing
/// here is sent anywhere.
class TransferProgress extends ChangeNotifier {
  TransferProgress({
    required this.title,
    required List<TransferStep> steps,
    required this.keepOpen,
    this.fileLine = '',
    DateTime Function()? clock,
  })  : _steps = steps,
        _clock = clock ?? DateTime.now {
    _stepStarted = _clock();
  }

  final String title;

  /// The note under the steps ("Keep Tijori open…").
  final String keepOpen;
  final DateTime Function() _clock;

  List<TransferStep> _steps;
  List<TransferStep> get steps => _steps;

  /// "Sale deed.pdf · 180 MB · file 1 of 2".
  String fileLine;

  int _step = 0;
  int get step => _step;

  int _total = 0;
  int _done = 0;
  late DateTime _stepStarted;
  DateTime? _retryUntil;

  /// Bytes of the current step done so far, and in all.
  int get doneBytes => _done;
  int get totalBytes => _total;

  double get fraction =>
      _total <= 0 ? 0 : (_done / _total).clamp(0.0, 1.0).toDouble();

  /// When the next try after a dropped connection starts, or null.
  DateTime? get retryUntil => _retryUntil;

  DateTime now() => _clock();

  /// Moves to step [index], with [totalBytes] to go in it. [steps] replaces
  /// the step list (e.g. once it's known whether a vault step is needed).
  void startStep(int index, {required int totalBytes, List<TransferStep>? steps}) {
    if (steps != null) _steps = steps;
    _step = index;
    _total = totalBytes;
    _done = 0;
    _retryUntil = null;
    _stepStarted = _clock();
    notifyListeners();
  }

  void setFile(String line) {
    fileLine = line;
    notifyListeners();
  }

  /// [done] bytes of the current step went through (a piece arrived, so any
  /// retry is over).
  void reportBytes(int done) {
    _done = done.clamp(0, _total <= 0 ? done : _total).toInt();
    _retryUntil = null;
    notifyListeners();
  }

  /// A piece didn't go through; the next try is in [seconds].
  void retrying(int seconds) {
    _retryUntil = _clock().add(Duration(seconds: seconds));
    notifyListeners();
  }

  /// "68 of 180 MB · 38% · about 3 min left".
  String get bytesLine {
    final parts = [
      '${megabytes(_done)} of ${megabytes(_total)} MB',
      // Rounded down (100% only when done), with room for float error.
      '${(fraction * 100 + 1e-9).floor()}%',
    ];
    if (_retryUntil == null) {
      parts.add(timeLeftText(fraction, _clock().difference(_stepStarted)));
    }
    return parts.join(' · ');
  }
}

/// Whole MB (MiB, as file sizes are shown elsewhere), at least 1 for a
/// file that has any bytes.
int megabytes(int bytes) {
  if (bytes <= 0) return 0;
  final mb = (bytes / (1 << 20)).round();
  return mb < 1 ? 1 : mb;
}

/// Time left from the speed so far. The first 5 seconds are too early to
/// tell.
String timeLeftText(double done, Duration elapsed) {
  if (elapsed < const Duration(seconds: 5) || done <= 0) {
    return 'working out time left…';
  }
  if (done >= 1) return 'almost done';
  final leftSeconds = elapsed.inMilliseconds / 1000 * (1 - done) / done;
  if (leftSeconds < 60) return 'less than a minute left';
  return 'about ${(leftSeconds / 60).round()} min left';
}

/// A typical mobile upload speed (5 Mbps), for the rough estimate before a
/// large share starts.
const typicalUploadBytesPerSecond = 5000000 ~/ 8;

/// Rough minutes to upload [bytes] at [typicalUploadBytesPerSecond], at
/// least 1.
int roughMinutes(int bytes) {
  final minutes = (bytes / typicalUploadBytesPerSecond / 60).round();
  return minutes < 1 ? 1 : minutes;
}

/// "about 1 minute" / "about 10 minutes".
String roughTimeText(int bytes) {
  final m = roughMinutes(bytes);
  return 'about $m minute${m == 1 ? '' : 's'}';
}
