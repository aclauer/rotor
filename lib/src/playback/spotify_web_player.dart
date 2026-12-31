import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/settings/settings_store.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

/// The Spotify Connect device of this phone's Spotify app, as the Web API
/// last reported it, kept in the [SettingsStore] between launches.
class PhoneDeviceCache {
  PhoneDeviceCache(this._store);

  final SettingsStore _store;

  static const String idKey = 'spotify_phone_device_id';
  static const String nameKey = 'spotify_phone_device_name';

  /// Every key it saves under, for opening the store.
  static const Set<String> keys = <String>{idKey, nameKey};

  /// Changes each time the device is forgotten. A save that started before
  /// passes the old value and is skipped, so it can't outlive a login
  /// change.
  int get generation => _generation;
  int _generation = 0;

  /// The device's ID, or null if none is known.
  String? get id => _store.getString(idKey);

  /// The device's name, or null if none is known.
  String? get name => _store.getString(nameKey);

  /// Saves the device, unless it was forgotten since [generation]. A failed
  /// save is only logged: the device is looked up again next time.
  Future<void> remember(String id, String? name, {int? generation}) async {
    if (generation != null && generation != _generation) {
      return;
    }
    if (this.id == id && this.name == name) {
      return;
    }
    try {
      await _store.setString(idKey, id);
      await _store.setString(nameKey, name);
    } on Object catch (error) {
      debugPrint("Playback: couldn't save the phone's Spotify device: $error");
    }
  }

  /// Removes the saved device ID if it is still [id], keeping the name so
  /// the device can be looked up again. Skipped if the device was forgotten
  /// since [generation].
  Future<void> forgetId(String id, {int? generation}) async {
    if ((generation != null && generation != _generation) || this.id != id) {
      return;
    }
    try {
      await _store.setString(idKey, null);
    } on Object catch (error) {
      debugPrint(
        "Playback: couldn't forget the phone's Spotify device ID: $error",
      );
    }
  }

  /// Removes the saved device.
  Future<void> forget() async {
    _generation++;
    try {
      await _store.setString(idKey, null);
      await _store.setString(nameKey, null);
    } on Object catch (error) {
      debugPrint(
        "Playback: couldn't forget the phone's Spotify device: $error",
      );
    }
  }

  /// Forgets the device whenever [account]'s login changes, since a device
  /// ID belongs to one account.
  void forgetOnLoginChange(SpotifyAccount account) {
    int session = account.session;
    account.addListener(() {
      if (account.session != session) {
        session = account.session;
        unawaited(forget());
      }
    });
  }
}

/// Which way [SpotifyWebPlayer.play] reached the phone.
enum WebPlayPath {
  /// The saved device ID.
  cachedDevice,

  /// The saved device's name, found in `GET /me/player/devices`.
  lookedUpDevice,

  /// Spotify's active device, whichever it is, with no device ID.
  activeDevice,
}

/// Starts playback on this phone's Spotify app through the Web API player
/// endpoints, without switching apps.
///
/// Spotify reactivates an idle device that is sent a play command directly,
/// as long as its app is still running. The phone's device is learned only
/// from [rememberActiveDevice], after something played on the phone through
/// the Spotify app. When Spotify doesn't find it, `GET /me/player/devices`
/// finds the phone again by its saved name; a phone with another name is
/// never used. The ID is forgotten only when Spotify said the device is
/// what it didn't find.
///
/// A server error (5xx) that is still there after the [SpotifyWebApi]'s
/// retry means the phone can't be reached now, so the attempt ends at once
/// and the saved device is kept.
///
/// Contexts the player endpoints don't take by URI, such as the liked
/// songs collection, play as a list of tracks instead
/// ([PlayInContext.queueUris]), as does a list with no URI at all
/// ([PlayTrackList]).
///
/// With `onActiveDevice`, it plays on Spotify's active device instead,
/// whichever it is, such as a speaker the phone casts to, without a
/// device ID, a saved phone or a lookup, within [activeDeviceTimeout].
///
/// The endpoints need Premium. An attempt sends no request once [timeout]
/// has passed or the caller no longer wants it, including the API's retries,
/// and any failure answers null, so the caller can fall back to the Spotify
/// app. A request already sent may still reach Spotify.
class SpotifyWebPlayer {
  SpotifyWebPlayer({
    required this._api,
    required this._devices,
    this.timeout = const Duration(seconds: 2),
    this.rememberDelay = const Duration(seconds: 2),
  });

