import 'dart:async';
import 'dart:typed_data';

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/spotify_remote.dart';

/// A [SpotifyRemote] that acts like the Spotify app, with no platform code.
///
/// By default Spotify is installed and running, and every command works.
/// Each call is recorded in [calls], such as `connect` or `play spotify:x`.
class FakeSpotifyRemote implements SpotifyRemote {
  final StreamController<SpotifyRemoteEvent> _events =
      StreamController<SpotifyRemoteEvent>.broadcast();

  final List<String> calls = <String>[];

  bool installed = true;

  /// Whether a connection with a token works (Spotify is running).
  bool running = true;

  /// Whether Spotify connects after [authorize]. When false, [authorize]
  /// waits until [cancelAuthorization].
  bool authorizes = true;

  /// What [authorize] fails with, if set.
  SpotifyRemoteError? authorizeError;

  bool premium = true;

  bool connected = false;

  /// Errors for the next call of each method, by name, such as `play`.
  final Map<String, SpotifyRemoteError> failNext =
      <String, SpotifyRemoteError>{};

  /// Anything thrown by the next call of each method, by name, such as a
  /// [StateError] the bridge never sends.
  final Map<String, Object> throwNext = <String, Object>{};

  /// Whether a connection with a token never answers, as with a Spotify
  /// app suspended in the background.
  bool connectHangs = false;

  /// Whether a pause is never answered.
  bool pauseHangs = false;

  /// While set, a connection with a token waits for it to complete.
  Completer<void>? connectGate;

  /// Whether commands report a player state after playing.
  bool reportsAfterPlay = true;

  /// Errors for every call of each method, by name.
  final Map<String, SpotifyRemoteError> alwaysFail =
      <String, SpotifyRemoteError>{};

  /// The player state Spotify reports after each command, from the URI
  /// played. Defaults to a state for the track or context URI itself.
  PlayerState Function(String uri)? stateAfterPlay;

  /// What [playerState] returns.
  PlayerState? player;

  /// The access token of the last [connect].
  String? token;

  Completer<void>? _authorization;

  @override
  Stream<SpotifyRemoteEvent> get events => _events.stream;

  /// Reports [state] as Spotify's new player state.
  void report(PlayerState state) {
    player = state;
    _events.add(SpotifyPlayerStateEvent(state));
  }

  /// Drops the connection, as Spotify does after a while in the background.
  void dropConnection() {
    connected = false;
    _events.add(const SpotifyDisconnectedEvent());
  }

  Future<void> _command(String name, [String? argument]) async {
    calls.add(argument == null ? name : '$name $argument');
    final Object? thrown = throwNext.remove(name);
    if (thrown != null) {
      throw thrown;
    }
    final SpotifyRemoteError? error = failNext.remove(name) ?? alwaysFail[name];
    if (error != null) {
      throw SpotifyRemoteException(error);
    }
    if (!connected) {
      throw const SpotifyRemoteException(SpotifyRemoteError.notConnected);
    }
  }

  @override
  Future<bool> isSpotifyInstalled() async {
    calls.add('isSpotifyInstalled');
    final SpotifyRemoteError? error = failNext.remove('isSpotifyInstalled');
    if (error != null) {
      throw SpotifyRemoteException(error);
    }
    return installed;
  }

  @override
  Future<void> connect({
    required String clientId,
    required Uri redirectUri,
    required String accessToken,
  }) async {
    calls.add('connect');
    token = accessToken;
    final SpotifyRemoteError? error = failNext.remove('connect');
    if (error != null) {
      throw SpotifyRemoteException(error);
    }
    if (connectHangs) {
      return Completer<void>().future;
    }
    final Completer<void>? gate = connectGate;
    if (gate != null) {
      await gate.future;
    }
    if (!running) {
      throw const SpotifyRemoteException(SpotifyRemoteError.connectionFailed);
    }
    connected = true;
  }

  /// Returns from Spotify with a token: the waiting [authorize] connects.
  void returnFromSpotify() {
    final Completer<void>? authorization = _authorization;
    _authorization = null;
    running = true;
    connected = true;
    authorization?.complete();
  }

