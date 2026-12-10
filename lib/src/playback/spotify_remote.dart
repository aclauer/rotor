import 'dart:async';

import 'package:flutter/services.dart';

import 'package:rotor/src/playback/playback.dart';

/// The Spotify App Remote SDK, one call per SDK command, with no logic of
/// its own. `SpotifyPlayback` builds on it.
///
/// The real one is [MethodChannelSpotifyRemote]; tests use a fake. Every
/// method throws a [SpotifyRemoteException] on failure.
abstract interface class SpotifyRemote {
  /// Player states and disconnects, as Spotify reports them.
  Stream<SpotifyRemoteEvent> get events;

  /// Whether the Spotify app is installed.
  Future<bool> isSpotifyInstalled();

  /// Connects with [accessToken]. Only reaches a Spotify app that is
  /// running. Completes once connected.
  Future<void> connect({
    required String clientId,
    required Uri redirectUri,
    required String accessToken,
  });

  /// Switches to the Spotify app, which starts [playUri] (or what it last
  /// played, for an empty URI) and returns to Rotor at [redirectUri] with a
  /// token. Completes once connected with it, with whether it switched:
  /// false when the bridge turned out to be connected already.
  Future<bool> authorize({
    required String clientId,
    required Uri redirectUri,
    required String playUri,
  });

  /// Stops waiting for [authorize]'s return, which then fails as
  /// [SpotifyRemoteError.cancelled]. Does nothing when nothing waits.
  Future<void> cancelAuthorization();

  /// Ends the connection, if any.
  Future<void> disconnect();

  /// Plays a track, episode, playlist or album URI.
  Future<void> play(String uri);

  /// Plays [contextUri] from the track at [index].
  Future<void> playInContext(String contextUri, int index);

  /// Turns Spotify's shuffle on or off.
  Future<void> setShuffle(bool enabled);

  Future<void> pause();
  Future<void> resume();
  Future<void> skipNext();
  Future<void> skipPrevious();

  /// Moves playback in the current track to [positionMs] milliseconds.
  Future<void> seekTo(int positionMs);

  /// Sets how fast podcast episodes play, such as 1.5 for 1.5×, to the
  /// speed Spotify offers that is closest to [speed]. Spotify keeps it for
  /// later episodes too, and songs aren't affected.
  Future<void> setPodcastPlaybackSpeed(double speed);

  /// The image Spotify identifies as [imageId], about [size] pixels square,
  /// as encoded image bytes (JPEG from the iOS bridge).
  Future<Uint8List> fetchImage(String imageId, int size);

  /// The player state now, or null if Spotify sent none.
  Future<PlayerState?> playerState();

  /// Whether the account can choose what to play (Premium).
  Future<bool> canPlayOnDemand();
}

/// Something the Spotify app reported.
sealed class SpotifyRemoteEvent {
  const SpotifyRemoteEvent();
}

/// Spotify's player changed.
final class SpotifyPlayerStateEvent extends SpotifyRemoteEvent {
  const SpotifyPlayerStateEvent(this.state);

  final PlayerState state;
}

/// The connection to Spotify ended.
final class SpotifyDisconnectedEvent extends SpotifyRemoteEvent {
  const SpotifyDisconnectedEvent([this.message]);

  final String? message;
}

/// Why a [SpotifyRemote] call failed.
enum SpotifyRemoteError {
  /// The Spotify app isn't installed, or couldn't be opened.
  notInstalled,

  /// There is no Spotify bridge on this platform.
  unavailable,

  /// The connection attempt failed, such as with Spotify not running.
  connectionFailed,

  /// The connection ended during the call.
  connectionLost,

  /// The call needs a connection and there is none.
  notConnected,

  /// The user declined in Spotify, or Rotor stopped waiting.
  cancelled,

  /// Spotify returned to Rotor with an error instead of a token.
  authorizationFailed,

  /// Spotify has no content item for the context URI.
  contextFailed,

  /// Spotify refused the command.
  requestFailed,

  /// Anything else.
  unknown;

  static SpotifyRemoteError fromCode(String code) {
    for (final SpotifyRemoteError error in values) {
      if (error.name == code) {
        return error;
      }
    }
    return unknown;
  }
}

/// A [SpotifyRemote] call failed.
class SpotifyRemoteException implements Exception {
  const SpotifyRemoteException(this.error, [this.message]);

  final SpotifyRemoteError error;

  /// The SDK's description, for logs.
  final String? message;

  @override
  String toString() => 'SpotifyRemoteException(${error.name}: $message)';
}

