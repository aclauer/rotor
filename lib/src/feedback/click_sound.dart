import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

/// Plays the click sound for one wheel step.
///
/// Widgets depend on this interface, so tests can count clicks with a fake.
abstract interface class ClickSound {
  /// Plays one click. Never throws: a sound that can't play is skipped.
  Future<void> play();
}

/// A [ClickSound] that plays nothing.
class SilentClickSound implements ClickSound {
  const SilentClickSound();

  @override
  Future<void> play() async {}
}

/// The click sound from `assets/sounds/click.wav`, played with
/// `audioplayers`.
///
/// It mixes with other apps' audio, so Spotify keeps playing at full volume:
/// - iOS: the `ambient` audio session category, which mixes with other
///   audio and is silenced by the ring/silent switch.
/// - Android: no audio focus request, with the usage for UI sounds
///   (`assistanceSonification`). Plays through `SoundPool`
///   ([PlayerMode.lowLatency]), which is made for short clips.
///
/// A few players take turns, so a fast turn of the wheel never waits for a
/// click that's still playing.
class AudioClickSound implements ClickSound {
  AudioClickSound();

  /// The asset, relative to `assets/`, as `audioplayers` expects.
  static const String asset = 'sounds/click.wav';

  /// How many players take turns.
  static const int voices = 3;

  /// The audio session the click plays in.
  static final AudioContext audioContext = AudioContext(
    iOS: AudioContextIOS(category: AVAudioSessionCategory.ambient),
    android: const AudioContextAndroid(
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.assistanceSonification,
      audioFocus: AndroidAudioFocus.none,
    ),
  );

  final List<AudioPlayer> _players = <AudioPlayer>[];
  Future<bool>? _loaded;
  int _next = 0;
  bool _reported = false;

  /// Sets up the audio session and loads the sound, so the first click
  /// plays without a delay. [play] calls it if it hasn't been called.
  Future<void> load() => _loaded ??= _load();

  Future<bool> _load() async {
    try {
      // On iOS the audio session is shared by the whole app.
      await AudioPlayer.global.setAudioContext(audioContext);
      for (int i = 0; i < voices; i++) {
        final AudioPlayer player = AudioPlayer();
        _players.add(player);
        await player.setPlayerMode(PlayerMode.lowLatency);
        await player.setAudioContext(audioContext);
        await player.setReleaseMode(ReleaseMode.stop);
        await player.setSource(AssetSource(asset));
      }
      return true;
    } on Object catch (error, stack) {
      _report(error, stack, 'while loading the click sound');
      return false;
    }
  }

  @override
  Future<void> play() async {
    if (!await (_loaded ??= _load())) {
      return;
    }
    final AudioPlayer player = _players[_next];
    _next = (_next + 1) % _players.length;
    try {
      // A low-latency player stays "playing" after its clip ends, so it's
      // stopped before it plays again.
      await player.stop();
      await player.resume();
    } on Object catch (error, stack) {
      _report(error, stack, 'while playing the click sound');
    }
  }

  /// Releases the players.
  Future<void> dispose() async {
    final List<AudioPlayer> players = List<AudioPlayer>.of(_players);
    _players.clear();
    _loaded = Future<bool>.value(false);
    await Future.wait(players.map((AudioPlayer player) => player.dispose()));
  }

  // Reports the first failure only, so a broken player doesn't log on every
  // step.
  void _report(Object error, StackTrace stack, String context) {
    if (_reported) {
      return;
    }
    _reported = true;
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'rotor click sound',
        context: ErrorDescription(context),
      ),
    );
  }
}
