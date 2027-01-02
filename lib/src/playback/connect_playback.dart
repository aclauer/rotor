import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'package:rotor/src/art/art_cache.dart';
import 'package:rotor/src/now_playing/track_progress.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

/// Where Spotify plays, and what, as `GET /me/player` says.
@immutable
class ConnectSnapshot {
  const ConnectSnapshot({
    required this.device,
    required this.isPlaying,
    this.player,
  });

  /// Reads the answer of `GET /me/player`, received at [now], or returns
  /// null when it names no device.
  static ConnectSnapshot? tryParse(Map<String, Object?>? json, DateTime now) {
    final SpotifyDevice? device = SpotifyDevice.tryParse(json?['device']);
    if (json == null || device == null) {
      return null;
    }
    final bool isPlaying = json['is_playing'] == true;
    return ConnectSnapshot(
      device: device,
      isPlaying: isPlaying,
      player: _player(json, isPlaying: isPlaying)?.receivedAt(now),
    );
  }

  static PlayerState? _player(
    Map<String, Object?> json, {
    required bool isPlaying,
  }) {
    final Object? item = json['item'];
    if (item is! Map<String, Object?> || item['uri'] is! String) {
      return null;
    }
    final bool isEpisode = item['type'] == 'episode';
    // A song has its album, and an episode its show, with the covers.
    final Object? parent = item[isEpisode ? 'show' : 'album'];
    final Map<String, Object?> group = parent is Map<String, Object?>
        ? parent
        : const <String, Object?>{};
    final Object? artists = item['artists'];
    final Object? context = json['context'];
    final Object? actions = json['actions'];
    final Object? disallows = actions is Map<String, Object?>
        ? actions['disallows']
        : null;
    String text(Object? value) => value is String ? value : '';
    Duration time(Object? ms) => Duration(milliseconds: ms is int ? ms : 0);
    return PlayerState(
      trackUri: item['uri']! as String,
      trackName: text(item['name']),
      artistName: isEpisode
          ? text(group['name'])
          : <String>[
              if (artists is List<Object?>)
                for (final Object? artist in artists)
                  if (artist is Map<String, Object?>) text(artist['name']),
            ].join(', '),
      albumName: text(group['name']),
      position: time(json['progress_ms']),
      duration: time(item['duration_ms']),
      isPaused: !isPlaying,
      isEpisode: isEpisode,
      imageRef: _widest(item['images']) ?? _widest(group['images']),
      contextUri: context is Map<String, Object?> && context['uri'] is String
          ? context['uri']! as String
          : null,
      canSeek:
          disallows is! Map<String, Object?> || disallows['seeking'] != true,
      isShuffling: switch (json['shuffle_state']) {
        final bool on => on,
        _ => null,
      },
    );
  }

  static String? _widest(Object? images) {
    SpotifyImage? widest;
    if (images is List<Object?>) {
      for (final Object? json in images) {
        final SpotifyImage? image = SpotifyImage.tryParse(json);
        // Spotify lists the widest first, so without widths that one stays.
        if (image != null &&
            (widest == null || (image.width ?? 0) > (widest.width ?? 0))) {
          widest = image;
        }
      }
    }
    return widest?.url;
  }

  /// The device that plays, or played last.
  final SpotifyDevice device;
  final bool isPlaying;

  /// What is loaded, or null for nothing Spotify describes, such as an ad.
  /// Its [PlayerState.imageRef] is the web address of the widest cover.
  final PlayerState? player;
}

/// [Playback] on another Spotify Connect device, such as a speaker, through
/// the Web API. It never opens the Spotify app.
///
/// It only works between [start] and [stop]. Which devices to use it for is
/// the caller's decision: it reports the [device] music plays on and doesn't
/// judge it.
///
/// **State.** The Web API reports nothing by itself, so it reads
/// `GET /me/player` every [pollInterval], sooner when the track is about to
/// end, and [pausedPollInterval] while paused; only while [inForeground] is
/// true, and at once when that turns true. [playerStates] gets a state only
/// when it says something new, not for a position that just moved on. After
/// a failed read it waits twice as long each time, up to [maxPollInterval],
/// and at least as long as Spotify asked after a rate limit.
///
/// **Commands** run one at a time, on the active device, and are followed by
/// a read after [commandSettle], as Spotify reports a change late. An answer
/// that still says what was before the command is read again, at most
/// [maxRechecks] times. A pause, a resume and a seek show at once.
///
/// **Selections** play on [device] through the function it's given, which
/// answers whether it plays, or throws a [PlaybackError] that says why not.
/// A newer selection replaces the ones before it: those still waiting are
/// dropped, and the function's `isWanted` answers false for the one that
/// runs, as it does after [stop].
///
/// Give it a [SpotifyWebApi] for playback, with a short timeout and no wait
/// after a rate limit: with a patient one, a late answer holds up the
/// commands after it.
class ConnectPlayback implements GoesOn {
  ConnectPlayback({
    required this._api,
    required this._playOn,
    required this.inForeground,
    required this._covers,
  }) {
    inForeground.addListener(_foregroundChanged);
  }

