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
  void disconnect() {
    connected = false;
    _events.add(const SpotifyDisconnectedEvent());
  }

  Future<void> _command(String name, [String? argument]) async {
    calls.add(argument == null ? name : '$name $argument');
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
    if (!running) {
      throw const SpotifyRemoteException(SpotifyRemoteError.connectionFailed);
    }
    connected = true;
  }

  @override
  Future<void> authorize({
    required String clientId,
    required Uri redirectUri,
    required String playUri,
  }) async {
    calls.add('authorize $playUri');
    final SpotifyRemoteError? error = authorizeError;
    if (error != null) {
      throw SpotifyRemoteException(error);
    }
    if (!authorizes) {
      final Completer<void> authorization = Completer<void>();
      _authorization = authorization;
      return authorization.future;
    }
    running = true;
    connected = true;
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

  @override
  Future<void> play(String uri) async {
    await _command('play', uri);
    report(_stateFor(uri));
  }

  @override
  Future<void> playInContext(String contextUri, int index) async {
    await _command('playInContext', '$contextUri $index');
    report(_stateFor('$contextUri#$index'));
  }

  @override
  Future<void> pause() => _command('pause');

  @override
  Future<void> resume() => _command('resume');

  @override
  Future<void> skipNext() => _command('skipNext');

  @override
  Future<void> skipPrevious() => _command('skipPrevious');

  @override
  Future<void> seekTo(int positionMs) => _command('seekTo', '$positionMs');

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
