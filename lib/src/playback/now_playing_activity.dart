import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/player_state_look.dart';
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
    this.playsHere = false,
  });

  /// The content for [player], which Spotify reported at [at].
  NowPlayingContent.of(
    PlayerState player, {
    required DateTime at,
    bool controlsEnabled = false,
    bool playsHere = false,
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
         playsHere: playsHere,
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

  /// Whether Rotor plays it itself, so the activity is the little player:
  /// iOS shows its own player above it. Otherwise it's drawn for music in the
  /// Spotify app.
  final bool playsHere;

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
    'playsHere': playsHere,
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
      other.controlsEnabled == controlsEnabled &&
      other.playsHere == playsHere;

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
    playsHere,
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

  /// Changes what the activity shows, if it's still there. One that iOS ended
  /// is removed from the lock screen.
  Future<ActivityStatus> update(NowPlayingContent content);

  /// Says whether the activity is still there, like [update], without
  /// changing it.
  Future<ActivityStatus> check();

  /// Gives it the cover of the image [imageRef], as encoded bytes, for a
  /// player the bridge can't ask for one. Answers whether it was kept: not if
  /// the content wants another image by now.
  Future<bool> setCover(String imageRef, Uint8List cover);

  /// Removes the activity.
  Future<void> end();
}

/// What became of the activity.
enum ActivityStatus {
  /// It shows, or as far as iOS says, it does.
  showing,

  /// There is none, or iOS ended it, as it does after 8 hours.
  ended,

  /// The user swiped it away.
  dismissed,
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
  Future<ActivityStatus> update(NowPlayingContent content) =>
      _status('update', content.toMap());

  @override
  Future<ActivityStatus> check() => _status('check');

  @override
  Future<bool> setCover(String imageRef, Uint8List cover) =>
      _call('setCover', <String, Object?>{'imageId': imageRef, 'cover': cover});

  @override
  Future<void> end() => _call('end');

  Future<ActivityStatus> _status(
    String method, [
    Map<String, Object?>? arguments,
  ]) async =>
      ActivityStatus.values.asNameMap()[await _invoke<String>(
        method,
        arguments,
      )] ??
      ActivityStatus.ended;

  Future<bool> _call(String method, [Map<String, Object?>? arguments]) async =>
      await _invoke<bool>(method, arguments) ?? false;

  Future<T?> _invoke<T>(String method, Map<String, Object?>? arguments) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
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
/// While the Spotify app plays, the activity:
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
///
/// While Rotor plays itself ([_playsHere]), the activity is the little
/// player below iOS's own, if [BoolSetting.lockScreenCard] is on. It follows
/// the same rules, except that:
/// - it needs no keepalive: the music keeps Rotor running.
/// - it only updates for a change that shows, after [updateSettle], and never
///   twice within [updateInterval], however often the player reports.
/// - it ends at once when another player is in charge, such as a speaker.
/// - once the user swiped it away, it stays away until another song plays or
///   music starts again after the activity would have ended.
/// - its buttons only show while the player is connected.
///
/// The activity never holds up the music: [hold] only waits for the
/// keepalive.
class NowPlayingActivityController {
  NowPlayingActivityController({
    required this._playback,
    required this._activity,
    required this._keepalive,
    required this._settings,
    required this._loggedIn,
    required this._inForeground,
    required this._controls,
    this._playsHere,
  }) {
    _playback.state.addListener(_playbackChanged);
    _settings.addListener(_changed);
    _loggedIn.addListener(_changed);
    _inForeground.addListener(_foregroundChanged);
    _controls.addListener(_changed);
    _playsHere?.addListener(_changed);
    _playbackChanged();
  }

  /// How long playback may stay paused before the activity ends and the
  /// keepalive stops.
  static const Duration stopAfterPause = Duration(minutes: 5);

  /// How long the little player waits for a change to settle, as a new song
  /// first loads and then plays.
  static const Duration updateSettle = Duration(milliseconds: 300);

  /// The least time between two updates of the little player.
  static const Duration updateInterval = Duration(seconds: 1);

  final Playback _playback;
  final NowPlayingActivity _activity;
  final BackgroundKeepalive _keepalive;
  final RotorSettings _settings;
  final ValueListenable<bool> _loggedIn;
  final ValueListenable<bool> _inForeground;

  /// Whether Rotor has been used to control playback.
  final ValueListenable<bool> _controls;

  /// Whether Rotor makes the sound itself. Without it, it never does.
  final ValueListenable<bool>? _playsHere;

  PlayerState? _player;
  DateTime? _playerAt;

  /// Whether playback paused less than [stopAfterPause] ago.
  Timer? _pauseTimer;
  bool _wasPlaying = false;

  /// The player state the activity shows, or null when there's none, whether
  /// it shows the buttons, and whether it's the little player.
  PlayerState? _shown;
  bool _shownControls = false;
  bool _shownHere = false;
  bool _keepaliveRunning = false;

  /// When the little player was last updated, the next update waiting for its
  /// time, and whether that time has come.
  DateTime? _updatedAt;
  Timer? _updateTimer;
  bool _updateIsDue = false;

  /// Whether to ask iOS if the activity is still there.
  bool _mayBeGone = false;

  /// The song that played when the user swiped the little player away.
  String? _dismissedFor;

  /// The image the little player has the cover of, and the one on its way.
  String? _coverRef;
  String? _loadingCover;

  /// How many times the little player was given something to show, which may
  /// drop a cover on its way.
  int _shows = 0;

  bool _held = false;
  bool _disposed = false;

  late final _OneAtATime _keepaliveSync = _OneAtATime(_syncKeepalive);
  late final _OneAtATime _activitySync = _OneAtATime(_syncActivity);

  /// Whether the activity is showing.
  @visibleForTesting
  bool get isShowing => _shown != null;

  /// Whether the keepalive runs, which keeps the bridge connected in the
  /// background.
  bool get isKeepaliveRunning => _keepaliveRunning;

  /// Whether music plays, or paused less than [stopAfterPause] ago.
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

  /// iOS says nothing when it or the user ends the activity, so Rotor asks
  /// each time it comes to the front.
  void _foregroundChanged() {
    _mayBeGone = _inForeground.value;
    _changed();
  }

  /// Stops the keepalive, and keeps it off until [release]. Completes once
  /// it's off. The activity for the Spotify app ends too, but nothing waits
  /// for that.
  Future<void> hold() {
    _held = true;
    final Future<void> stopped = _keepaliveSync();
    unawaited(stopped.then((_) => _activitySync()));
    return stopped;
  }

  /// Allows the keepalive and the activity for the Spotify app again after
  /// [hold].
  void release() {
    _held = false;
    _changed();
  }

  /// Brings the keepalive and the activity in line with the rules. The
  /// keepalive first: whether it runs decides the buttons.
  Future<void> _sync() async {
    await _keepaliveSync();
    await _activitySync();
  }

  Future<void> _syncActivity() async {
    final PlayerState? player = _player;
    final bool here = _playsHere?.value ?? false;
    final bool wanted =
        !_disposed &&
        _loggedIn.value &&
        _recentlyPlaying &&
        (here
            ? _settings[BoolSetting.lockScreenCard] && player!.hasTrack
            : !_held && _controls.value);
    if (!wanted || player == null) {
      _stopWaiting();
      _dismissedFor = null;
      if (_shown != null) {
        _forgetActivity();
        await _activity.end();
      }
      return;
    }
    if (_mayBeGone) {
      _mayBeGone = false;
      if (_shown != null) {
        _noteStatus(await _activity.check());
      }
    }
    final bool controls = here
        ? _playback.state.value.connection == PlaybackConnection.connected
        : _keepaliveRunning;
    if (_shown != null &&
        controls == _shownControls &&
        here == _shownHere &&
        (here ? looksSame(_shown, player) : player == _shown)) {
      _stopWaiting();
      _loadCover();
      return;
    }
    if (here && _shownHere && _shown != null && !_updateIsDue) {
      _updateTimer ??= Timer(_untilUpdate(), () {
        _updateTimer = null;
        _updateIsDue = true;
        _changed();
      });
      return;
    }
    _stopWaiting();
    final NowPlayingContent content = NowPlayingContent.of(
      player,
      at: _playerAt ?? clock.now(),
      controlsEnabled: controls,
      playsHere: here,
    );
    if (_shown != null) {
      _updatedAt = clock.now();
      if (here != _shownHere) {
        _coverRef = null;
      }
      _noteStatus(await _activity.update(content));
      if (_shown != null) {
        _showing(player, controls: controls, here: here);
        return;
      }
    }
    // In the foreground it comes back at once, unless it's unwanted.
    if (!player.isPaused &&
        _inForeground.value &&
        !(here && player.trackUri == _dismissedFor)) {
      _dismissedFor = null;
      _updatedAt = clock.now();
      if (await _activity.start(content)) {
        _showing(player, controls: controls, here: here);
      }
    }
  }

  void _showing(
    PlayerState player, {
    required bool controls,
    required bool here,
  }) {
    _shown = player;
    _shownControls = controls;
    _shownHere = here;
    _shows++;
    _loadCover();
  }

  /// Takes note when the activity is gone.
  void _noteStatus(ActivityStatus status) {
    if (status == ActivityStatus.showing) {
      return;
    }
    if (status == ActivityStatus.dismissed && _shownHere) {
      _dismissedFor = _shown?.trackUri;
    }
    _forgetActivity();
  }

  void _forgetActivity() {
    _shown = null;
    _coverRef = null;
  }

  Duration _untilUpdate() {
    final DateTime? last = _updatedAt;
    final Duration left = last == null
        ? Duration.zero
        : last.add(updateInterval).difference(clock.now());
    return left > updateSettle ? left : updateSettle;
  }

  void _stopWaiting() {
    _updateTimer?.cancel();
    _updateTimer = null;
    _updateIsDue = false;
  }

  /// Gives the little player the cover of the song it shows, from the
  /// player in charge. The bridge can only ask the Spotify app. If it can't
  /// load, the next player state tries again.
  void _loadCover() {
    final String? imageRef = _shown?.imageRef;
    if (!_shownHere ||
        imageRef == null ||
        imageRef == _coverRef ||
        imageRef == _loadingCover) {
      return;
    }
    _loadingCover = imageRef;
    unawaited(_sendCover(imageRef));
  }

  Future<void> _sendCover(String imageRef) async {
    final int shows = _shows;
    final Uint8List? cover = await _playback.fetchImage(imageRef);
    final bool isKept =
        cover != null &&
        !_disposed &&
        _shown?.imageRef == imageRef &&
        await _activity.setCover(imageRef, cover);
    if (_loadingCover == imageRef) {
      _loadingCover = null;
    }
    if (_disposed || _shown?.imageRef != imageRef) {
      return;
    }
    if (isKept) {
      _coverRef = imageRef;
    } else if (shows != _shows) {
      // Something else showed in between, so it came at the wrong time.
      _loadCover();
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
    _inForeground.removeListener(_foregroundChanged);
    _controls.removeListener(_changed);
    _playsHere?.removeListener(_changed);
    await _sync();
  }
}

/// Runs [_work] one call at a time. A call while it runs makes it go again
/// after, and completes with it.
class _OneAtATime {
  _OneAtATime(this._work);

  final Future<void> Function() _work;
  Future<void>? _running;
  bool _again = false;

  Future<void> call() {
    if (_running case final Future<void> running) {
      _again = true;
      return running;
    }
    return _running = _run();
  }

  Future<void> _run() async {
    try {
      do {
        _again = false;
        await _work();
      } while (_again);
    } finally {
      _running = null;
    }
  }
}