/// [SpotifyRemote] on the platform channels of Rotor's Swift bridge
/// (`ios/Runner/SpotifyRemoteBridge.swift`).
///
/// Where there is no bridge (Android, and tests), every call fails
/// with [SpotifyRemoteError.unavailable], so no platform check is needed.
class MethodChannelSpotifyRemote implements SpotifyRemote {
  MethodChannelSpotifyRemote({
    this.methods = const MethodChannel(channelName),
    this.eventChannel = const EventChannel('$channelName/events'),
  });

  static const String channelName = 'rotor/spotify_remote';

  final MethodChannel methods;
  final EventChannel eventChannel;

  late final Stream<SpotifyRemoteEvent> _events = eventChannel
      .receiveBroadcastStream()
      // A bridge error on the event channel ends nothing: drop it.
      .handleError((Object error) {})
      .map(_event)
      .where((SpotifyRemoteEvent? event) => event != null)
      .cast<SpotifyRemoteEvent>();

  @override
  Stream<SpotifyRemoteEvent> get events => _events;

  static SpotifyRemoteEvent? _event(Object? message) {
    if (message is! Map<Object?, Object?>) {
      return null;
    }
    return switch (message['event']) {
      'playerState' => switch (PlayerState.tryParse(message['state'])) {
        final PlayerState state => SpotifyPlayerStateEvent(state),
        null => null,
      },
      'disconnected' => SpotifyDisconnectedEvent(
        message['message'] is String ? message['message']! as String : null,
      ),
      _ => null,
    };
  }

  Future<T?> _call<T>(String method, [Map<String, Object?>? arguments]) async {
    try {
      return await methods.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error) {
      throw SpotifyRemoteException(
        SpotifyRemoteError.fromCode(error.code),
        error.message,
      );
    } on MissingPluginException {
      throw const SpotifyRemoteException(SpotifyRemoteError.unavailable);
    }
  }

  @override
  Future<bool> isSpotifyInstalled() async =>
      await _call<bool>('isSpotifyInstalled') ?? false;

  @override
  Future<void> connect({
    required String clientId,
    required Uri redirectUri,
    required String accessToken,
  }) => _call<void>('connect', <String, Object?>{
    'clientId': clientId,
    'redirectUri': redirectUri.toString(),
    'accessToken': accessToken,
  });

  @override
  Future<bool> authorize({
    required String clientId,
    required Uri redirectUri,
    required String playUri,
  }) async =>
      await _call<bool>('authorize', <String, Object?>{
        'clientId': clientId,
        'redirectUri': redirectUri.toString(),
        'playUri': playUri,
      }) ??
      true;

  @override
  Future<void> cancelAuthorization() => _call<void>('cancelAuthorization');

  @override
  Future<void> disconnect() => _call<void>('disconnect');

  @override
  Future<void> play(String uri) =>
      _call<void>('play', <String, Object?>{'uri': uri});

  @override
  Future<void> playInContext(String contextUri, int index) => _call<void>(
    'playInContext',
    <String, Object?>{'contextUri': contextUri, 'index': index},
  );

  @override
  Future<void> setShuffle(bool enabled) =>
      _call<void>('setShuffle', <String, Object?>{'enabled': enabled});

  @override
  Future<void> pause() => _call<void>('pause');

  @override
  Future<void> resume() => _call<void>('resume');

  @override
  Future<void> skipNext() => _call<void>('skipNext');

  @override
  Future<void> skipPrevious() => _call<void>('skipPrevious');

  @override
  Future<void> seekTo(int positionMs) =>
      _call<void>('seekTo', <String, Object?>{'positionMs': positionMs});

  @override
  Future<void> setPodcastPlaybackSpeed(double speed) =>
      _call<void>('setPodcastPlaybackSpeed', <String, Object?>{'speed': speed});

  @override
  Future<Uint8List> fetchImage(String imageId, int size) async {
    final Uint8List? bytes = await _call<Uint8List>(
      'fetchImage',
      <String, Object?>{'imageId': imageId, 'size': size},
    );
    if (bytes == null || bytes.isEmpty) {
      throw const SpotifyRemoteException(
        SpotifyRemoteError.requestFailed,
        'Spotify sent no image.',
      );
    }
    return bytes;
  }

  @override
  Future<PlayerState?> playerState() async =>
      PlayerState.tryParse(await _call<Object?>('getPlayerState'));

  @override
  Future<bool> canPlayOnDemand() async =>
      await _call<bool>('canPlayOnDemand') ?? true;
}