  final SpotifyWebApi _api;
  final PhoneDeviceCache _devices;

  /// How long a whole attempt may take, all requests included.
  final Duration timeout;

  /// How long an attempt on the active device may take. It's shorter than
  /// [timeout]: it's made while the Spotify app is connected, which plays
  /// the selection another way if this fails.
  static const Duration activeDeviceTimeout = Duration(seconds: 1);

  /// How long [rememberActiveDevice] waits before reading the player, so
  /// the Web API reports the new playback.
  final Duration rememberDelay;

  /// Counts selections, so a step still to come for an older one isn't sent
  /// once a newer one was made.
  int _selections = 0;

  /// The Spotify Connect device type of a phone.
  static const String smartphone = 'Smartphone';

  /// Plays [request] on the phone, or with [onActiveDevice] on Spotify's
  /// active device, and answers how it reached it, or null if it didn't
  /// play.
  ///
  /// For a selection in a context or a list of tracks, it asks for shuffle
  /// off first, so the selected track plays on in order. A refused shuffle
  /// doesn't stop the play. It is asked once more after the play has
  /// succeeded, on its own: that never changes the answer, isn't bound by
  /// the time limit, and isn't sent after a newer selection or a login
  /// change. On the active device, the answer waits for it, so a command
  /// after this one can't be undone by it.
  ///
  /// [isWanted], if given, is asked before each request: once it answers
  /// false, such as when a newer selection replaced [request], the attempt
  /// sends nothing more and answers null.
  Future<WebPlayPath?> play(
    PlayRequest request, {
    bool Function()? isWanted,
    bool onActiveDevice = false,
  }) async {
    final int selection = ++_selections;
    final int generation = _devices.generation;
    final Duration limit = onActiveDevice ? activeDeviceTimeout : timeout;
    final _Attempt attempt = _Attempt(
      limit,
      generation,
      isWanted: isWanted ?? () => true,
    );
    try {
      final WebPlayPath? path =
          await (onActiveDevice
                  ? _playOnActiveDevice(request, attempt)
                  : _play(request, attempt))
              .timeout(limit);
      if (path != null && attempt.retriesShuffle) {
        final String? device = attempt.shuffleRetryDevice;
        if (onActiveDevice) {
          await _retryShuffleOff(device, selection, generation);
        } else {
          // After the current event, so a newer selection made meanwhile
          // stops it.
          Timer.run(
            () => unawaited(_retryShuffleOff(device, selection, generation)),
          );
        }
      }
      return path;
    } on TimeoutException {
      debugPrint('Playback: the Web API took too long');
    } on _Abandoned {
      debugPrint('Playback: the Web API attempt ended early');
    } on _ServerError {
      debugPrint('Playback: the Web API answered a server error');
    } on Object catch (error) {
      debugPrint('Playback: the Web API failed: ${error.runtimeType}');
    } finally {
      attempt.abandoned = true;
    }
    return null;
  }

  /// Marks a newer selection, made elsewhere, so steps still to come for
  /// older ones aren't sent.
  void supersede() => _selections++;

  Future<void> _retryShuffleOff(
    String? deviceId,
    int selection,
    int generation,
  ) async {
    try {
      await _api.send(
        'PUT',
        _shuffleOffUrl(deviceId),
        beforeSend: () {
          if (_selections != selection || _devices.generation != generation) {
            throw const _Abandoned();
          }
        },
      );
    } on Object catch (error) {
      debugPrint(
        "Playback: the Web API didn't turn shuffle off: ${error.runtimeType}",
      );
    }
  }

  /// The shuffle-off request for [deviceId], or for the active device
  /// without one.
  Uri _shuffleOffUrl(String? deviceId) => _api.endpoint(
    'me/player/shuffle',
    <String, String>{'state': 'false', 'device_id': ?deviceId},
  );

