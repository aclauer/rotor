import 'dart:async';
import 'dart:collection';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/spotify_remote.dart';
import 'package:rotor/src/playback/spotify_web_player.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';

/// [Playback] through the Spotify app, on a [SpotifyRemote].
///
/// **Connecting.** Each command connects first if needed:
/// 1. If Spotify isn't installed, it fails with [SpotifyNotInstalled].
/// 2. With Rotor's own access token from the login ([SpotifyAuth]), which
///    has the `app-remote-control` scope, it connects without leaving Rotor.
///    This only works while the Spotify app is running.
/// 3. Otherwise (no login, Spotify not running, the token refused, or no
///    answer within [connectTimeout]), it switches to Spotify, which starts
///    what was asked for and returns to Rotor with a token of its own. If
///    the user comes back to Rotor without Spotify returning, Rotor stops
///    waiting [authorizationGrace] later and fails with
///    [ConnectionCancelled].
///
/// **Commands** run one at a time, in order. A command that finds the
/// connection gone connects again and retries once. While a selection waits
/// to start, a newer one replaces it. When connecting fails, the commands
/// that queued up behind it are dropped, so one failure shows one message
/// and doesn't switch to Spotify again.
///
/// **Playing in a context** ([PlayInContext]) plays the context from the
/// track's index. If Spotify refuses the context, it tries the
/// [PlayInContext.alternativeContextUri], if any. If Spotify starts another
/// track of the context, or doesn't report the track within
/// [startCheckTimeout], the track plays on its own instead.
///
/// It turns shuffle off first, so the selected track plays on in order, as
/// on the hardware. If Spotify refuses that, it plays anyway.
///
/// **Shuffling** ([PlayShuffled]) turns shuffle on first, then plays the
/// context, so Spotify starts at a random track rather than the first. It
/// plays the context even after a switch to Spotify started it, since that
/// start came before shuffle was on. If Spotify refuses the context, or
/// doesn't report it starting within [startCheckTimeout], it tries
/// [PlayShuffled.alternativeContextUri], then
/// [PlayShuffled.fallbackTrackUri]. If shuffle can't be turned on, nothing
/// plays.
///
/// **Playing without a connection.** With a [SpotifyWebPlayer], a selection
/// made while not connected first goes through the Web API, which starts
/// the phone's Spotify app without leaving Rotor as long as its process is
/// alive. If that plays, Rotor then connects with its own token, without a
/// switch and without an error if it fails, so the player state and the
/// buttons work. If it doesn't play, whatever the Web API answered, the
/// selection connects as above, and only a failure there shows an error. The
/// selection stays replaceable meanwhile, and a newer one that replaced it
/// plays next. After a selection plays through the connection, the Web
/// API's active device is saved if it is a phone playing that selection, so
/// the next selection can reach the phone directly.
///
/// Each selection logs which way it played, in release builds too.
///
/// **Cover images** ([fetchImage]) come from the Spotify app, only while
/// connected, outside the command queue. The last [imageCacheSize] are kept.
class SpotifyPlayback implements Playback {
  SpotifyPlayback({
    required this._remote,
    required this._auth,
    required this.clientId,
    required this.redirectUri,
    this._appResumed,
    this._webPlayer,
    this.connectTimeout = const Duration(seconds: 5),
    this.authorizationGrace = const Duration(seconds: 3),
    this.startCheckTimeout = const Duration(seconds: 3),
  });

  final SpotifyRemote _remote;
  final SpotifyAuth _auth;
  final Stream<void>? _appResumed;
  final SpotifyWebPlayer? _webPlayer;

  /// The Client ID from the Spotify dashboard. Empty when the build has none.
  final String clientId;

  /// Where Spotify returns to Rotor after a switch to the Spotify app.
  final Uri redirectUri;

  /// How long a connection with Rotor's token may take before Rotor
  /// switches to Spotify instead.
  final Duration connectTimeout;

  /// How long after the user comes back to Rotor it still waits for
  /// Spotify's return.
  final Duration authorizationGrace;

