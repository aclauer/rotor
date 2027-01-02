import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

/// What Rotor's Live Activity shows, from one Spotify player state.
@immutable
class NowPlayingContent {
  const NowPlayingContent({
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
    required this.position,
    required this.positionAt,
    required this.isPaused,
    this.imageRef,
    this.trackUri,
    this.controlsEnabled = false,
  });

  /// The content for [player], which Spotify reported at [at].
  NowPlayingContent.of(
    PlayerState player, {
    required DateTime at,
    bool controlsEnabled = false,
  }) : this(
         title: player.trackName,
         artist: player.artistName,
         album: player.albumName,
         duration: player.duration,
         position: player.position,
         positionAt: at,
         isPaused: player.isPaused,
         imageRef: player.imageRef,
         trackUri: player.trackUri,
         controlsEnabled: controlsEnabled,
       );

  final String title;
  final String artist;
  final String album;
  final Duration duration;

  /// How far into the track playback was at [positionAt]. The activity
  /// counts on from there while playing.
  final Duration position;
  final DateTime positionAt;
  final bool isPaused;

  /// Spotify's identifier for the cover image, which the bridge loads.
  final String? imageRef;

  /// The track's Spotify URI, which the activity's "Spotify" link opens.
  final String? trackUri;

  /// Whether the activity shows its play/pause and next buttons. They only
  /// work while Rotor runs in the background, so they show only while the
  /// keepalive runs; without them a tap on the activity opens Rotor.
  final bool controlsEnabled;

  /// The map the Swift bridge reads.
  Map<String, Object?> toMap() => <String, Object?>{
    'title': title,
    'artist': artist,
    'album': album,
    'durationMs': duration.inMilliseconds,
    'positionMs': position.inMilliseconds,
    'positionAtMs': positionAt.millisecondsSinceEpoch,
    'isPaused': isPaused,
    'imageId': imageRef,
    'trackUri': trackUri,
    'controlsEnabled': controlsEnabled,
  };

  @override
  bool operator ==(Object other) =>
      other is NowPlayingContent &&
      other.title == title &&
      other.artist == artist &&
      other.album == album &&
      other.duration == duration &&
      other.position == position &&
      other.positionAt == positionAt &&
      other.isPaused == isPaused &&
      other.imageRef == imageRef &&
      other.trackUri == trackUri &&
      other.controlsEnabled == controlsEnabled;

  @override
  int get hashCode => Object.hash(
    title,
    artist,
    album,
    duration,
    position,
    positionAt,
    isPaused,
    imageRef,
    trackUri,
    controlsEnabled,
  );

  @override
  String toString() =>
      'NowPlayingContent($title, ${isPaused ? 'paused' : 'playing'} '
      'at $position)';
}

/// Rotor's Live Activity on the lock screen and in the Dynamic Island.
///
/// The real one is [MethodChannelNowPlayingActivity]; tests use a fake. No
/// method throws.
abstract interface class NowPlayingActivity {
  /// Shows the activity with [content]. Answers false when it couldn't,
  /// such as with Rotor in the background or Live Activities turned off.
  Future<bool> start(NowPlayingContent content);

  /// Changes what the activity shows. Answers false when there's no
  /// activity, such as after the user dismissed it.
  Future<bool> update(NowPlayingContent content);

  /// Removes the activity.
  Future<void> end();
}

/// Plays silence so iOS keeps Rotor running in the background, where it
/// keeps hearing Spotify's player states and updating the activity.
///
/// The real one is [MethodChannelBackgroundKeepalive]; tests use a fake. No
/// method throws.
abstract interface class BackgroundKeepalive {
  /// Starts the silence. Answers whether it plays.
  Future<bool> start();
  Future<void> stop();
}

/// [NowPlayingActivity] on the channel of the Swift bridge
/// (`ios/Runner/NowPlayingActivityBridge.swift`). Where there is no bridge
/// (Android, and tests), nothing is shown.
class MethodChannelNowPlayingActivity implements NowPlayingActivity {
  const MethodChannelNowPlayingActivity({
    this.channel = const MethodChannel('rotor/now_playing_activity'),
  });

  final MethodChannel channel;

  @override
  Future<bool> start(NowPlayingContent content) =>
      _call('start', content.toMap());

  @override
  Future<bool> update(NowPlayingContent content) =>
      _call('update', content.toMap());

  @override
  Future<void> end() => _call('end');

