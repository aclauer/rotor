import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'package:rotor/src/now_playing/track_progress.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/spotify_web_player.dart';
import 'package:rotor/src/playback/web_player.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';

/// [Playback] in Rotor itself: a [WebPlayer] makes the sound, and the Web
/// API ([SpotifyWebPlayer]) chooses what it plays. It never opens the
/// Spotify app.
///
/// The player is loaded from [load] to [unload], or from the first command.
/// In between, this keeps it usable:
///
/// - **The system ended its page.** In the foreground it loads again at once,
///   and plays on if it was playing. Otherwise it loads on the return to the
///   foreground and stays paused, and ⏯ goes on from where it was.
/// - **It didn't start.** It is loaded once more, then by the next command.
/// - **It was offline.** Spotify can give up reconnecting without saying so,
///   and then no longer knows the device. That is found out by a selection,
///   or by [_checkDevice] when nothing would be cut off, and the player is
///   loaded again.
///
/// When another device takes over, the last track stays, paused, and
/// [takeovers] tells.
class RotorPlayback implements Playback {
  RotorPlayback({
    required this._player,
    required this._web,
    required this._devices,
    required this._accessToken,
    required this._loadImage,
    required this._inForeground,
    Future<void> Function()? beforeLoad,
  }) : _beforeLoad = beforeLoad ?? (() async {}) {
    _events = _player.events.listen(_onEvent);
    _foregroundSince = _inForeground.value ? clock.now() : null;
    _inForeground.addListener(_foregroundChanged);
  }

  /// How long a selection may take to show up in the player once Spotify
  /// took it. After that it counts as started anyway.
  static const Duration startTimeout = Duration(seconds: 5);

  /// The same for one Spotify didn't answer.
  static const Duration unansweredTimeout = Duration(seconds: 2);

  /// How long to wait before each further try to play on a device Spotify
  /// doesn't know yet, as a new one takes a moment.
  static const List<Duration> deviceRetries = <Duration>[
    Duration(milliseconds: 500),
    Duration(seconds: 1),
    Duration(seconds: 2),
  ];

  /// How long to wait before loading a player that didn't start once more.
  static const Duration reloadDelay = Duration(seconds: 2);

  /// A load that took this long to fail isn't tried again by itself, so a
  /// command doesn't wait for two.
  static const Duration slowLoad = Duration(seconds: 10);

  /// How long a command waits for the player to be back online.
  static const Duration onlineTimeout = Duration(seconds: 3);

  /// From here on, ⏮ starts the track over instead of going to the one
  /// before.
  static const Duration restartsAfter = Duration(seconds: 3);

  /// How long the player has nothing loaded before that counts as another
  /// device taking over.
  static const Duration takeoverDelay = Duration(seconds: 1);

  /// How long after a command the player's failures are the user's concern.
  static const Duration reportsFailuresFor = Duration(seconds: 10);

  /// How long after a return to the foreground the end of the page still
  /// counts as having happened in the background, as it's reported late.
  static const Duration lateEnd = Duration(seconds: 3);

  /// When [_checkDevice] looks after the player came back online, and how
  /// long it waits at other times: while loading, after the track should have
  /// ended, and after a look that failed.
  static const Duration checkDelay = Duration(seconds: 3);
  static const Duration stuckLoading = Duration(seconds: 10);
  static const Duration stuckAtEnd = Duration(seconds: 5);
  static const Duration checkRetry = Duration(seconds: 30);

  final WebPlayer _player;
  final SpotifyWebPlayer _web;
  final SpotifyDevices _devices;
  final AccessTokenProvider _accessToken;
  final Future<Uint8List?> Function(String url) _loadImage;
  final ValueListenable<bool> _inForeground;

  /// Awaited before the player loads, for what must not run beside it.
  final Future<void> Function() _beforeLoad;

  final ValueNotifier<PlaybackState> _state = ValueNotifier<PlaybackState>(
    const PlaybackState(),
  );
  final StreamController<PlayerState> _playerStates =
      StreamController<PlayerState>.broadcast();
  final StreamController<PlaybackError> _errors =
      StreamController<PlaybackError>.broadcast(sync: true);
  final StreamController<void> _takeovers = StreamController<void>.broadcast();
  late final StreamSubscription<WebPlayerEvent> _events;