  /// Whether music plays on the saved phone now, by one `GET /me/player`.
  /// Without a saved phone, Rotor can't tell this phone from another, so it
  /// asks nothing and answers false. Never fails: false too when Spotify
  /// doesn't say in time, or the login changed meanwhile.
  Future<bool> phoneIsPlaying() async {
    final String? phone = _devices.name;
    final int generation = _devices.generation;
    if (phone == null) {
      return false;
    }
    try {
      final Map<String, Object?>? player = await _api
          .send('GET', _api.endpoint('me/player'))
          .timeout(timeout);
      final Object? device = player?['device'];
      return generation == _devices.generation &&
          player?['is_playing'] == true &&
          device is Map<String, Object?> &&
          device['type'] == smartphone &&
          device['name'] == phone;
    } on Object catch (error) {
      debugPrint("Playback: couldn't ask what plays: ${error.runtimeType}");
      return false;
    }
  }

  /// Reads `GET /me/player` after [rememberDelay], and saves its device if
  /// it is an active phone playing [played]. Never fails.
  Future<void> rememberActiveDevice(PlayRequest played) async {
    final int generation = _devices.generation;
    try {
      await Future<void>.delayed(rememberDelay);
      final Map<String, Object?>? player = await _api
          .send('GET', _api.endpoint('me/player'))
          .timeout(timeout);
      if (player == null || !_isPlaying(player, played)) {
        return;
      }
      final Object? device = player['device'];
      if (device is Map<String, Object?> &&
          device['type'] == smartphone &&
          device['is_active'] == true &&
          device['id'] is String) {
        final Object? name = device['name'];
        await _devices.remember(
          device['id']! as String,
          name is String ? name : null,
          generation: generation,
        );
      }
    } on Object catch (error) {
      debugPrint(
        "Playback: couldn't read the active device: ${error.runtimeType}",
      );
    }
  }

  /// Whether the player state [player] from `GET /me/player` plays
  /// [request].
  static bool _isPlaying(Map<String, Object?> player, PlayRequest request) {
    final Object? item = player['item'];
    final Object? context = player['context'];
    final Object? itemUri = item is Map<String, Object?> ? item['uri'] : null;
    final Object? itemName = item is Map<String, Object?> ? item['name'] : null;
    final Object? contextUri = context is Map<String, Object?>
        ? context['uri']
        : null;
    return switch (request) {
      PlayTrack(:final String uri) => itemUri == uri,
      PlayTrackList(:final String trackUri) => itemUri == trackUri,
      PlayContext(:final String uri) => contextUri == uri,
      PlayInContext() =>
        itemUri == request.trackUri ||
            (request.trackName != null && itemName == request.trackName),
      PlayShuffled() =>
        contextUri == request.contextUri ||
            contextUri == request.alternativeContextUri,
    };
  }

  Future<WebPlayPath?> _play(PlayRequest request, _Attempt attempt) async {
    // Shuffling needs shuffle on and its own fallbacks, which only the App
    // Remote path does.
    if (request is PlayShuffled) {
      return null;
    }
    final String? cached = _devices.id;
    final String? name = _devices.name;
    if (cached != null) {
      try {
        await _playOn(cached, request, attempt);
        return WebPlayPath.cachedDevice;
      } on _StaleDevice catch (stale) {
        if (stale.aboutDevice) {
          await _devices.forgetId(cached, generation: attempt.generation);
        }
      }
    }
    if (name == null) {
      debugPrint('Playback: no saved phone for the Web API');
      return null;
    }
    final String? found = await _lookUpPhone(name, attempt);
    if (found == null || found == cached) {
      debugPrint('Playback: the saved phone is not in the Web API devices');
      return null;
    }
    await _playOn(found, request, attempt);
    return WebPlayPath.lookedUpDevice;
  }

  /// Plays [request] on Spotify's active device, or answers null when
  /// there is none.
  Future<WebPlayPath?> _playOnActiveDevice(
    PlayRequest request,
    _Attempt attempt,
  ) async {
    if (request is PlayShuffled) {
      return null;
    }
    try {
      await _playOn(null, request, attempt);
      return WebPlayPath.activeDevice;
    } on _StaleDevice {
      debugPrint('Playback: the Web API found no active device');
      return null;
    }
  }

