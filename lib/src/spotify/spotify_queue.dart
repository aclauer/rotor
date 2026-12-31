import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

/// What Spotify plays now and what it plays next, at one moment.
class SpotifyUpNext {
  const SpotifyUpNext({this.current, this.entries = const <SpotifyTrack?>[]});

  /// The song or episode loaded, or null when nothing is, on any device.
  final ({String uri, String name})? current;

  /// What plays after it, in order: a skip forward goes to the first. An
  /// entry that can't be shown, such as a local file, is null, so every
  /// other one keeps its place.
  final List<SpotifyTrack?> entries;
}

/// The queue of whichever device plays the user's Spotify. The real
/// implementation is [SpotifyWebQueue]; tests use a fake.
///
/// Methods throw `SpotifyApiException`s and `SpotifyAuthException`s.
abstract interface class SpotifyQueue {
  Future<SpotifyUpNext> upNext();

  /// The Spotify URI of the playlist, album or other list that plays, or null
  /// when there's none, or when it plays shuffled or Spotify doesn't say.
  Future<String?> contextInOrder();

  /// Adds the song [uri] after the songs the user queued before it. Spotify
  /// has no way to put it ahead of those, or to take it off again.
  Future<void> add(String uri);
}

/// [SpotifyQueue] backed by the Web API.
///
/// Spotify sends at most [pageLength] entries, and no way to get more. When
/// fewer are left, it fills the list up by repeating them, without saying
/// so. Such a list is cut to what it repeats, and to nothing when that's
/// only the song playing.
class SpotifyWebQueue implements SpotifyQueue {
  const SpotifyWebQueue(this.api, {SpotifyWebApi? commands})
    : _commands = commands ?? api;

  final SpotifyWebApi api;

  /// Sends what changes the queue. It should fail rather than wait, so a song
  /// is never added long after the user asked for it.
  final SpotifyWebApi _commands;

  /// How many entries Spotify sends. Its docs don't say.
  static const int pageLength = 20;

  /// How many entries have to repeat before they count as filling, since a
  /// list can hold a song twice.
  static const int _minRepeats = 3;

  @override
  Future<SpotifyUpNext> upNext() async {
    // No Content means nothing is loaded anywhere.
    final Map<String, Object?>? body = await api.send(
      'GET',
      api.endpoint('me/player/queue'),
    );
    if (body == null) {
      return const SpotifyUpNext();
    }
    final Object? queue = body['queue'];
    if (queue is! List<Object?>) {
      throw const SpotifyUnexpectedResponse();
    }
    final ({String uri, String name})? current =
        switch (body['currently_playing']) {
          {'uri': final String uri, 'name': final String name} => (
            uri: uri,
            name: name,
          ),
          _ => null,
        };
    return SpotifyUpNext(
      current: current,
      entries: List<SpotifyTrack?>.unmodifiable(
        queue.take(_lengthOf(queue, current?.uri)).map(SpotifyTrack.tryParse),
      ),
    );
  }

  @override
  Future<void> add(String uri) async {
    try {
      await _commands.send(
        'POST',
        _commands.endpoint('me/player/queue', <String, String>{'uri': uri}),
      );
    } on SpotifyApiNotFound {
      throw const SpotifyNothingPlaying();
    } on SpotifyApiForbidden catch (error) {
      if (error.reason == SpotifyWebDevices.premiumRequiredReason ||
          (error.detail?.toLowerCase().contains('premium') ?? false)) {
        throw const SpotifyPremiumRequired();
      }
      if (error.isMissingScope) {
        throw const SpotifyPermissionMissing();
      }
      throw const SpotifyDeviceRefused("This device doesn't take songs.");
    } on SpotifyApiUnreachable catch (error) {
      if (error.mayHaveArrived) {
        throw const SpotifyOutcomeUnknown(_unknown);
      }
      rethrow;
    } on SpotifyApiFailed catch (error) {
      if (error.statusCode >= 500) {
        throw const SpotifyOutcomeUnknown(_unknown);
      }
      rethrow;
    }
  }

  @override
  Future<String?> contextInOrder() async {
    final Map<String, Object?>? body = await api.send(
      'GET',
      api.endpoint('me/player'),
    );
    final Object? context = body?['context'];
    final Object? uri = context is Map<String, Object?> ? context['uri'] : null;
    // Spotify also sends `smart_shuffle`, which its docs don't mention.
    return body?['shuffle_state'] == false &&
            body?['smart_shuffle'] != true &&
            uri is String
        ? uri
        : null;
  }

  static const String _unknown =
      "Spotify didn't confirm it. Check Up Next before trying again.";

  /// How many of [queue]'s entries come before Spotify fills it up.
  static int _lengthOf(List<Object?> queue, String? current) {
    if (queue.length < pageLength) {
      return queue.length;
    }
    final List<Object?> uris = <Object?>[
      for (final Object? entry in queue)
        entry is Map<String, Object?> ? entry['uri'] : null,
    ];
    for (int length = 1; length <= uris.length - _minRepeats; length++) {
      bool repeats = true;
      for (int i = length; repeats && i < uris.length; i++) {
        repeats = uris[i] != null && uris[i] == uris[i - length];
      }
      if (repeats) {
        return length == 1 && uris.first == current ? 0 : length;
      }
    }
    return queue.length;
  }
}