  /// Whether the player should be loaded: from [load] to [unload].
  bool _wanted = false;

  /// The load running now, whose result says whether the player got ready.
  Completer<bool>? _loading;
  PlaybackError _loadError = const ConnectionFailed();
  bool _loadedTwice = false;
  DateTime? _loadedAt;
  bool _refreshedLogin = false;
  Timer? _reloadTimer;
  DateTime? _foregroundSince;

  /// What the player last had loaded, and whether it still has.
  WebPlayerState? _last;
  bool _hasItem = false;
  Timer? _takeoverTimer;

  /// What was last selected, to play on after a new load.
  PlayRequest? _request;

  // The selection to start, with null for what the account last played, the
  // run that starts it, and what ends a wait of that run for an older one.
  ({PlayRequest? request})? _next;
  int _selection = 0;
  Future<void>? _starting;
  Completer<void> _replaced = Completer<void>();

  /// Told about each state the player reports while a selection starts.
  void Function(WebPlayerState state)? _onStarting;

  DateTime? _commandAt;

  /// Whether Spotify may have lost the device while the player was offline.
  bool _mayBeLost = false;
  Timer? _checkTimer;
  bool _disposed = false;

  @override
  ValueListenable<PlaybackState> get state => _state;

  @override
  Stream<PlayerState> get playerStates => _playerStates.stream;

  @override
  Stream<PlaybackError> get errors => _errors.stream;

  /// Tells each time the player loses what it had loaded, such as when
  /// another device takes over.
  Stream<void> get takeovers => _takeovers.stream;

  /// Whether the player has something loaded, playing or paused.
  bool get hasItem => _hasItem;

  /// The device ID Spotify knows the player by now, if any.
  String? get deviceId => _player.deviceId;

  /// Loads the player ahead of the first command. Fails silently: the next
  /// command tries again.
  Future<void> load() async {
    _wanted = true;
    await _ensureLoaded();
  }

  /// Stops the music, removes the player and forgets what it played.
  Future<void> unload() async {
    _wanted = false;
    _replace(null);
    _forgetPlayer();
    _reloadTimer?.cancel();
    _endLoading(false);
    _last = null;
    _request = null;
    _refreshedLogin = false;
    _state.value = const PlaybackState();
    await _player.unload();
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _inForeground.removeListener(_foregroundChanged);
    await unload();
    await _events.cancel();
    await _playerStates.close();
    await _errors.close();
    await _takeovers.close();
    _state.dispose();
  }

  // The commands.

  @override
  Future<void> play(PlayRequest request) {
    _request = request;
    return _start(request);
  }

  @override
  Future<void> togglePlayPause() => _command(() async {
    final bool paused = _state.value.player?.isPaused ?? true;
    if (!_hasItem) {
      return WebPlayerCommandResult.nothingLoaded;
    }
    return paused ? _player.resume() : _player.pause();
  });

  @override
  Future<void> skipNext() => _command(_player.next);

  @override
  Future<void> skipPrevious() => _command(() {
    final PlayerState? player = _state.value.player;
    final bool restarts =
        !(_last?.canSkipPrevious ?? true) ||
        (player != null &&
            TrackProgress.positionAt(player, clock.now()) >= restartsAfter);
    return restarts ? _player.seek(Duration.zero) : _player.previous();
  });

  @override
  Future<void> seek(Duration position) =>
      _command(() => _player.seek(position));

  /// Runs [command] after a selection that is still starting. With nothing
  /// to control, it plays on from where the music was instead.
  Future<void> _command(
    Future<WebPlayerCommandResult> Function() command,
  ) async {
    await _starting;
    _commandAt = clock.now();
    switch (await command()) {
      case WebPlayerCommandResult.sent:
        break;
      case WebPlayerCommandResult.nothingLoaded ||
          WebPlayerCommandResult.notReady:
        await _playOn();
      case WebPlayerCommandResult.failed:
        _report(const PlayRefused());
    }
  }

  @override
  Future<Uint8List?> fetchImage(String imageRef) => _loadImage(imageRef);

  // Starting a selection.

  /// Starts [request], or without one, what the account last played. A newer
  /// selection replaces one that is still starting, and both end once the
  /// newest has started.
  Future<void> _start(PlayRequest? request) {
    _replace((request: request));
    _wanted = true;
    return _starting ??= _startNewest();
  }

