import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../core/platform.dart';
import 'attachment_picker.dart';

/// Voice notes: recorded on this device and attached to a record like any
/// file, so they are encrypted on the device before upload (ADR-004).
///
/// While recording, the audio goes to a file in the app's own cache (not
/// readable by other apps). Once recording stops it is read into memory and
/// the file is deleted; only the encrypted copy is ever uploaded.

/// Longest voice note: 10 minutes at 64 kbit/s is about 5 MB, well under
/// the 10 MB attachment limit.
const voiceNoteMaxLength = Duration(minutes: 10);

const voiceNoteMimeType = 'audio/mp4';

/// Records a voice note. Returns null if cancelled or not possible.
Future<PickedAttachment?> recordVoiceNote(BuildContext context) async {
  if (AppPlatform.isWeb) {
    // Phone-only (ADR-008): recording isn't offered in the browser.
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Voice notes can be recorded in the Tijori app.')));
    return null;
  }
  return showModalBottomSheet<PickedAttachment>(
    context: context,
    showDragHandle: true,
    isDismissible: false,
    enableDrag: false,
    builder: (_) => const _RecorderSheet(),
  );
}

class _RecorderSheet extends StatefulWidget {
  const _RecorderSheet();

  @override
  State<_RecorderSheet> createState() => _RecorderSheetState();
}

class _RecorderSheetState extends State<_RecorderSheet> {
  final _recorder = AudioRecorder();
  Timer? _ticker;
  Duration _elapsed = Duration.zero;
  String? _path;
  bool _recording = false;
  bool _finishing = false;
  String? _problem;

  @override
  void dispose() {
    _ticker?.cancel();
    // Cancelling also deletes anything recorded but not kept.
    if (_recording) _recorder.cancel();
    _recorder.dispose();
    _deleteFile();
    super.dispose();
  }

  Future<void> _deleteFile() async {
    final path = _path;
    if (path == null) return;
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Best effort: the OS also clears the cache directory.
    }
  }

  Future<void> _start() async {
    setState(() => _problem = null);
    try {
      if (!await _recorder.hasPermission()) {
        setState(() => _problem = 'Microphone access is off. Allow it in '
            'your settings to record voice notes.');
        return;
      }
      if (!await _recorder.isEncoderSupported(AudioEncoder.aacLc)) {
        setState(() => _problem = "This device can't record voice notes.");
        return;
      }
      final dir = await getTemporaryDirectory();
      _path = '${dir.path}${Platform.pathSeparator}'
          'tijori_voice_${DateTime.now().microsecondsSinceEpoch}.m4a';
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 64000,
          sampleRate: 44100,
          numChannels: 1,
        ),
        path: _path!,
      );
    } catch (_) {
      setState(() => _problem = "Couldn't start recording.");
      return;
    }
    setState(() {
      _recording = true;
      _elapsed = Duration.zero;
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => _elapsed += const Duration(seconds: 1));
      if (_elapsed >= voiceNoteMaxLength) _keep();
    });
  }

  Future<void> _keep() async {
    if (_finishing) return;
    _finishing = true;
    _ticker?.cancel();
    final navigator = Navigator.of(context);
    try {
      final path = await _recorder.stop() ?? _path;
      _recording = false;
      if (path == null) throw StateError('no recording');
      final bytes = await File(path).readAsBytes();
      await _deleteFile();
      final name =
          'Voice note ${DateFormat('d MMM yyyy, HH.mm').format(DateTime.now())}.m4a';
      navigator.pop(PickedAttachment(
        bytes: bytes,
        name: name,
        mimeType: voiceNoteMimeType,
        path: null,
        ownsPath: false,
        viaFilePicker: false,
      ));
    } catch (_) {
      _finishing = false;
      if (mounted) setState(() => _problem = "Couldn't save the recording.");
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Record a voice note',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            const Text(
              'Encrypted on this device before it is saved.',
              style: TextStyle(color: Colors.black54, fontSize: 12.5),
            ),
            const SizedBox(height: 20),
            Text(
              _clock(_elapsed),
              style: TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: _recording ? scheme.error : null,
              ),
            ),
            Text(
              _recording
                  ? 'Recording… (up to ${voiceNoteMaxLength.inMinutes} min)'
                  : 'Tap the microphone to start',
              style: const TextStyle(color: Colors.black54),
            ),
            if (_problem != null) ...[
              const SizedBox(height: 10),
              Text(_problem!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.error)),
            ],
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 16),
                _recording
                    ? FilledButton.icon(
                        icon: const Icon(Icons.stop),
                        label: const Text('Stop & keep'),
                        onPressed: _keep,
                      )
                    : FilledButton.icon(
                        icon: const Icon(Icons.mic),
                        label: const Text('Record'),
                        onPressed: _start,
                      ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _clock(Duration d) => '${d.inMinutes.toString().padLeft(2, '0')}:'
    '${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// Plays a decrypted voice note. The players need a file, so the audio is
/// written to a private temporary file that is deleted when the player
/// closes.
Future<void> playVoiceNote(
  BuildContext context, {
  required String title,
  required Uint8List bytes,
}) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => _PlayerSheet(title: title, bytes: bytes),
    );

class _PlayerSheet extends StatefulWidget {
  const _PlayerSheet({required this.title, required this.bytes});

  final String title;
  final Uint8List bytes;

  @override
  State<_PlayerSheet> createState() => _PlayerSheetState();
}

class _PlayerSheetState extends State<_PlayerSheet> {
  final _player = AudioPlayer();
  final _subscriptions = <StreamSubscription<Object?>>[];
  File? _file;
  Duration _position = Duration.zero;
  Duration _length = Duration.zero;
  bool _playing = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _subscriptions
      ..add(_player.onPositionChanged
          .listen((p) => setState(() => _position = p)))
      ..add(
          _player.onDurationChanged.listen((d) => setState(() => _length = d)))
      ..add(_player.onPlayerStateChanged
          .listen((s) => setState(() => _playing = s == PlayerState.playing)));
    _play();
  }

  Future<void> _play() async {
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}${Platform.pathSeparator}'
          'tijori_play_${DateTime.now().microsecondsSinceEpoch}.m4a');
      await file.writeAsBytes(widget.bytes, flush: true);
      _file = file;
      await _player
          .play(DeviceFileSource(file.path, mimeType: voiceNoteMimeType));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      s.cancel();
    }
    _player.dispose().whenComplete(_deleteFile);
    super.dispose();
  }

  /// The decrypted copy goes as soon as the player is done with it.
  Future<void> _deleteFile() async {
    try {
      final file = _file;
      if (file != null && await file.exists()) await file.delete();
    } catch (_) {
      // Best effort: the OS also clears the cache directory.
    }
  }

  @override
  Widget build(BuildContext context) {
    final max = _length.inMilliseconds.toDouble();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            if (_failed)
              const Text("Couldn't play this voice note on this device.")
            else ...[
              Slider(
                value: _position.inMilliseconds
                    .clamp(0, max <= 0 ? 0 : max.toInt())
                    .toDouble(),
                max: max <= 0 ? 1 : max,
                onChanged: max <= 0
                    ? null
                    : (v) => _player.seek(Duration(milliseconds: v.toInt())),
              ),
              Row(
                children: [
                  Text(_clock(_position)),
                  const Spacer(),
                  IconButton.filled(
                    iconSize: 32,
                    tooltip: _playing ? 'Pause' : 'Play',
                    icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                    onPressed: () =>
                        _playing ? _player.pause() : _player.resume(),
                  ),
                  const Spacer(),
                  Text(_clock(_length)),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
