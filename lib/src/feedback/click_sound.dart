import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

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

/// The click sound from `assets/sounds/click.wav`.
///
/// It mixes with other apps' audio, so Spotify keeps playing at full volume:
/// - iOS: a system sound ([SystemSoundClickVoices]), the way the keyboard
///   clicks. It starts at once, so it lines up with the haptic tick, mixes
///   with other audio and is silenced by the ring/silent switch.
/// - Android: `audioplayers` ([AudioPlayerVoices]) with no audio focus
///   request and the usage for UI sounds (`assistanceSonification`). Plays
///   through `SoundPool` ([PlayerMode.lowLatency]), which is made for short
///   clips. A few players take turns, so a fast turn of the wheel never
///   waits for a click that's still playing.
///
/// Clicks are dropped, not queued:
/// - until [load] finishes, so steps taken while the sound loads don't all
///   play at once when it's ready
/// - within [minInterval] of the last click, so several steps from one
///   touch move don't play on top of each other as one loud clack. The
///   haptic tick still plays once per step.
///
/// If loading fails, the failure is reported once and the click stays off
/// until the next launch; steps still tick.
class AudioClickSound implements ClickSound {
  AudioClickSound({
    @visibleForTesting ClickVoices? voices,
    @visibleForTesting Duration Function()? clock,
  }) : _voices = voices ?? _platformVoices(),
       _clock = clock ?? _stopwatchClock();

  /// The asset, relative to `assets/`, as `audioplayers` expects.
  static const String asset = 'sounds/click.wav';

  /// The shortest time between two clicks: just over the clip's 12 ms.
  static const Duration minInterval = Duration(milliseconds: 20);

  /// The audio session the click plays in.
  static final AudioContext audioContext = AudioContext(
    iOS: AudioContextIOS(category: AVAudioSessionCategory.ambient),
    android: const AudioContextAndroid(
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.assistanceSonification,
      audioFocus: AndroidAudioFocus.none,
    ),
  );

  final ClickVoices _voices;
  final Duration Function() _clock;
  Future<bool>? _loaded;
  bool _ready = false;
  Duration? _lastClick;
  bool _reported = false;

  static ClickVoices _platformVoices() =>
      defaultTargetPlatform == TargetPlatform.iOS
      ? SystemSoundClickVoices()
      : AudioPlayerVoices();

  static Duration Function() _stopwatchClock() {
    final Stopwatch stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  /// Sets up the audio session and loads the sound. Clicks before it
  /// finishes are dropped. [play] starts it if it hasn't been started. It
  /// runs once: after a failure, clicks stay off until the next launch.
  Future<void> load() => _loaded ??= _load();

  Future<bool> _load() async {
    try {
      await _voices.load();
      _ready = true;
      return true;
    } on Object catch (error, stack) {
      _report(error, stack, 'while loading the click sound');
      return false;
    }
  }

  @override
  Future<void> play() async {
    if (!_ready) {
      unawaited(load());
      return;
    }
    final Duration now = _clock();
    final Duration? last = _lastClick;
    // A clock that went backwards (it shouldn't) never silences the click.
    if (last != null && now >= last && now - last < minInterval) {
      return;
    }
    _lastClick = now;
    try {
      await _voices.play();
    } on Object catch (error, stack) {
      _report(error, stack, 'while playing the click sound');
    }
  }

  /// Releases the players. No clicks play after this.
  Future<void> dispose() async {
    _ready = false;
    _loaded = Future<bool>.value(false);
    await _voices.dispose();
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

/// The players behind an [AudioClickSound]. Tests use a fake.
abstract interface class ClickVoices {
  /// Sets up the audio session and loads the sound.
  Future<void> load();

  /// Starts one click. Called only after [load] succeeds.
  Future<void> play();

  /// Releases the players.
  Future<void> dispose();
}

/// [ClickVoices] for iOS: a system sound made from the click asset by
/// `ClickSoundBridge` in `ios/Runner/AppDelegate.swift`.
///
/// `AVPlayer`, which `audioplayers` uses on iOS, starts late and doesn't
/// reliably rewind after a clip ends, so its clicks lagged the haptic tick
/// and then stopped. A system sound has neither problem.
class SystemSoundClickVoices implements ClickVoices {
  SystemSoundClickVoices([
    @visibleForTesting this._channel = const MethodChannel(channelName),
  ]);

  /// The channel `ClickSoundBridge` listens on.
  static const String channelName = 'rotor/click_sound';

  final MethodChannel _channel;

  @override
  Future<void> load() async {
    final bool? loaded = await _channel.invokeMethod<bool>(
      'load',
      <String, Object>{'asset': 'assets/${AudioClickSound.asset}'},
    );
    if (loaded != true) {
      throw StateError('the click sound could not be loaded');
    }
  }

  @override
  Future<void> play() => _channel.invokeMethod<void>('play');

  @override
  Future<void> dispose() => _channel.invokeMethod<void>('dispose');
}

/// [ClickVoices] made of a few `audioplayers` players that take turns.
class AudioPlayerVoices implements ClickVoices {
  /// How many players take turns.
  static const int count = 3;

  final List<AudioPlayer> _players = <AudioPlayer>[];
  int _next = 0;

  static bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<void> load() async {
    // On iOS the audio session is shared by the whole app, so this sets it
    // for every player. On Android it's the default for new players.
    await AudioPlayer.global.setAudioContext(AudioClickSound.audioContext);
    for (int i = 0; i < count; i++) {
      final AudioPlayer player = AudioPlayer();
      _players.add(player);
      await player.setPlayerMode(PlayerMode.lowLatency);
      if (_isAndroid) {
        // Each Android player has its own context. On iOS, the global one
        // above already applies, and setting it per player only logs a
        // warning.
        await player.setAudioContext(AudioClickSound.audioContext);
      }
      await player.setReleaseMode(ReleaseMode.stop);
      await player.setSource(AssetSource(AudioClickSound.asset));
    }
  }

  @override
  Future<void> play() async {
    final AudioPlayer player = _players[_next];
    _next = (_next + 1) % _players.length;
    if (_isAndroid) {
      // A SoundPool player stays "playing" after its clip ends, so it's
      // stopped before it plays again. On iOS the player rewinds by itself
      // when the clip ends (ReleaseMode.stop).
      await player.stop();
    }
    await player.resume();
  }

  @override
  Future<void> dispose() async {
    final List<AudioPlayer> players = List<AudioPlayer>.of(_players);
    _players.clear();
    await Future.wait(players.map((AudioPlayer player) => player.dispose()));
  }
}