  void _replace(({PlayRequest? request})? next) {
    _next = next;
    _selection++;
    _replaced.complete();
    _replaced = Completer<void>();
  }

  Future<void> _startNewest() async {
    try {
      while (_next != null) {
        final PlayRequest? request = _next!.request;
        final int selection = _selection;
        _commandAt = clock.now();
        final PlaybackError? error = await _tryStart(
          request,
          () => _selection == selection,
        );
        if (request is PlayShuffled && error != null) {
          await _web.undoShuffle();
        }
        if (_selection == selection) {
          _next = null;
          if (error != null) {
            _report(error);
          }
        }
      }
    } finally {
      _starting = null;
    }
  }

  /// Starts [request], and answers why it couldn't, or null when it did or
  /// was replaced.
  Future<PlaybackError?> _tryStart(
    PlayRequest? request,
    bool Function() isWanted,
  ) async {
    bool loadedAgain = false;
    int tries = 0;
    while (true) {
      final String? device = await _readyDevice();
      if (!isWanted()) {
        return null;
      }
      if (device == null) {
        return _loadError;
      }
      final (WebPlayFailure? failure, bool started) = await _send(
        request,
        device,
        isWanted,
      );
      if (!isWanted() || started) {
        return null;
      }
      switch (failure) {
        case WebPlayFailure.replaced:
          return null;
        case WebPlayFailure.deviceNotFound || WebPlayFailure.serverError:
          if (tries < deviceRetries.length) {
            await _wait(deviceRetries[tries++]);
          } else if (failure == WebPlayFailure.deviceNotFound && !loadedAgain) {
            // The player says it's ready, but Spotify doesn't know it.
            loadedAgain = true;
            if (!await _loadAgain()) {
              return isWanted() ? _loadError : null;
            }
          } else {
            return const ConnectionFailed();
          }
          if (!isWanted()) {
            return null;
          }
        case WebPlayFailure.premium:
          return const PremiumRequired();
        case WebPlayFailure.login:
          return const LoginNeeded();
        case WebPlayFailure.refused:
          return const PlayRefused();
        case WebPlayFailure.unreachable || WebPlayFailure.timedOut:
          return const ConnectionFailed();
        case null:
          // Spotify took it, but the player hasn't shown it yet.
          return null;
      }
    }
  }

  /// Sends [request] to Spotify and waits until the player shows it. Answers
  /// why Spotify didn't take it, if so, and whether it shows.
  Future<(WebPlayFailure?, bool)> _send(
    PlayRequest? request,
    String device,
    bool Function() isWanted,
  ) async {
    final Completer<bool> shown = Completer<bool>();
    final String? before = _hasItem ? _last?.uri : null;
    _onStarting = (WebPlayerState state) {
      final bool? isAsked = _isAsked(request, state, before);
      if (isAsked != null && !shown.isCompleted) {
        shown.complete(isAsked);
      }
    };
    try {
      WebPlayFailure? failure;
      if (request == null) {
        failure = await _transfer(device);
      } else {
        await _web.play(
          request,
          deviceId: device,
          isWanted: isWanted,
          onFailure: (WebPlayFailure value) => failure = value,
        );
      }
      // Without an answer, it may have worked all the same.
      final bool isUnanswered =
          failure == WebPlayFailure.timedOut ||
          failure == WebPlayFailure.unreachable;
      if (failure != null && !isUnanswered) {
        return (failure, false);
      }
      final bool? isAsked =
          await Future.any(<Future<bool?>>[
            shown.future,
            _replaced.future.then((_) => null),
          ]).timeout(
            isUnanswered ? unansweredTimeout : startTimeout,
            onTimeout: () => null,
          );
      if (isAsked == false && isWanted()) {
        // The collection plays from another track than the one asked for.
        _web.avoidCollections();
        return await _send(request, device, isWanted);
      }
      return (failure, isAsked ?? false);
    } finally {
      _onStarting = null;
    }
  }