  /// How long Rotor waits for Spotify to report the track it asked for
  /// when playing in a context.
  final Duration startCheckTimeout;

  /// How many cover images are kept.
  static const int imageCacheSize = 12;

  /// The size, in pixels, cover images are asked for: enough for the
  /// Now Playing art at 3x.
  static const int imageSize = 384;

  // The cover images by image reference, least recently used first.
  final LinkedHashMap<String, Future<Uint8List?>> _images =
      LinkedHashMap<String, Future<Uint8List?>>();

  final ValueNotifier<PlaybackState> _state = ValueNotifier<PlaybackState>(
    const PlaybackState(),
  );
  final StreamController<PlayerState> _playerStates =
      StreamController<PlayerState>.broadcast();
  final StreamController<PlaybackError> _errors =
      StreamController<PlaybackError>.broadcast(sync: true);

  StreamSubscription<SpotifyRemoteEvent>? _events;
  Future<void> _tail = Future<void>.value();
  bool _canPlayOnDemand = true;
  bool _disposed = false;

  /// How many connections have failed. A command queued before a failure
  /// is dropped.
  int _failedConnections = 0;

  /// How many commands were queued so far.
  int _queuedCommands = 0;

  /// The last selection queued, while it can still be replaced: it hasn't
  /// started, and nothing was queued after it.
  _PendingPlay? _replaceablePlay;

  @override
  ValueListenable<PlaybackState> get state => _state;

  @override
  Stream<PlayerState> get playerStates => _playerStates.stream;

  @override
  Stream<PlaybackError> get errors => _errors.stream;

  /// What the user's app resuming looks like to [SpotifyPlayback]: an event
  /// each time the app comes back to the foreground.
  static Stream<void> appResumes() {
    final StreamController<void> resumes = StreamController<void>.broadcast();
    // Kept for the app's life, like the playback that listens to it.
    AppLifecycleListener(onResume: () => resumes.add(null));
    return resumes.stream;
  }

  @override
  Future<void> play(PlayRequest request) {
    _webPlayer?.supersede();
    // A newer selection replaces one that hasn't started yet, such as while
    // connecting, as long as nothing was queued after it. Behind a button
    // press, it queues, so the press keeps its place.
    final _PendingPlay? waiting = _replaceablePlay;
    if (waiting != null &&
        !waiting.taken &&
        waiting.queuedAt == _queuedCommands) {
      waiting.request = request;
      return waiting.done;
    }
    final _PendingPlay pending = _PendingPlay(request);
    pending.done = _enqueue(() => _playPending(pending));
    pending.queuedAt = _queuedCommands;
    _replaceablePlay = pending;
    return pending.done;
  }

  Future<void> _playPending(_PendingPlay pending) async {
    final SpotifyWebPlayer? webPlayer = _webPlayer;
    // The selection stays replaceable while the Web API tries it and Rotor
    // connects after it, and a newer one that replaced it plays next.
    while (webPlayer != null &&
        _state.value.connection != PlaybackConnection.connected) {
      final PlayRequest request = pending.request;
      final WebPlayPath? path = await webPlayer.play(
        request,
        isWanted: () => identical(pending.request, request),
      );
      if (path == null) {
        if (identical(pending.request, request)) {
          break;
        }
        // A newer selection replaced it and ended the attempt: try that
        // one instead.
        continue;
      }
      debugPrint(switch (path) {
        WebPlayPath.cachedDevice =>
          'Playback: played through the Web API on the saved device',
        WebPlayPath.lookedUpDevice =>
          'Playback: played through the Web API after a device lookup',
      });
      await _connectQuietly();
      if (identical(pending.request, request)) {
        _take(pending);
        return;
      }
    }
    await _withConnection(() => pending.request.startUri, (
      String? started,
    ) async {
      // Taken once connected, so the newest selection plays.
      _take(pending);
      final PlayRequest request = pending.request;
      if (!_canPlayOnDemand) {
        throw const PremiumRequired();
      }
      switch (request) {
        case PlayTrack(:final String uri) || PlayContext(:final String uri):
          // After a switch, Spotify may have started it already.
          if (started != uri) {
            await _remote.play(uri);
          }
        case PlayInContext():
          await _setShuffleOff();
          await _playInContext(request);
        case PlayShuffled():
          await _playShuffled(request);
      }
      debugPrint(
        started == null
            ? 'Playback: played through App Remote'
            : 'Playback: played after switching to Spotify',
      );
      if (webPlayer != null) {
        unawaited(webPlayer.rememberActiveDevice(request));
      }
    });
  }