  final SpotifyWebApi _api;
  final Future<bool> Function(
    PlayRequest request,
    String deviceId, {
    required bool Function() isWanted,
  })
  _playOn;

  /// Whether the app is in the foreground.
  final ValueListenable<bool> inForeground;

  /// The app's images, also shown by the lists.
  final ArtCache _covers;

  /// How often it reads while the device plays.
  static const Duration pollInterval = Duration(seconds: 5);

  /// How often it reads while the device is paused.
  static const Duration pausedPollInterval = Duration(seconds: 15);

  /// The longest wait between reads after failures, unless Spotify asks for
  /// a longer one.
  static const Duration maxPollInterval = Duration(minutes: 1);

  /// How long after a command it reads the player.
  static const Duration commandSettle = Duration(seconds: 1);

  /// How often it reads again when an answer doesn't show a command yet.
  static const int maxRechecks = 3;

  /// How far into a track ⏮ starts it again rather than going back.
  static const Duration restartAfter = Duration(seconds: 3);

  /// How far a position may be from where it was expected before it counts
  /// as a jump.
  static const Duration positionTolerance = Duration(seconds: 1);

  final ValueNotifier<PlaybackState> _state = ValueNotifier<PlaybackState>(
    const PlaybackState(),
  );
  final ValueNotifier<SpotifyDevice?> _device = ValueNotifier<SpotifyDevice?>(
    null,
  );
  final StreamController<PlayerState> _playerStates =
      StreamController<PlayerState>.broadcast();
  // Synchronous, so a command's error arrives before the command ends.
  final StreamController<PlaybackError> _errors =
      StreamController<PlaybackError>.broadcast(sync: true);

  bool _following = false;

  // Changes on every start and stop, so what belongs to an earlier one is
  // dropped.
  int _session = 0;

  // Changes with every read and command, so an answer from before the last
  // one is dropped.
  int _changes = 0;

  // Counts selections, so only the newest one plays.
  int _selections = 0;

  // Whether the device plays, also when Spotify doesn't say what.
  bool _isPlaying = false;

  // Whether an answer still says what was before the last command, or null
  // once one showed the command.
  bool Function(ConnectSnapshot snapshot)? _isStale;
  int _rechecks = 0;

  // Whether the next answer is reported even if it only says that the track
  // played on: see [refresh].
  bool _confirms = false;

  Timer? _timer;
  int _failures = 0;
  DateTime? _notBefore;
  Future<void> _tail = Future<void>.value();

  @override
  ValueListenable<PlaybackState> get state => _state;

  @override
  Stream<PlayerState> get playerStates => _playerStates.stream;

  @override
  Stream<PlaybackError> get errors => _errors.stream;

  /// The device being followed, or null while stopped and when no device is
  /// active. It changes when the music moves to another device.
  ValueListenable<SpotifyDevice?> get device => _device;

  /// Reads the player once, whether or not it's started, and changes nothing
  /// here. Null when no device is active. Throws [SpotifyApiException]s and
  /// [SpotifyAuthException]s.
  Future<ConnectSnapshot?> read() async => ConnectSnapshot.tryParse(
    await _api.send(
      'GET',
      // Without it, Spotify leaves episodes out.
      _api.endpoint('me/player', <String, String>{
        'additional_types': 'track,episode',
      }),
    ),
    clock.now(),
  );