  /// Whether [state] shows that [request] started: true if it did, false if
  /// something else in its collection did, or null if it says neither, such
  /// as a last state of [before], the track loaded until now.
  static bool? _isAsked(
    PlayRequest? request,
    WebPlayerState state,
    String? before,
  ) {
    bool isTrack(String uri) => state.uri == uri || state.originalUri == uri;
    bool isContext(String uri, String? other) =>
        state.contextUri != null &&
        (state.contextUri == uri || state.contextUri == other);
    switch (request) {
      case null:
        return true;
      case PlayTrack(:final String uri):
        return isTrack(uri) ? true : null;
      case PlayTrackList(:final String trackUri):
        return isTrack(trackUri) ? true : null;
      case PlayContext(:final String uri):
        return isContext(uri, null) ? true : null;
      case PlayShuffled():
        return isContext(request.contextUri, request.alternativeContextUri) ||
                (request.queue?.uris ?? const <String>[]).any(isTrack)
            ? true
            : null;
      case PlayInContext():
        if (isTrack(request.trackUri) || state.name == request.trackName) {
          return true;
        }
        return state.uri != before &&
                !state.isLoading &&
                !state.isPaused &&
                SpotifyWebPlayer.isQueueOnly(request.contextUri) &&
                isContext(request.contextUri, request.alternativeContextUri)
            ? false
            : null;
    }
  }

  /// Moves what the account last played to [device].
  Future<WebPlayFailure?> _transfer(String device) async {
    try {
      await _devices.transfer(device, play: true);
      return null;
    } on SpotifyApiNotFound {
      return WebPlayFailure.deviceNotFound;
    } on Object catch (error) {
      return SpotifyWebPlayer.failureOf(error);
    }
  }

  /// Waits for [duration], or until a newer selection.
  Future<void> _wait(Duration duration) => Future.any(<Future<void>>[
    Future<void>.delayed(duration),
    _replaced.future,
  ]);

  /// Plays the last track again from where it was, or without one, what the
  /// account last played.
  Future<void> _playOn() async {
    final PlayerState? player = _state.value.player;
    await _start(
      player == null || !player.hasTrack
          ? null
          : _resumeRequest(
              player,
              TrackProgress.positionAt(player, clock.now()),
            ),
    );
  }

  /// The contexts Spotify can start at a track named by its URI.
  static final RegExp _startsAtTrack = RegExp(
    r'^spotify:(album:|playlist:|collection:|user:.*:collection$)',
  );

  /// The request that plays [player]'s track from [position], and after it
  /// what came after it.
  PlayRequest _resumeRequest(PlayerState player, Duration position) {
    final String track = player.trackUri;
    final List<String> listed = switch (_request) {
      PlayTrackList(:final List<String> uris) => uris,
      PlayInContext(:final List<String> queueUris) => queueUris,
      PlayShuffled(:final ShuffleQueue? queue) =>
        queue?.uris ?? const <String>[],
      _ => const <String>[],
    };
    final int index = listed.indexOf(track);
    final String? context = player.contextUri;
    if (context != null && _startsAtTrack.hasMatch(context)) {
      return PlayRequest.inContext(
        contextUri: context,
        trackUri: track,
        // Where the track is in the context isn't known. A place that can't
        // be makes Spotify play the track on its own if it refuses the URI,
        // rather than another track.
        index: -1,
        trackName: player.trackName,
        resumeAt: position,
        queueUris: index < 0 ? const <String>[] : listed,
        queueIndex: index < 0 ? 0 : index,
      );
    }
    return index < 0
        ? PlayRequest.track(track, resumeAt: position)
        : PlayRequest.trackList(listed, index: index, resumeAt: position);
  }

  // Loading the player.

  /// The ready player's device ID, loading the player if needed, or null if
  /// it doesn't get ready, for the reason in [_loadError].
  Future<String?> _readyDevice() async {
    if (_player.deviceId case final String device) {
      return device;
    }
    _setConnection(PlaybackConnection.connecting);
    if (_isOffline) {
      final Future<void> ready = _player.events
          .firstWhere(
            (WebPlayerEvent event) => event is WebPlayerReady,
            orElse: () => const WebPlayerNotReady(),
          )
          .then((_) {});
      await Future.any(<Future<void>>[ready, _wait(onlineTimeout)]);
      if (_isOffline) {
        _setConnection(PlaybackConnection.connected);
        _loadError = const ConnectionFailed();
      }
      return _player.deviceId;
    }
    await Future.any(<Future<void>>[_ensureLoaded(), _replaced.future]);
    return _player.deviceId;
  }

  /// Whether the player was ready before and isn't now.
  bool _isOffline = false;