  Future<bool> _call(String method, [Map<String, Object?>? arguments]) async {
    try {
      return await channel.invokeMethod<bool>(method, arguments) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

/// [BackgroundKeepalive] on the channel of the Swift keepalive
/// (`ios/Runner/BackgroundKeepalive.swift`). Where there is none (Android,
/// and tests), it does nothing.
class MethodChannelBackgroundKeepalive implements BackgroundKeepalive {
  const MethodChannelBackgroundKeepalive({
    this.channel = const MethodChannel('rotor/background_keepalive'),
  });

  final MethodChannel channel;

  @override
  Future<bool> start() async => await _call('start') == true;

  @override
  Future<void> stop() => _call('stop');

  Future<Object?> _call(String method) async {
    try {
      return await channel.invokeMethod<Object?>(method);
    } on MissingPluginException {
      // No keepalive on this platform.
    } on PlatformException {
      // It just doesn't run.
    }
    return null;
  }
}

/// Drives the Live Activity and the background keepalive from Spotify's
/// player states.
///
/// The activity:
/// - starts when Spotify plays while Rotor is in the foreground, as iOS
///   requires, and once Rotor has been used to control playback. Opening
///   Rotor while Spotify plays only shows the song.
/// - updates on every new player state: a new track, a pause, a seek.
/// - ends once playback has been paused for [stopAfterPause], and on
///   logout.
///
/// The keepalive runs while Spotify plays and for [stopAfterPause] after it
/// pauses, so the activity can still follow a resume from the lock screen,
/// and only while connected, logged in and the [BoolSetting.keepalive]
/// setting is on, and once Rotor has been used to control playback.
/// Otherwise Rotor can be suspended in the background, and the activity
/// keeps the last state it was given.
class NowPlayingActivityController {
  NowPlayingActivityController({
    required this._playback,
    required this._activity,
    required this._keepalive,
    required this._settings,
    required this._loggedIn,
    required this._inForeground,
    required this._controls,
  }) {
    _playback.state.addListener(_playbackChanged);
    _settings.addListener(_changed);
    _loggedIn.addListener(_changed);
    _inForeground.addListener(_changed);
    _controls.addListener(_changed);
    _playbackChanged();
  }

  /// How long playback may stay paused before the activity ends and the
  /// keepalive stops.
  static const Duration stopAfterPause = Duration(minutes: 5);

  final Playback _playback;
  final NowPlayingActivity _activity;
  final BackgroundKeepalive _keepalive;
  final RotorSettings _settings;
  final ValueListenable<bool> _loggedIn;
  final ValueListenable<bool> _inForeground;

  /// Whether Rotor has been used to control playback.
  final ValueListenable<bool> _controls;

  PlayerState? _player;
  DateTime? _playerAt;

  /// Whether playback paused less than [stopAfterPause] ago.
  Timer? _pauseTimer;
  bool _wasPlaying = false;

  /// The player state the activity shows, or null when there's none, and
  /// whether it shows the buttons.
  PlayerState? _shown;
  bool _shownControls = false;
  bool _keepaliveRunning = false;

  bool _held = false;

  /// The running [_sync], or null.
  Future<void>? _syncing;
  bool _dirty = false;
  bool _disposed = false;

  /// Whether the activity is showing.
  @visibleForTesting
  bool get isShowing => _shown != null;

  /// Whether the keepalive runs, which keeps the bridge connected in the
  /// background.
  bool get isKeepaliveRunning => _keepaliveRunning;

  /// Whether Spotify plays, or paused less than [stopAfterPause] ago.
  bool get _recentlyPlaying =>
      _player != null && (!_player!.isPaused || _pauseTimer != null);

  void _playbackChanged() {
    final PlayerState? player = _playback.state.value.player;
    if (player != _player) {
      _player = player;
      _playerAt = clock.now();
      if (player != null && !player.isPaused) {
        _wasPlaying = true;
        _pauseTimer?.cancel();
        _pauseTimer = null;
      } else if (player != null && _wasPlaying) {
        _wasPlaying = false;
        _pauseTimer = Timer(stopAfterPause, () {
          _pauseTimer = null;
          _changed();
        });
      }
    }
    _changed();
  }

  void _changed() => unawaited(_sync());

  /// Ends the activity and stops the keepalive, and keeps both off until
  /// [release]. Completes once they are off.
  Future<void> hold() {
    _held = true;
    return _sync();
  }

  /// Allows the activity and the keepalive again after [hold].
  void release() {
    _held = false;
    _changed();
  }

  /// Brings the activity and the keepalive in line with the rules, one
  /// platform call at a time. A change while it runs makes it go again.
  Future<void> _sync() {
    if (_syncing case final Future<void> running) {
      _dirty = true;
      return running;
    }
    return _syncing = _syncAll();
  }

  Future<void> _syncAll() async {
    try {
      do {
        _dirty = false;
        // The keepalive first: whether it runs decides the buttons.
        await _syncKeepalive();
        await _syncActivity();
      } while (_dirty);
    } finally {
      _syncing = null;
    }
  }

  Future<void> _syncActivity() async {
    final PlayerState? player = _player;
    final bool wanted =
        !_disposed &&
        !_held &&
        _controls.value &&
        _loggedIn.value &&
        _recentlyPlaying;
    if (!wanted || player == null) {
      if (_shown != null) {
        _shown = null;
        await _activity.end();
      }
      return;
    }
    final bool controls = _keepaliveRunning;
    if (player == _shown && controls == _shownControls) {
      return;
    }
    final NowPlayingContent content = NowPlayingContent.of(
      player,
      at: _playerAt ?? clock.now(),
      controlsEnabled: controls,
    );
    if (_shown != null) {
      if (await _activity.update(content)) {
        _shown = player;
        _shownControls = controls;
        return;
      }
      // The user dismissed it. In the foreground it comes back at once.
      _shown = null;
    }
    if (!player.isPaused && _inForeground.value) {
      if (await _activity.start(content)) {
        _shown = player;
        _shownControls = controls;
      }
    }
  }

  Future<void> _syncKeepalive() async {
    final bool wanted =
        !_disposed &&
        !_held &&
        _controls.value &&
        _settings[BoolSetting.keepalive] &&
        _loggedIn.value &&
        _playback.state.value.connection == PlaybackConnection.connected &&
        _recentlyPlaying;
    if (wanted == _keepaliveRunning) {
      return;
    }
    if (wanted) {
      // If it doesn't start, the next check tries again.
      _keepaliveRunning = await _keepalive.start();
    } else {
      _keepaliveRunning = false;
      await _keepalive.stop();
    }
  }

  /// Stops listening, ends the activity and stops the keepalive.
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _pauseTimer?.cancel();
    _pauseTimer = null;
    _playback.state.removeListener(_playbackChanged);
    _settings.removeListener(_changed);
    _loggedIn.removeListener(_changed);
    _inForeground.removeListener(_changed);
    _controls.removeListener(_changed);
    await _sync();
  }
}