  /// Plays [request] on [deviceId], or on the active device without one.
  /// Throws [_StaleDevice] when the device isn't found, and the
  /// [SpotifyApiException] of any other refusal.
  Future<void> _playOn(
    String? deviceId,
    PlayRequest request,
    _Attempt attempt,
  ) async {
    final Uri url = _api.endpoint('me/player/play', <String, String>{
      'device_id': ?deviceId,
    });
    switch (request) {
      case PlayTrack(:final String uri):
        await _put(url, <String, Object>{
          'uris': <String>[uri],
          ...?_resumeBody(request),
        }, attempt);
      case PlayTrackList(:final List<String> uris, :final int index):
        final bool shuffleOff = await _shuffleOff(deviceId, attempt);
        await _put(url, <String, Object>{
          'uris': uris,
          'offset': <String, Object>{'position': index},
        }, attempt);
        attempt.retryShuffleOn(deviceId, needed: !shuffleOff);
      case PlayContext(:final String uri):
        await _put(url, <String, Object>{'context_uri': uri}, attempt);
      case PlayInContext():
        final bool shuffleOff = await _shuffleOff(deviceId, attempt);
        if (isQueueOnly(request.contextUri)) {
          await _put(
            url,
            request.queueUris.isEmpty
                ? <String, Object>{
                    'uris': <String>[request.trackUri],
                    ...?_resumeBody(request),
                  }
                : <String, Object>{
                    'uris': request.queueUris,
                    'offset': <String, Object>{'position': request.queueIndex},
                    ...?_resumeBody(request),
                  },
            attempt,
          );
        } else {
          await _playInContext(url, request, attempt);
        }
        attempt.retryShuffleOn(deviceId, needed: !shuffleOff);
      case PlayShuffled():
        throw StateError('Shuffling never goes through the Web API');
    }
  }

  /// The start position for an episode's resume point, if [request] has
  /// one.
  static Map<String, Object>? _resumeBody(PlayRequest request) {
    final Duration? resumeAt = request.resumeAt;
    return resumeAt == null
        ? null
        : <String, Object>{'position_ms': resumeAt.inMilliseconds};
  }

  /// Whether [contextUri] names a collection, such as the liked songs, that
  /// the player endpoints don't take as a `context_uri`: they only take
  /// albums, artists, playlists and shows.
  static bool isQueueOnly(String contextUri) =>
      contextUri.endsWith(':collection') ||
      contextUri.startsWith('spotify:collection:');

  /// Asks for shuffle off on [deviceId], and answers whether Spotify did.
  /// An idle device may refuse it, so a refusal is only logged.
  Future<bool> _shuffleOff(String? deviceId, _Attempt attempt) async {
    try {
      await _send('PUT', _shuffleOffUrl(deviceId), attempt);
      return true;
    } on SpotifyApiException catch (error) {
      debugPrint(
        "Playback: the Web API didn't turn shuffle off: "
        '${error.runtimeType}',
      );
      return false;
    }
  }

  /// Plays the context from the selected track, trying each context URI
  /// and each way of giving the start, then the track on its own. A
  /// context refused with a 400 or a 404 that isn't about the device moves
  /// on to the next try.
  ///
  /// Albums and playlists start at the track's URI, which is exact, unless
  /// the track is in the list more than once. Other contexts start at its
  /// position, as does an album or playlist that refuses the URI.
  Future<void> _playInContext(
    Uri url,
    PlayInContext request,
    _Attempt attempt,
  ) async {
    for (final String contextUri in <String>[
      request.contextUri,
      ?request.alternativeContextUri,
    ]) {
      final bool startsAtUri =
          !request.trackRepeats &&
          (contextUri.startsWith('spotify:album:') ||
              contextUri.startsWith('spotify:playlist:'));
      for (final Map<String, Object> offset in <Map<String, Object>>[
        if (startsAtUri) <String, Object>{'uri': request.trackUri},
        <String, Object>{'position': request.index},
      ]) {
        try {
          await _put(
            url,
            <String, Object>{
              'context_uri': contextUri,
              'offset': offset,
              ...?_resumeBody(request),
            },
            attempt,
            contextMayBeRefused: true,
          );
          return;
        } on SpotifyApiFailed catch (error) {
          if (error.statusCode != 400) {
            rethrow;
          }
        } on _ContextNotFound {
          // Try the next way.
        }
        if (kDebugMode) {
          debugPrint(
            'Playback: the Web API refused $contextUri with offset $offset',
          );
        }
      }
    }
    await _put(url, <String, Object>{
      'uris': <String>[request.trackUri],
      ...?_resumeBody(request),
    }, attempt);
  }