  /// Loads the player unless it's ready, and answers whether it got ready.
  Future<bool> _ensureLoaded() async {
    if (_player.deviceId != null) {
      return true;
    }
    final Completer<bool>? running = _loading;
    if (running != null) {
      return running.future;
    }
    _loadedTwice = false;
    return _load();
  }

  Future<bool> _load() async {
    final Completer<bool> loading = _loading ??= Completer<bool>();
    _reloadTimer?.cancel();
    _forgetPlayer();
    _loadedAt = clock.now();
    await _beforeLoad();
    if (!_wanted || !identical(_loading, loading)) {
      return loading.future;
    }
    if (!await _player.load(_accessToken) && identical(_loading, loading)) {
      _loadError = const PlaybackUnavailable();
      _setConnection(PlaybackConnection.disconnected);
      _endLoading(false);
    }
    return loading.future;
  }

  /// Loads the player again although it seems ready.
  Future<bool> _loadAgain() {
    _loadedTwice = true;
    return _load();
  }

  void _endLoading(bool isReady) {
    final Completer<bool>? loading = _loading;
    _loading = null;
    loading?.complete(isReady);
  }

  /// Forgets what belongs to the page: a new one has nothing loaded.
  void _forgetPlayer() {
    _hasItem = false;
    _isOffline = false;
    _mayBeLost = false;
    _takeoverTimer?.cancel();
    _checkTimer?.cancel();
  }

  void _loadFailed(PlaybackError error) {
    if (_loading == null) {
      return;
    }
    if (!_loadedTwice && clock.now().difference(_loadedAt!) < slowLoad) {
      _loadedTwice = true;
      _reloadTimer = Timer(reloadDelay, () => unawaited(_load()));
      return;
    }
    _loadError = error;
    _setConnection(PlaybackConnection.disconnected);
    _endLoading(false);
  }

  // What the player reports.

  void _onEvent(WebPlayerEvent event) {
    if (!_wanted) {
      return;
    }
    switch (event) {
      case WebPlayerReady():
        _refreshedLogin = false;
        _setConnection(PlaybackConnection.connected);
        _endLoading(true);
        if (_isOffline) {
          _isOffline = false;
          _mayBeLost = true;
          _checkIn(checkDelay);
        }
      case WebPlayerNotReady():
        _isOffline = true;
        _checkTimer?.cancel();
      case WebPlayerStateChanged(:final WebPlayerState? state):
        _stateChanged(state);
      case WebPlayerFailed(:final WebPlayerError error):
        _failed(error, event);
      case WebPlayerEnded():
        _ended();
    }
  }

  void _stateChanged(WebPlayerState? state) {
    if (state == null) {
      if (!_hasItem) {
        return;
      }
      _hasItem = false;
      _publishStopped();
      _takeoverTimer = Timer(takeoverDelay, () => _takeovers.add(null));
      return;
    }
    _takeoverTimer?.cancel();
    _hasItem = true;
    _last = state;
    _onStarting?.call(state);
    _publish(
      PlayerState(
        // The row the user chose has the track asked for, not the version
        // Spotify plays in its place.
        trackUri: state.originalUri ?? state.uri,
        trackName: state.name,
        artistName: state.artists.join(', '),
        albumName: state.albumName,
        imageRef: state.coverUrl?.toString(),
        position: state.position,
        duration: state.duration,
        // The position doesn't move while loading.
        isPaused: state.isPaused || state.isLoading,
        isEpisode: state.type == WebPlayerItemType.episode,
        contextUri: state.contextUri,
        canSeek: state.canSeek,
      ),
    );
    if (_mayBeLost && !_isOffline) {
      _checkIn(
        state.isPaused
            ? Duration.zero
            : state.isLoading
            ? stuckLoading
            : state.duration - state.position + stuckAtEnd,
      );
    }
  }

  void _failed(WebPlayerError error, WebPlayerFailed event) {
    debugPrint('Playback: the web player failed: ${error.name}');
    switch (error) {
      case WebPlayerError.login:
        // Spotify may have refused a token that only seemed good.
        if (!_refreshedLogin && _loading != null) {
          _refreshedLogin = true;
          unawaited(_loadWithNewToken());
        } else {
          _loadedTwice = true;
          _loadFailed(const LoginNeeded());
        }
      case WebPlayerError.account:
        _loadedTwice = true;
        _loadFailed(const PremiumRequired());
      case WebPlayerError.start:
        _loadFailed(const ConnectionFailed());
      case WebPlayerError.playback:
        final DateTime? commandAt = _commandAt;
        if (commandAt != null &&
            clock.now().difference(commandAt) < reportsFailuresFor) {
          _commandAt = null;
          _report(const PlayRefused());
        }
    }
  }