  /// Stops [pending] from being replaced by a newer selection.
  void _take(_PendingPlay pending) {
    pending.taken = true;
    if (identical(_replaceablePlay, pending)) {
      _replaceablePlay = null;
    }
  }

  @override
  Future<void> togglePlayPause() => _enqueue(
    // An empty URI: Spotify resumes what it last played.
    () => _withConnection(() => '', (String? started) async {
      if (started != null) {
        // Spotify resumed when it opened.
        return;
      }
      final PlayerState? player = _state.value.player;
      if (player == null || player.isPaused) {
        await _remote.resume();
      } else {
        await _remote.pause();
      }
    }),
  );

  @override
  Future<void> skipNext() => _enqueue(
    () => _withConnection(() => '', (String? _) => _remote.skipNext()),
  );

  @override
  Future<void> skipPrevious() => _enqueue(
    () => _withConnection(() => '', (String? _) => _remote.skipPrevious()),
  );

  @override
  Future<void> seek(Duration position) => _enqueue(
    () => _withConnection(
      () => '',
      (String? _) => _remote.seekTo(
        position.inMilliseconds < 0 ? 0 : position.inMilliseconds,
      ),
    ),
  );

  @override
  Future<Uint8List?> fetchImage(String imageRef) {
    final Future<Uint8List?>? cached = _images.remove(imageRef);
    if (cached != null) {
      // Now the most recently used.
      _images[imageRef] = cached;
      return cached;
    }
    if (_disposed || _state.value.connection != PlaybackConnection.connected) {
      return Future<Uint8List?>.value();
    }
    late final Future<Uint8List?> image;
    image = _remote
        .fetchImage(imageRef, imageSize)
        .then<Uint8List?>(
          (Uint8List bytes) => bytes,
          onError: (Object _) {
            // Not kept, so a later call tries again.
            if (identical(_images[imageRef], image)) {
              _images.remove(imageRef);
            }
            return null;
          },
        );
    _images[imageRef] = image;
    while (_images.length > imageCacheSize) {
      _images.remove(_images.keys.first);
    }
    return image;
  }

