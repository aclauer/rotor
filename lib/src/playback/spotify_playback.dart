import 'dart:async';
import 'dart:collection';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/spotify_remote.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';

/// [Playback] through the Spotify app, on a [SpotifyRemote].
///
/// **Connecting.** Each command connects first if needed:
/// 1. If Spotify isn't installed, it fails with [SpotifyNotInstalled].
/// 2. With Rotor's own access token from the login ([SpotifyAuth]), which
///    has the `app-remote-control` scope, it connects without leaving Rotor.
///    This only works while the Spotify app is running.
/// 3. Otherwise (no login, Spotify not running, or the token refused), it
///    switches to Spotify, which starts what was asked for and returns to
///    Rotor with a token of its own. If the user comes back to Rotor without
///    Spotify returning, Rotor stops waiting [authorizationGrace] later and
///    fails with [ConnectionCancelled].
///
/// **Commands** run one at a time, in order. A command that finds the
/// connection gone connects again and retries once.
///
/// **Playing in a context** ([PlayInContext]) plays the context from the
/// track's index. If Spotify refuses the context, or doesn't report the
/// track within [startCheckTimeout], the track plays on its own instead.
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
    this.connectTimeout = const Duration(seconds: 15),
    this.authorizationGrace = const Duration(seconds: 3),
    this.startCheckTimeout = const Duration(seconds: 3),
  });

  final SpotifyRemote _remote;
  final SpotifyAuth _auth;
  final Stream<void>? _appResumed;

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
  Future<void> play(PlayRequest request) => _enqueue(
    () => _withConnection(request.startUri, (bool switched) async {
      if (!_canPlayOnDemand) {
        throw const PremiumRequired();
      }
      switch (request) {
        case PlayTrack(:final String uri):
          await _remote.play(uri);
        case PlayContext(:final String uri):
          await _remote.play(uri);
        case PlayInContext():
          await _playInContext(request);
      }
    }),
  );

  @override
  Future<void> togglePlayPause() => _enqueue(
    // An empty URI: Spotify resumes what it last played.
    () => _withConnection('', (bool switched) async {
      if (switched) {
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
  Future<void> skipNext() =>
      _enqueue(() => _withConnection('', (_) => _remote.skipNext()));

  @override
  Future<void> skipPrevious() =>
      _enqueue(() => _withConnection('', (_) => _remote.skipPrevious()));

  @override
  Future<void> seek(Duration position) => _enqueue(
    () => _withConnection(
      '',
      (_) => _remote.seekTo(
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

  /// Stops listening to Spotify. The playback isn't used again.
  void dispose() {
    _disposed = true;
    unawaited(_events?.cancel());
    _state.dispose();
    unawaited(_playerStates.close());
    unawaited(_errors.close());
  }

  Future<void> _enqueue(Future<void> Function() command) {
    final Future<void> done = _tail.then((_) async {
      try {
        await command();
      } on PlaybackError catch (error) {
        if (!_disposed) {
          _errors.add(error);
        }
      }
    });
    _tail = done;
    return done;
  }

  /// Connects if needed, then runs [command] with whether connecting
  /// switched to the Spotify app. If the connection turns out to be gone,
  /// connects again and runs it once more.
  Future<void> _withConnection(
    String startUri,
    Future<void> Function(bool switched) command,
  ) async {
    for (int attempt = 0; ; attempt++) {
      final bool switched = await _ensureConnected(startUri);
      try {
        await command(switched);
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

  /// Connects unless connected. Returns whether it switched to the Spotify
  /// app, which then already started [startUri].
  Future<bool> _ensureConnected(String startUri) async {
    if (_state.value.connection == PlaybackConnection.connected) {
      return false;
    }
    _setConnection(PlaybackConnection.connecting);
    try {
      final bool switched = await _connect(startUri);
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
      return switched;
    } on Object {
      _setConnection(PlaybackConnection.disconnected);
      rethrow;
    }
  }

  Future<bool> _connect(String startUri) async {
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
        return false;
      } on SpotifyRemoteException catch (error) {
        if (error.error == SpotifyRemoteError.unavailable) {
          throw const PlaybackUnavailable();
        }
        // Spotify isn't running, or refused the token: switch to it.
      } on TimeoutException {
        // Switch to Spotify instead.
      }
    }
    await _authorize(startUri);
    return true;
  }

  Future<String?> _token() async {
    try {
      return await _auth.accessToken();
    } on SpotifyAuthException {
      // Not logged in: Spotify gives a token of its own.
      return null;
    }
  }

  Future<void> _authorize(String playUri) async {
    Timer? grace;
    final StreamSubscription<void>? resumes = _appResumed?.listen((_) {
      grace?.cancel();
      grace = Timer(authorizationGrace, () {
        unawaited(_remote.cancelAuthorization().catchError((Object _) {}));
      });
    });
    try {
      await _remote.authorize(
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
    bool matches(PlayerState? player) =>
        player != null &&
        (player.trackUri == request.trackUri ||
            (request.trackName != null &&
                player.trackName == request.trackName));
    // Listening from before the command, so a state Spotify reports right
    // away isn't missed.
    final Completer<bool> reported = Completer<bool>();
    final StreamSubscription<PlayerState> states = _playerStates.stream.listen((
      PlayerState player,
    ) {
      if (matches(player) && !reported.isCompleted) {
        reported.complete(true);
      }
    });
    try {
      try {
        await _remote.playInContext(request.contextUri, request.index);
      } on SpotifyRemoteException catch (error) {
        if (error.error == SpotifyRemoteError.contextFailed ||
            error.error == SpotifyRemoteError.requestFailed) {
          await _remote.play(request.trackUri);
          return;
        }
        rethrow;
      }
      // Whether Spotify reports the track within [startCheckTimeout], or
      // plays it once that time is up.
      final bool started = await reported.future.timeout(
        startCheckTimeout,
        onTimeout: () async {
          try {
            return matches(await _remote.playerState());
          } on SpotifyRemoteException {
            // Can't tell: leave it playing.
            return true;
          }
        },
      );
      if (!started) {
        await _remote.play(request.trackUri);
      }
    } finally {
      await states.cancel();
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