  /// A play request. A 404 throws [_StaleDevice], saying whether it was
  /// about the device, except that with
  /// [contextMayBeRefused], one that isn't about the device throws
  /// [_ContextNotFound], so other ways to start can be tried first. Whether
  /// it's about the device comes from Spotify's reason code, or from its
  /// message when the code is missing or unspecific. A server error throws
  /// [_ServerError].
  Future<void> _put(
    Uri url,
    Map<String, Object> body,
    _Attempt attempt, {
    bool contextMayBeRefused = false,
  }) async {
    try {
      await _send('PUT', url, attempt, body: body);
    } on SpotifyApiNotFound catch (error) {
      final String? reason = error.reason;
      final bool aboutDevice = reason != null && reason != 'UNKNOWN'
          ? reason.contains('DEVICE')
          : error.detail?.toLowerCase().contains('device') ?? false;
      if (contextMayBeRefused && !aboutDevice) {
        throw const _ContextNotFound();
      }
      throw _StaleDevice(aboutDevice: aboutDevice);
    } on SpotifyApiFailed catch (error) {
      // Spotify answers a server error for a device that is asleep or
      // can't be reached, and the API already retried it: a lookup or
      // another way to start wouldn't get further.
      if (error.statusCode >= 500) {
        throw const _ServerError();
      }
      rethrow;
    }
  }

  /// Sends a request, checking before each send, retries included, that
  /// [attempt] isn't over.
  Future<Map<String, Object?>?> _send(
    String method,
    Uri url,
    _Attempt attempt, {
    Object? body,
  }) {
    attempt.check();
    return _api.send(method, url, body: body, beforeSend: attempt.check);
  }

  /// The ID of the phone named [name] in `GET /me/player/devices`, which
  /// it also saves, or null if exactly one such phone isn't there.
  Future<String?> _lookUpPhone(String name, _Attempt attempt) async {
    final Map<String, Object?>? answer = await _send(
      'GET',
      _api.endpoint('me/player/devices'),
      attempt,
    );
    final Object? list = answer?['devices'];
    if (list is! List<Object?>) {
      return null;
    }
    final List<String> ids = <String>[
      for (final Object? device in list)
        if (device is Map<String, Object?> &&
            device['type'] == smartphone &&
            device['name'] == name &&
            device['id'] is String &&
            device['is_restricted'] != true)
          device['id']! as String,
    ];
    if (ids.length != 1) {
      return null;
    }
    attempt.check();
    await _devices.remember(ids.single, name, generation: attempt.generation);
    return ids.single;
  }
}

/// One [SpotifyWebPlayer.play]: it sends nothing more once its time is up
/// or it is [abandoned], so a late request can't replace what the fallback
/// plays.
class _Attempt {
  _Attempt(this.limit, this.generation, {required this.isWanted});

  final Duration limit;

  /// Whether the caller still wants it.
  final bool Function() isWanted;

  /// The [PhoneDeviceCache.generation] when it started.
  final int generation;
  // Timed by [clock], so fake time controls it.
  final Stopwatch _watch = clock.stopwatch()..start();
  bool abandoned = false;

  /// Whether to ask for shuffle off again once the play has succeeded, as
  /// Spotify refused it before the play.
  bool retriesShuffle = false;

  /// The device to ask it of, or null for the active device.
  String? shuffleRetryDevice;

  /// Asks for shuffle off again on [deviceId] after the play, if [needed].
  void retryShuffleOn(String? deviceId, {required bool needed}) {
    retriesShuffle = needed;
    shuffleRetryDevice = needed ? deviceId : null;
  }

  /// Whether the attempt isn't over.
  bool get isLive {
    if (abandoned || _watch.elapsed >= limit || !isWanted()) {
      abandoned = true;
    }
    return !abandoned;
  }

  /// Throws [_Abandoned] if the attempt is over.
  void check() {
    if (!isLive) {
      throw const _Abandoned();
    }
  }
}

class _Abandoned implements Exception {
  const _Abandoned();
}

/// Spotify answered a server error for a play request.
class _ServerError implements Exception {
  const _ServerError();
}

/// Spotify didn't find the device, or what a play request asked for.
class _StaleDevice implements Exception {
  const _StaleDevice({required this.aboutDevice});

  /// Whether Spotify said it didn't find the device.
  final bool aboutDevice;
}

/// Spotify didn't find what a play request asked for.
class _ContextNotFound implements Exception {
  const _ContextNotFound();
}
