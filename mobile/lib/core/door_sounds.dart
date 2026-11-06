import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import 'secure_store.dart';

/// The vault doors' sounds (assets/sounds): a chime as the lock turns, a
/// whoosh as the doors part, a welcome chord, a reverse whoosh as they
/// close and a clunk as they lock. On by default; the user can turn them
/// off in Account (remembered on this device).
class DoorSounds extends ChangeNotifier {
  DoorSounds({this.play = _playAsset});

  /// Plays one sound; replaceable in tests.
  final Future<void> Function(String asset) play;

  bool _enabled = true;
  bool get enabled => _enabled;

  SecureStore? _store;

  /// Set once the user chooses; a slower load never overrides it.
  bool _chosen = false;

  /// Reads the saved choice (on unless the user turned it off).
  Future<void> load(SecureStore store) async {
    _store = store;
    try {
      final saved = await store.readDoorSounds();
      if (_chosen) return;
      _enabled = saved ?? true;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setEnabled(bool on) async {
    _chosen = true;
    if (_enabled == on) return;
    _enabled = on;
    notifyListeners();
    try {
      await _store?.saveDoorSounds(on);
    } catch (_) {}
  }

  void verify() => _cue('door_verify');
  void open() => _cue('door_open');
  void arrival() => _cue('door_arrival');
  void close() => _cue('door_close');
  void sealed() => _cue('door_sealed');

  void _cue(String name) {
    if (!_enabled) return;
    // A sound that can't play (no audio device, browser blocking it) never
    // gets in the way of the doors.
    play('sounds/$name.wav').catchError((_) {});
  }
}

/// One short-lived player per sound, so cues can overlap like the
/// prototype's (the whoosh and the welcome chord play together).
Future<void> _playAsset(String asset) async {
  final player = AudioPlayer();
  try {
    await player.setReleaseMode(ReleaseMode.release);
    player.onPlayerComplete.first.then((_) => player.dispose());
    await player.play(AssetSource(asset));
  } catch (_) {
    await player.dispose();
  }
}