  /// Follows what plays, from [snapshot] on, or without one from a read
  /// right away.
  void start([ConnectSnapshot? snapshot]) {
    _session++;
    _changes++;
    _following = true;
    _failures = 0;
    _isPlaying = false;
    _isStale = null;
    _confirms = false;
    _state.value = _state.value.copyWith(
      connection: PlaybackConnection.connected,
    );
    if (snapshot == null) {
      _pollIn(Duration.zero);
    } else {
      _show(snapshot);
      _pollIn(_nextPoll);
    }
  }

  /// Stops reading the player and sends nothing more. A command still
  /// waiting its turn is dropped, and so are late answers.
  void stop() {
    _session++;
    _changes++;
    _following = false;
    _timer?.cancel();
    _timer = null;
    _device.value = null;
    _state.value = _state.value.copyWith(
      connection: PlaybackConnection.disconnected,
    );
  }

  /// Stops for good.
  void dispose() {
    stop();
    inForeground.removeListener(_foregroundChanged);
    unawaited(_playerStates.close());
    unawaited(_errors.close());
    _state.dispose();
    _device.dispose();
  }

  /// Reads the device once more, also in the background, and reports what
  /// plays even if it only played on, unless Spotify asked to wait. Does
  /// nothing while no device is followed.
  Future<void> refresh() async {
    final DateTime? notBefore = _notBefore;
    if (_following && (notBefore == null || !clock.now().isBefore(notBefore))) {
      _confirms = true;
      await _poll();
    }
  }