  Future<void> _loadWithNewToken() async {
    final Completer<bool>? loading = _loading;
    try {
      await _accessToken(forceRefresh: true);
    } on SpotifyAuthException {
      // Loading again finds out what is wrong.
    }
    if (_wanted && loading != null && identical(_loading, loading)) {
      await _load();
    }
  }

  void _ended() {
    final bool wasPlaying = _hasItem && !(_last?.isPaused ?? true);
    final bool isFront = _inForeground.value;
    final DateTime? since = _foregroundSince;
    _forgetPlayer();
    _publishStopped();
    _setConnection(PlaybackConnection.disconnected);
    if (_loading != null) {
      _loadedTwice = _loadedTwice || !isFront;
      _loadFailed(const ConnectionFailed());
    } else if (_next != null) {
      // Starts the selection again, on a new player.
      _replace(_next);
    } else if (isFront) {
      final bool endedInFront =
          since == null || clock.now().difference(since) >= lateEnd;
      unawaited(wasPlaying && endedInFront ? _playOn() : _ensureLoaded());
    }
    // In the background, [_foregroundChanged] loads it.
  }

  void _foregroundChanged() {
    final bool isFront = _inForeground.value;
    _foregroundSince = isFront ? clock.now() : null;
    if (!isFront || !_wanted) {
      return;
    }
    if (_mayBeLost && !_isOffline) {
      _checkIn(Duration.zero);
    }
    if (!_isOffline) {
      unawaited(_ensureLoaded());
    }
  }

  // A device Spotify lost.

  void _checkIn(Duration delay) {
    _checkTimer?.cancel();
    _checkTimer = Timer(delay, () => unawaited(_checkDevice()));
  }

  /// Loads the player again if Spotify no longer knows its device. Music
  /// that still plays, from what is buffered, is left alone until it should
  /// have ended.
  Future<void> _checkDevice() async {
    final String? device = _player.deviceId;
    final PlayerState? player = _state.value.player;
    if (!_mayBeLost || _isOffline || device == null || _starting != null) {
      return;
    }
    final bool wasPlaying = _hasItem && !(_last?.isPaused ?? true);
    if (wasPlaying && player != null && !player.isPaused) {
      final Duration left =
          player.duration - TrackProgress.positionAt(player, clock.now());
      if (left > Duration.zero) {
        _checkIn(left + stuckAtEnd);
        return;
      }
    }
    // In the background, only playing keeps the app running to load.
    if (!_inForeground.value && !wasPlaying) {
      return;
    }
    final bool isKnown;
    try {
      isKnown = (await _devices.devices()).any(
        (SpotifyDevice other) => other.id == device,
      );
    } on Object {
      _checkIn(checkRetry);
      return;
    }
    if (_player.deviceId != device || _starting != null) {
      return;
    }
    if (isKnown) {
      _mayBeLost = false;
      return;
    }
    debugPrint('Playback: Spotify lost the web player; loading it again');
    if (wasPlaying && player != null) {
      final PlayRequest request = _resumeRequest(
        player,
        TrackProgress.positionAt(player, clock.now()),
      );
      if (await _loadAgain() && _starting == null) {
        await _start(request);
      }
    } else {
      await _loadAgain();
    }
  }

  // What the app sees.

  /// Shows the last track paused where it got to.
  void _publishStopped() {
    final PlayerState? player = _state.value.player;
    if (player != null && !player.isPaused) {
      _publish(player.pausedAt(TrackProgress.positionAt(player, clock.now())));
    }
  }

  void _publish(PlayerState player) {
    final PlayerState received = player.receivedAt(clock.now());
    _state.value = _state.value.copyWith(player: received);
    _playerStates.add(received);
  }

  void _setConnection(PlaybackConnection connection) =>
      _state.value = _state.value.copyWith(connection: connection);

  void _report(PlaybackError error) {
    if (!_errors.isClosed) {
      _errors.add(error);
    }
  }
}
