import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

/// Scroll Stopper's music and sound effects, made by tools/make_game_sounds.py.
class GameAudio {
  static const _dir = 'sounds/game/';
  final _music = AudioPlayer();
  final _sfx = <String, AudioPool>{};
  bool muted;
  bool _rush = false, _playing = false;

  GameAudio({this.muted = false});

  Future<void> load() async {
    try {
      // Sound effects mustn't take audio focus from the music (Android would pause it).
      await AudioPlayer.global.setAudioContext(AudioContextConfig(focus: AudioContextConfigFocus.mixWithOthers).build());
      await _music.setReleaseMode(ReleaseMode.loop);
      for (final name in ['click', 'eat_0', 'eat_1', 'eat_2', 'eat_3', 'eat_4', 'healthy', 'melt', 'round_complete']) {
        _sfx[name] = await AudioPool.createFromAsset(path: '$_dir$name.wav', maxPlayers: name.startsWith('eat') ? 3 : 2);
      }
    } catch (e) {
      debugPrint('BrainBuddy game audio: $e');
    }
  }

  void _play(String name, [double volume = 1]) {
    if (muted) return;
    final pool = _sfx[name];
    if (pool == null) return;
    pool.start(volume: volume).then((_) {}, onError: (Object e) => debugPrint('BrainBuddy game sound $name: $e'));
  }

  void click() => _play('click', 0.8);
  void eat(int stage) => _play('eat_${stage.clamp(0, 4)}');
  void healthy() => _play('healthy', 0.8);
  void melt() => _play('melt');
  void roundComplete() => _play('round_complete', 0.8);

  Future<void> startMusic() async {
    _playing = true;
    _rush = false;
    if (!muted) await _source();
  }

  Future<void> _source() async {
    try {
      // Straight to the new loop (play replaces the old one): stopping first left a gap in the music.
      await _music.play(AssetSource('$_dir${_rush ? 'music_rush' : 'music'}.wav'), volume: 0.45);
    } catch (e) {
      debugPrint('BrainBuddy game music: $e');
    }
  }

  /// The faster loop once the feed surges.
  void setRush(bool rush) {
    if (rush == _rush) return;
    _rush = rush;
    if (_playing && !muted) _source();
  }

  void stopMusic() {
    _playing = false;
    _music.stop().catchError((_) {});
  }

  void pauseMusic() => _music.pause().catchError((_) {});
  void resumeMusic() {
    if (_playing && !muted) _music.resume().catchError((_) {});
  }

  void setMuted(bool value) {
    muted = value;
    if (muted) {
      _music.stop().catchError((_) {});
    } else if (_playing) {
      _source();
    }
  }

  Future<void> dispose() async {
    await _music.dispose();
    for (final p in _sfx.values) {
      await p.dispose();
    }
  }
}