  void _foregroundChanged() {
    if (inForeground.value) {
      _pollIn(Duration.zero);
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _pollIn(Duration wait) {
    _timer?.cancel();
    _timer = null;
    if (!_following || !inForeground.value) {
      return;
    }
    final Duration asked = _notBefore?.difference(clock.now()) ?? Duration.zero;
    _timer = Timer(asked > wait ? asked : wait, () => unawaited(_poll()));
  }

  Future<void> _poll() async {
    final int change = ++_changes;
    Duration? retry;
    try {
      final ConnectSnapshot? snapshot = await read();
      if (change != _changes) {
        return;
      }
      _failures = 0;
      if (snapshot != null &&
          (_isStale?.call(snapshot) ?? false) &&
          _rechecks < maxRechecks) {
        _rechecks++;
        _pollIn(commandSettle);
        return;
      }
      _isStale = null;
      final bool confirms = _confirms;
      _confirms = false;
      _show(snapshot, confirms: confirms);
    } on Object catch (error) {
      _noteRateLimit(error);
      if (change != _changes) {
        return;
      }
      debugPrint("Playback: couldn't read the device: ${error.runtimeType}");
      retry = pollInterval * math.pow(2, math.min(++_failures, 10)).toInt();
    }
    _pollIn(
      retry == null
          ? _nextPoll
          : retry > maxPollInterval
          ? maxPollInterval
          : retry,
    );
  }

  /// How long until the next read, after one that worked.
  Duration get _nextPoll {
    if (_device.value == null || !_isPlaying) {
      return pausedPollInterval;
    }
    final PlayerState? player = _state.value.player;
    if (player == null) {
      return pollInterval;
    }
    final Duration left = player.duration - _positionOf(player) + commandSettle;
    return left > commandSettle && left < pollInterval ? left : pollInterval;
  }

  void _noteRateLimit(Object error) {
    final Duration? wait = switch (error) {
      SpotifyRateLimited(:final Duration? retryAfter) =>
        retryAfter ?? pollInterval,
      SpotifyQuotaExceeded(:final Duration? retryAfter) =>
        retryAfter ?? maxPollInterval,
      _ => null,
    };
    if (wait != null) {
      _notBefore = clock.now().add(wait);
    }
  }

  static Duration _positionOf(PlayerState player) =>
      TrackProgress.positionAt(player, clock.now());

  void _show(ConnectSnapshot? snapshot, {bool confirms = false}) {
    _device.value = snapshot?.device;
    _isPlaying = snapshot?.isPlaying ?? false;
    final PlayerState? old = _state.value.player;
    if (snapshot == null) {
      // No device is active: what played last is loaded nowhere.
      if (old != null && !old.isPaused) {
        _publish(_moved(old, isPaused: true));
      }
      return;
    }
    final PlayerState? player = snapshot.player;
    if (player == null) {
      _state.value = PlaybackState(connection: _state.value.connection);
    } else if (old == null || _isNews(old, player)) {
      _publish(player);
    } else if (confirms && !player.isPaused) {
      _state.value = _state.value.copyWith(player: player);
    }
  }

  /// Whether [now] says more than that [old] played on.
  static bool _isNews(PlayerState old, PlayerState now) {
    PlayerState still(PlayerState player) =>
        _moved(player, position: Duration.zero, at: DateTime(0));
    return still(old) != still(now) ||
        (_positionOf(old) - _positionOf(now)).abs() > positionTolerance;
  }

  void _publish(PlayerState player) {
    _state.value = _state.value.copyWith(player: player);
    _playerStates.add(player);
  }

  /// [player] with another position, by default where it is now, received
  /// [at], by default now.
  static PlayerState _moved(
    PlayerState player, {
    bool? isPaused,
    Duration? position,
    DateTime? at,
  }) => PlayerState(
    trackUri: player.trackUri,
    trackName: player.trackName,
    artistName: player.artistName,
    albumName: player.albumName,
    imageRef: player.imageRef,
    position: position ?? _positionOf(player),
    duration: player.duration,
    isPaused: isPaused ?? player.isPaused,
    isEpisode: player.isEpisode,
    contextUri: player.contextUri,
    contextTitle: player.contextTitle,
    playbackSpeed: player.playbackSpeed,
    canSeek: player.canSeek,
    isShuffling: player.isShuffling,
    reportedAt: at ?? clock.now(),
  );

  /// Runs [command] after the ones before it, unless it was stopped or is
  /// no longer [isWanted] by then, and reports its failure. [command] answers
  /// which reads don't show it yet, or null for none.
  Future<void> _run(
    Future<bool Function(ConnectSnapshot snapshot)?> Function() command, {
    bool Function()? isWanted,
  }) {
    final int session = _session;
    bool isCurrent() =>
        _following && session == _session && (isWanted?.call() ?? true);
    return _tail = _tail.then((_) async {
      if (!isCurrent()) {
        return;
      }
      _changes++;
      PlaybackError? failure;
      bool Function(ConnectSnapshot snapshot)? isStale;
      try {
        isStale = await command();
      } on PlaybackError catch (error) {
        failure = error;
      } on Object catch (error) {
        _noteRateLimit(error);
        failure = _failure(error);
      }
      if (session != _session) {
        return;
      }
      // An answer read while the command ran may be from before it.
      _changes++;
      _isStale = isStale;
      _rechecks = 0;
      if (failure != null && isCurrent()) {
        _errors.add(failure);
      }
      _pollIn(commandSettle);
    });
  }

  static PlaybackError _failure(Object error) => switch (error) {
    SpotifyApiForbidden(:final String? reason, :final String? detail)
        when reason == SpotifyWebDevices.premiumRequiredReason ||
            (detail?.toLowerCase().contains('premium') ?? false) =>
      const PremiumRequired(),
    SpotifyApiNotFound() => const DeviceUnavailable(),
    SpotifyApiForbidden() ||
    SpotifyApiFailed(statusCode: < 500) => const CommandRefused(),
    _ => const ConnectionFailed(),
  };

  /// Answers whether a read says that what plays now simply played on.
  bool Function(ConnectSnapshot snapshot) _playedOn() {
    final PlayerState? before = _state.value.player;
    return (ConnectSnapshot snapshot) {
      final PlayerState? now = snapshot.player;
      return before != null &&
          now != null &&
          now.trackUri == before.trackUri &&
          (_positionOf(now) - _positionOf(before)).abs() < restartAfter;
    };
  }

  Future<void> _send(
    String method,
    String path, [
    Map<String, String>? query,
  ]) => _api.send(method, _api.endpoint('me/player/$path', query));

  /// Shows [player] once a command worked, unless it was stopped meanwhile.
  void _expect(int session, PlayerState? player) {
    if (session == _session && player != null) {
      _publish(player);
    }
  }

  /// The device, after reading the player when none is known: it started just
  /// now, or nothing was active at the last read. Null when it's no longer
  /// [isWanted] by then. Throws [DeviceUnavailable] when no device is active.
  Future<SpotifyDevice?> _knownDevice(bool Function() isWanted) async {
    if (_device.value == null) {
      final ConnectSnapshot? snapshot = await read();
      if (!isWanted()) {
        return null;
      }
      _show(snapshot);
    }
    return _device.value ?? (throw const DeviceUnavailable());
  }

  /// Runs [command], which depends on what plays now, once that is known.
  Future<void> _runKnowing(
    Future<bool Function(ConnectSnapshot snapshot)?> Function() command,
  ) {
    final int session = _session;
    return _run(
      () async => await _knownDevice(() => session == _session) == null
          ? null
          : await command(),
    );
  }

  @override
  Future<void> play(PlayRequest request) {
    final int selection = ++_selections;
    final int session = _session;
    bool isWanted() =>
        _following && session == _session && selection == _selections;
    return _run(() async {
      final SpotifyDevice? device = await _knownDevice(isWanted);
      if (device == null) {
        return null;
      }
      final bool Function(ConnectSnapshot snapshot) playedOn = _playedOn();
      final String? deviceId = device.id;
      if (deviceId == null ||
          !await _playOn(request, deviceId, isWanted: isWanted)) {
        throw const PlayRefused();
      }
      return playedOn;
    }, isWanted: isWanted);
  }

  /// The player is read right before, as what it last said may be seconds
  /// old: a device that has stopped, or plays something else, is left alone.
  @override
  Future<bool> goOn(
    PlayTrackList list, {
    required bool Function() isWanted,
  }) async {
    final String? deviceId = _device.value?.id;
    final String? track = _state.value.player?.trackUri;
    final int selection = _selections;
    final int session = _session;
    bool isStill() =>
        _following &&
        session == _session &&
        selection == _selections &&
        isWanted();
    if (deviceId == null || track == null || !_isPlaying || !isStill()) {
      return false;
    }
    bool plays = false;
    await _run(() async {
      try {
        final ConnectSnapshot? now = await read();
        if (now == null ||
            !now.isPlaying ||
            now.device.id != deviceId ||
            now.player?.trackUri != track ||
            !isStill()) {
          return null;
        }
        final bool Function(ConnectSnapshot snapshot) playedOn = _playedOn();
        plays = await _playOn(list, deviceId, isWanted: isStill);
        return plays ? playedOn : null;
      } on Object catch (error) {
        // Nobody asked for it, so nobody is told.
        _noteRateLimit(error);
        return null;
      }
    }, isWanted: isStill);
    return plays;
  }

  @override
  Future<void> togglePlayPause() => _runKnowing(() async {
    final int session = _session;
    final bool resumes = !_isPlaying;
    await _send('PUT', resumes ? 'play' : 'pause');
    if (session == _session) {
      _isPlaying = resumes;
    }
    final PlayerState? player = _state.value.player;
    _expect(
      session,
      player == null ? null : _moved(player, isPaused: !resumes),
    );
    return (ConnectSnapshot snapshot) => snapshot.isPlaying != resumes;
  });

  @override
  Future<void> skipNext() => _run(() => _skip('next'));

  @override
  Future<void> skipPrevious() => _runKnowing(() {
    final PlayerState? player = _state.value.player;
    return player != null && _positionOf(player) >= restartAfter
        ? _seek(Duration.zero)
        : _skip('previous');
  });

  Future<bool Function(ConnectSnapshot snapshot)> _skip(String path) async {
    final bool Function(ConnectSnapshot snapshot) playedOn = _playedOn();
    await _send('POST', path);
    return playedOn;
  }

  @override
  Future<void> seek(Duration position) => _run(() => _seek(position));

  Future<bool Function(ConnectSnapshot snapshot)> _seek(
    Duration position,
  ) async {
    final int session = _session;
    await _send('PUT', 'seek', <String, String>{
      'position_ms': '${math.max(0, position.inMilliseconds)}',
    });
    final PlayerState? player = _state.value.player;
    final PlayerState? sought = player == null
        ? null
        : _moved(player, position: position);
    _expect(session, sought);
    return (ConnectSnapshot snapshot) {
      final PlayerState? now = snapshot.player;
      return sought != null &&
          now != null &&
          now.trackUri == sought.trackUri &&
          (_positionOf(now) - _positionOf(sought)).abs() > restartAfter;
    };
  }

  /// The cover at the web address [imageRef], from the app's images.
  @override
  Future<Uint8List?> fetchImage(String imageRef) async =>
      (Uri.tryParse(imageRef)?.isScheme('https') ?? false)
      ? await _covers.load(imageRef)
      : null;
}