  /// Whether [authorize] is waiting for Spotify's return.
  bool get isAuthorizing => _authorization != null;

  /// Whether [authorize] finds the bridge connected already, and so doesn't
  /// switch to Spotify.
  bool alreadyConnected = false;

  @override
  Future<bool> authorize({
    required String clientId,
    required Uri redirectUri,
    required String playUri,
  }) async {
    calls.add('authorize $playUri');
    final SpotifyRemoteError? error = authorizeError;
    if (error != null) {
      throw SpotifyRemoteException(error);
    }
    if (alreadyConnected) {
      connected = true;
      return false;
    }
    if (!authorizes) {
      final Completer<void> authorization = Completer<void>();
      _authorization = authorization;
      await authorization.future;
      return true;
    }
    running = true;
    connected = true;
    return true;
  }

  @override
  Future<void> cancelAuthorization() async {
    calls.add('cancelAuthorization');
    final Completer<void>? authorization = _authorization;
    _authorization = null;
    authorization?.completeError(
      const SpotifyRemoteException(SpotifyRemoteError.cancelled),
    );
  }

  @override
  Future<void> disconnect() async {
    calls.add('disconnect');
    connected = false;
  }

  PlayerState _stateFor(String uri) =>
      stateAfterPlay?.call(uri) ??
      PlayerState(
        trackUri: uri,
        trackName: uri,
        artistName: 'Artist',
        albumName: 'Album',
        position: Duration.zero,
        duration: const Duration(minutes: 3),
        isPaused: false,
      );

  /// URIs that [play] accepts without starting anything: no player state
  /// changes.
  final Set<String> silentUris = <String>{};

  /// URIs that [play] refuses as [SpotifyRemoteError.contextFailed].
  final Set<String> refusedUris = <String>{};

  @override
  Future<void> play(String uri) async {
    await _command('play', uri);
    if (refusedUris.contains(uri)) {
      throw const SpotifyRemoteException(SpotifyRemoteError.contextFailed);
    }
    if (silentUris.contains(uri)) {
      // Accepted, but nothing starts.
      return;
    }
    if (reportsAfterPlay) {
      report(_stateFor(uri));
    }
  }

  @override
  Future<void> playInContext(String contextUri, int index) async {
    await _command('playInContext', '$contextUri $index');
    if (reportsAfterPlay) {
      report(_stateFor('$contextUri#$index'));
    }
  }

  /// Whether Spotify's shuffle is on.
  bool shuffling = false;

  @override
  Future<void> setShuffle(bool enabled) async {
    await _command('setShuffle', '$enabled');
    shuffling = enabled;
  }

  @override
  Future<void> pause() async {
    if (pauseHangs) {
      return Completer<void>().future;
    }
    return _command('pause');
  }

  @override
  Future<void> resume() => _command('resume');

  @override
  Future<void> skipNext() => _command('skipNext');

  @override
  Future<void> skipPrevious() => _command('skipPrevious');

  @override
  Future<void> seekTo(int positionMs) => _command('seekTo', '$positionMs');

  @override
  Future<void> setPodcastPlaybackSpeed(double speed) =>
      _command('setPodcastPlaybackSpeed', '$speed');

  /// The bytes [fetchImage] returns for each image ID. Others fail.
  final Map<String, Uint8List> images = <String, Uint8List>{};

  @override
  Future<Uint8List> fetchImage(String imageId, int size) async {
    await _command('fetchImage', imageId);
    final Uint8List? bytes = images[imageId];
    if (bytes == null) {
      throw const SpotifyRemoteException(SpotifyRemoteError.requestFailed);
    }
    return bytes;
  }

  /// How many times [playerState] was called.
  int playerStateCalls = 0;

  @override
  Future<PlayerState?> playerState() async {
    playerStateCalls++;
    final SpotifyRemoteError? error = failNext.remove('playerState');
    if (error != null) {
      throw SpotifyRemoteException(error);
    }
    return player;
  }

  @override
  Future<bool> canPlayOnDemand() async => premium;
}