  /// Stops listening to Spotify, stops waiting for it, and disconnects. The
  /// playback isn't used again.
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    unawaited(_events?.cancel());
    unawaited(_remote.cancelAuthorization().catchError((Object _) {}));
    unawaited(_remote.disconnect().catchError((Object _) {}));
    _state.dispose();
    unawaited(_playerStates.close());
    unawaited(_errors.close());
  }

  /// Runs [command] after the ones before it. Never fails: a
  /// [PlaybackError] goes to [errors], and anything else shows as
  /// [PlayRefused]. A command queued before a connection failed is dropped.
  Future<void> _enqueue(Future<void> Function() command) {
    final int failedConnections = _failedConnections;
    _queuedCommands++;
    final Future<void> done = _tail.then((_) async {
      if (_disposed || _failedConnections != failedConnections) {
        return;
      }
      try {
        await command();
      } on PlaybackError catch (error) {
        _report(error);
      } on Object catch (error, stack) {
        debugPrint('Playback command failed: $error\n$stack');
        _report(const PlayRefused());
      }
    });
    // [done] never fails, but keep the queue going whatever happens.
    _tail = done.catchError((Object _) {});
    return _tail;
  }

  void _report(PlaybackError error) {
    if (!_disposed) {
      _errors.add(error);
    }
  }

  /// Connects if needed, then runs [command] with what Spotify started if
  /// connecting switched to the Spotify app, or null. If the connection
  /// turns out to be gone, connects again and runs it once more. [startUri] is what Spotify
  /// should start if Rotor switches to it.
  Future<void> _withConnection(
    String Function() startUri,
    Future<void> Function(String? started) command,
  ) async {
    for (int attempt = 0; ; attempt++) {
      final String? started = await _ensureConnected(startUri);
      try {
        await command(started);
        return;
      } on SpotifyRemoteException catch (error) {
        switch (error.error) {
          case SpotifyRemoteError.notConnected ||
              SpotifyRemoteError.connectionLost:
            _setConnection(PlaybackConnection.disconnected);
            if (attempt > 0) {
              throw const ConnectionLost();
            }
          case SpotifyRemoteError.unavailable:
            throw const PlaybackUnavailable();
          case _:
            throw const PlayRefused();
        }
      }
    }
  }

  /// Connects unless connected. If it switched to the Spotify app, returns
  /// the URI Spotify started (empty for what it last played); otherwise
  /// null.
  Future<String?> _ensureConnected(String Function() startUri) async {
    if (_state.value.connection == PlaybackConnection.connected) {
      return null;
    }
    _setConnection(PlaybackConnection.connecting);
    try {
      final String? started = await _connect(startUri);
      await _connected();
      return started;
    } on Object {
      _failedConnections++;
      // The commands queued behind it are dropped, so a newer selection
      // mustn't join one of them.
      _replaceablePlay = null;
      _setConnection(PlaybackConnection.disconnected);
      rethrow;
    }
  }

  /// Marks the connection made, and reads whether the account can choose
  /// what to play and what Spotify is playing.
  Future<void> _connected() async {
    _setConnection(PlaybackConnection.connected);
    try {
      _canPlayOnDemand = await _remote.canPlayOnDemand();
    } on SpotifyRemoteException {
      // Assume it can; a refused command says so anyway.
      _canPlayOnDemand = true;
    }
    try {
      final PlayerState? player = await _remote.playerState();
      if (player != null) {
        _setPlayer(player);
      }
    } on SpotifyRemoteException {
      // The subscription reports it soon.
    }
  }

  /// Connects with Rotor's token only: never switches to Spotify and never
  /// reports an error. Stays disconnected if it fails, and the next command
  /// connects as usual.
  Future<void> _connectQuietly() async {
    if (_disposed || clientId.isEmpty) {
      return;
    }
    _events ??= _remote.events.listen(_onEvent);
    final String? token = await _token();
    if (token == null) {
      return;
    }
    try {
      await _remote
          .connect(
            clientId: clientId,
            redirectUri: redirectUri,
            accessToken: token,
          )
          .timeout(connectTimeout);
    } on Object catch (error) {
      // A connect still running is ended by the next command's switch to
      // Spotify, if it needs one.
      debugPrint("Playback: couldn't connect after the Web API: $error");
      return;
    }
    if (!_disposed) {
      await _connected();
    }
  }

  Future<String?> _connect(String Function() startUri) async {
    if (_disposed) {
      throw const ConnectionFailed();
    }
    if (clientId.isEmpty) {
      throw PlaybackNotSetUp(const SpotifyConfigMissing().message);
    }
    _events ??= _remote.events.listen(_onEvent);
    final bool installed;
    try {
      installed = await _remote.isSpotifyInstalled();
    } on SpotifyRemoteException catch (error) {
      throw _connectionError(error);
    }
    if (!installed) {
      throw const SpotifyNotInstalled();
    }
    final String? token = await _token();
    if (token != null) {
      try {
        await _remote
            .connect(
              clientId: clientId,
              redirectUri: redirectUri,
              accessToken: token,
            )
            .timeout(connectTimeout);
        return null;
      } on SpotifyRemoteException catch (error) {
        if (error.error == SpotifyRemoteError.unavailable) {
          throw const PlaybackUnavailable();
        }
        // Spotify isn't running, or refused the token: switch to it.
      } on TimeoutException {
        // Spotify may be suspended: switch to it instead. The bridge drops
        // the attempt still running.
      }
    }
    if (_disposed) {
      throw const ConnectionFailed();
    }
    final String uri = startUri();
    final bool switched = await _authorize(uri);
    return switched ? uri : null;
  }

  Future<String?> _token() async {
    try {
      return await _auth.accessToken();
    } on SpotifyAuthException {
      // Not logged in: Spotify gives a token of its own.
      return null;
    }
  }

  Future<bool> _authorize(String playUri) async {
    Timer? grace;
    final StreamSubscription<void>? resumes = _appResumed?.listen((_) {
      grace?.cancel();
      grace = Timer(authorizationGrace, () {
        unawaited(_remote.cancelAuthorization().catchError((Object _) {}));
      });
    });
    try {
      return await _remote.authorize(
        clientId: clientId,
        redirectUri: redirectUri,
        playUri: playUri,
      );
    } on SpotifyRemoteException catch (error) {
      throw _connectionError(error);
    } finally {
      grace?.cancel();
      await resumes?.cancel();
    }
  }

  static PlaybackError _connectionError(SpotifyRemoteException error) =>
      switch (error.error) {
        SpotifyRemoteError.notInstalled => const SpotifyNotInstalled(),
        SpotifyRemoteError.unavailable => const PlaybackUnavailable(),
        SpotifyRemoteError.cancelled => const ConnectionCancelled(),
        _ => const ConnectionFailed(),
      };

  Future<void> _playInContext(PlayInContext request) async {
    for (final String contextUri in <String>[
      request.contextUri,
      ?request.alternativeContextUri,
    ]) {
      try {
        await _playContextChecked(request, contextUri);
        return;
      } on SpotifyRemoteException catch (error) {
        if (error.error != SpotifyRemoteError.contextFailed &&
            error.error != SpotifyRemoteError.requestFailed) {
          rethrow;
        }
        if (kDebugMode) {
          debugPrint(
            'Spotify refused the context $contextUri: ${error.message}',
          );
        }
      }
    }
    await _remote.play(request.trackUri);
  }

  /// Turns shuffle off, as Shuffle Songs leaves it on. A refusal is only
  /// logged: the selection plays anyway.
  Future<void> _setShuffleOff() async {
    try {
      await _remote.setShuffle(false);
    } on SpotifyRemoteException catch (error) {
      if (error.error != SpotifyRemoteError.requestFailed) {
        rethrow;
      }
      if (kDebugMode) {
        debugPrint("Spotify didn't turn shuffle off: ${error.message}");
      }
    }
  }

  Future<void> _playShuffled(PlayShuffled request) async {
    await _remote.setShuffle(true);
    for (final String uri in <String>[
      request.contextUri,
      ?request.alternativeContextUri,
    ]) {
      try {
        if (await _playShuffledContext(uri)) {
          return;
        }
        if (kDebugMode) {
          debugPrint("Spotify didn't start $uri");
        }
      } on SpotifyRemoteException catch (error) {
        if (error.error != SpotifyRemoteError.contextFailed &&
            error.error != SpotifyRemoteError.requestFailed) {
          rethrow;
        }
        if (kDebugMode) {
          debugPrint('Spotify refused $uri: ${error.message}');
        }
      }
    }
    final String? fallback = request.fallbackTrackUri;
    if (fallback == null) {
      throw const PlayRefused();
    }
    await _remote.play(fallback);
  }

  /// Plays [contextUri] and answers whether Spotify started it: a player
  /// state from that context, or with another track than before. Throws
  /// the [SpotifyRemoteException] of a refused context.
  Future<bool> _playShuffledContext(String contextUri) {
    final String? before = _state.value.player?.trackUri;
    bool started(PlayerState player) =>
        player.contextUri == contextUri || player.trackUri != before;
    return _checkStart(
      () => _remote.play(contextUri),
      decide: (PlayerState player) => started(player) ? true : null,
      onTimeout: (PlayerState? player) => player != null && started(player),
    );
  }

  /// Runs [command], watching the player states Spotify reports from before
  /// it, until [decide] answers true (started) or false (not started); null
  /// waits on. If nothing decides within [startCheckTimeout], it reads the
  /// player state once and answers [onTimeout] of it. If it can't tell, or
  /// the connection is lost, it counts as started.
  Future<bool> _checkStart(
    Future<void> Function() command, {
    required bool? Function(PlayerState player) decide,
    required bool Function(PlayerState? player) onTimeout,
  }) async {
    final Completer<bool> started = Completer<bool>();
    void answer(bool value) {
      if (!started.isCompleted) {
        started.complete(value);
      }
    }

    // Listening from before the command, so a state Spotify reports right
    // away isn't missed.
    final StreamSubscription<PlayerState> states = _playerStates.stream.listen((
      PlayerState player,
    ) {
      final bool? decided = decide(player);
      if (decided != null) {
        answer(decided);
      }
    });
    // A lost connection ends the check; playback stays as it is.
    void connectionChanged() {
      if (_state.value.connection == PlaybackConnection.disconnected) {
        answer(true);
      }
    }

    _state.addListener(connectionChanged);
    try {
      await command();
      return await started.future.timeout(
        startCheckTimeout,
        onTimeout: () async {
          try {
            return onTimeout(await _remote.playerState());
          } on SpotifyRemoteException {
            // Can't tell: leave it playing.
            return true;
          }
        },
      );
    } finally {
      if (!_disposed) {
        _state.removeListener(connectionChanged);
      }
      await states.cancel();
    }
  }

  /// Plays [contextUri] from [request]'s index, and checks that Spotify
  /// starts [request]'s track. If it starts another track of the context,
  /// or reports none within [startCheckTimeout], plays the track on its
  /// own. Throws the [SpotifyRemoteException] of a refused context.
  Future<void> _playContextChecked(
    PlayInContext request,
    String contextUri,
  ) async {
    bool matches(PlayerState player) =>
        player.trackUri == request.trackUri ||
        (request.trackName != null && player.trackName == request.trackName);
    // What played before, so a late report of it isn't taken as the start.
    final String? before = _state.value.player?.trackUri;
    final bool ok = await _checkStart(
      () => _remote.playInContext(contextUri, request.index),
      decide: (PlayerState player) {
        if (matches(player)) {
          return true;
        }
        // Another track of the context: Spotify's index differs.
        if (player.contextUri == contextUri && player.trackUri != before) {
          return false;
        }
        return null;
      },
      onTimeout: (PlayerState? player) => player == null || matches(player),
    );
    if (!ok) {
      await _remote.play(request.trackUri);
    }
  }

  void _onEvent(SpotifyRemoteEvent event) {
    if (_disposed) {
      return;
    }
    switch (event) {
      case SpotifyPlayerStateEvent(:final PlayerState state):
        _setPlayer(state);
      case SpotifyDisconnectedEvent():
        _setConnection(PlaybackConnection.disconnected);
    }
  }

  void _setPlayer(PlayerState player) {
    if (_disposed) {
      return;
    }
    final PlayerState received = player.receivedAt(clock.now());
    _state.value = _state.value.copyWith(player: received);
    _playerStates.add(received);
  }

  void _setConnection(PlaybackConnection connection) {
    if (_disposed) {
      return;
    }
    _state.value = _state.value.copyWith(connection: connection);
  }
}

/// A selection in the queue. Its [request] can still change until it is
/// [taken].
class _PendingPlay {
  _PendingPlay(this.request);

  PlayRequest request;
  bool taken = false;

  /// [SpotifyPlayback._queuedCommands] right after it was queued.
  int queuedAt = 0;

  late final Future<void> done;
}
