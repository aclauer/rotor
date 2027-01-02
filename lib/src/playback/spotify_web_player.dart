import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/settings/settings_store.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';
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

  /// The device ID the caller gave.
  givenDevice,
}

/// Why [SpotifyWebPlayer.play] didn't play.
enum WebPlayFailure {
  /// Spotify doesn't know the device, or didn't find the saved phone.
  deviceNotFound,

  /// The account needs Premium.
  premium,

  /// There is no login, or it lacks a permission.
  login,

  /// Spotify can't play this.
  refused,

  /// Spotify is limiting Rotor's requests.
  rateLimited,

  /// Spotify answered a server error, as it does for a device that can't be
  /// reached.
  serverError,

  /// Spotify couldn't be reached.
  unreachable,

  /// It took too long. The play may have worked all the same.
  timedOut,

  /// The caller no longer wanted it.
  replaced,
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
/// device ID, a saved phone or a lookup, within [activeDeviceTimeout]. With
/// `deviceId`, it plays on that device only, whatever its type, and leaves
/// the saved phone alone.
///
/// **Shuffling** ([PlayShuffled]) asks for shuffle on and waits for the
/// answer before the play: played first, a context starts at its first
/// track. Spotify doesn't guarantee the order of player commands, so the
/// play may still come first. When Spotify refuses shuffle or the context,
/// random tracks ([PlayShuffled.queue]) play instead, already mixed, with
/// shuffle off, so their order doesn't depend on Spotify. After a shuffled
/// context plays, shuffle stays on. After an attempt that asked for shuffle
/// on and played nothing, the caller decides with [undoShuffle] or
/// [keepShuffle], since what it plays next may need shuffle.
///
/// When Spotify doesn't answer the play of a shuffle, it may still have
/// taken it. The attempt then reads the player once, for at most
/// [checkTimeout], and counts as played if the player just started it, so
/// the fallback doesn't start another random track.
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
    this.triesCollections = false,
  });

  final SpotifyWebApi _api;
  final PhoneDeviceCache _devices;

  /// How long a whole attempt may take, all requests included.
  final Duration timeout;

  /// Whether a track in a collection, such as a liked song, is first played
  /// from the collection itself, so all of it follows. Spotify doesn't
  /// document whether the player endpoints take a collection. After
  /// [maxCollectionFailures] in a row, only the tracks listed around the
  /// chosen one play ([PlayInContext.queueUris]).
  final bool triesCollections;
  static const int maxCollectionFailures = 2;
  int _collectionFailures = 0;

  /// Notes whether a collection Spotify took plays the track asked for.
  void collectionPlayed(bool worked) {
    if (worked) {
      _collectionFailures = 0;
      debugPrint('Playback: the whole collection plays');
      return;
    }
    _collectionFailures++;
    debugPrint(
      "Playback: the collection didn't play what was asked for "
      '($_collectionFailures of $maxCollectionFailures)',
    );
  }

  /// How long an attempt on the active device may take. It's shorter than
  /// [timeout]: it's made while the Spotify app is connected, which plays
  /// the selection another way if this fails.
  static const Duration activeDeviceTimeout = Duration(seconds: 1);

  /// How long an attempt whose play wasn't answered may look at the player.
  static const Duration checkTimeout = Duration(milliseconds: 500);

  /// How long [undoShuffle] may take.
  static const Duration undoTimeout = Duration(seconds: 1);

  /// How long [rememberActiveDevice] waits before reading the player, so
  /// the Web API reports the new playback.
  final Duration rememberDelay;

  /// Counts selections, so a step still to come for an older one isn't sent
  /// once a newer one was made.
  int _selections = 0;

  /// The Spotify Connect device type of a phone.
  static const String smartphone = 'Smartphone';

  /// Plays [request] on the phone, with [onActiveDevice] on Spotify's
  /// active device, or on the device [deviceId], and answers how it reached
  /// it, or null if it didn't play.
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
  ///
  /// [onFailure] is told why before it answers null, and [onCollection] that
  /// Spotify took a whole collection, which may not mean that it plays: see
  /// [collectionPlayed]. With [listedOnly], it isn't tried.
  ///
  /// After a [PlayShuffled] that answers null, call [undoShuffle], or
  /// [keepShuffle] once something else turned shuffle on.
  Future<WebPlayPath?> play(
    PlayRequest request, {
    bool Function()? isWanted,
    bool onActiveDevice = false,
    String? deviceId,
    void Function(WebPlayFailure failure)? onFailure,
    void Function()? onCollection,
    bool listedOnly = false,
  }) async {
    assert(
      !onActiveDevice || deviceId == null,
      'A selection plays on the active device or on a given one, not both.',
    );
    final int selection = ++_selections;
    final bool Function() isStillWanted = isWanted ?? () => true;
    final int generation = _devices.generation;
    final Duration limit = onActiveDevice ? activeDeviceTimeout : timeout;
    final _Attempt attempt = _Attempt(
      limit,
      generation,
      isWanted: isStillWanted,
      listedOnly: listedOnly,
    );
    try {
      final WebPlayPath? path =
          await (onActiveDevice
                  ? _playOnly(null, request, attempt)
                  : deviceId != null
                  ? _playOnly(deviceId, request, attempt)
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
      if (path != null) {
        if (attempt.playedCollection) {
          onCollection?.call();
        }
        return _played(request, path);
      }
    } on TimeoutException {
      attempt.failure = WebPlayFailure.timedOut;
      debugPrint('Playback: the Web API took too long');
    } on _Abandoned {
      attempt.failure = isStillWanted()
          ? WebPlayFailure.timedOut
          : WebPlayFailure.replaced;
      debugPrint('Playback: the Web API attempt ended early');
    } on _ServerError {
      attempt.failure = WebPlayFailure.serverError;
      debugPrint('Playback: the Web API answered a server error');
    } on _NothingToShuffle {
      attempt.failure = WebPlayFailure.refused;
      debugPrint("Playback: the Web API can't shuffle this");
    } on Object catch (error) {
      attempt.failure = failureOf(error);
      debugPrint('Playback: the Web API failed: ${error.runtimeType}');
    } finally {
      attempt.abandoned = true;
    }
    if (request is PlayShuffled && attempt.playUnanswered && isStillWanted()) {
      final WebPlayPath? path = attempt.path;
      if (path != null && await _justStarted(request, attempt)) {
        debugPrint('Playback: shuffle: the player started it unanswered');
        return _played(request, path);
      }
    }
    if (attempt.mayHaveShuffled) {
      _shuffleToUndo = (deviceId: attempt.shuffledDevice, login: generation);
    }
    onFailure?.call(attempt.failure);
    return null;
  }

  /// Plays [request] on [deviceId], or throws why it doesn't play.
  Future<void> playOrThrow(
    PlayRequest request,
    String deviceId, {
    bool Function()? isWanted,
  }) async {
    WebPlayFailure? failure;
    if (await play(
          request,
          deviceId: deviceId,
          isWanted: isWanted,
          onFailure: (WebPlayFailure value) => failure = value,
        ) !=
        null) {
      return;
    }
    if (request is PlayShuffled) {
      await undoShuffle();
    }
    throw errorOf(failure ?? WebPlayFailure.refused);
  }

  /// What the user is told about [failure].
  static PlaybackError errorOf(WebPlayFailure failure) => switch (failure) {
    WebPlayFailure.premium => const PremiumRequired(),
    WebPlayFailure.login => const LoginNeeded(),
    WebPlayFailure.rateLimited => const SpotifyBusy(),
    WebPlayFailure.refused || WebPlayFailure.replaced => const PlayRefused(),
    WebPlayFailure.deviceNotFound ||
    WebPlayFailure.serverError ||
    WebPlayFailure.unreachable ||
    WebPlayFailure.timedOut => const ConnectionFailed(),
  };

  /// What kind of failure [error], from the Web API or the login, is.
  static WebPlayFailure failureOf(Object error) => switch (error) {
    SpotifyApiForbidden(isMissingScope: true) ||
    SpotifyApiUnauthorized() ||
    SpotifyNotLoggedIn() ||
    SpotifySessionExpired() ||
    SpotifyConfigMissing() => WebPlayFailure.login,
    SpotifyPremiumRequired() => WebPlayFailure.premium,
    final SpotifyApiForbidden error when _isAboutAccount(error) =>
      WebPlayFailure.premium,
    SpotifyRateLimited() ||
    SpotifyQuotaExceeded() => WebPlayFailure.rateLimited,
    SpotifyApiUnreachable() ||
    SpotifyAuthFailed() => WebPlayFailure.unreachable,
    _ => WebPlayFailure.refused,
  };

  /// Notes that [request] plays, by [path]. A shuffle that plays takes over
  /// the shuffle an attempt before it left on, so nothing undoes it.
  WebPlayPath _played(PlayRequest request, WebPlayPath path) {
    if (request is PlayShuffled) {
      keepShuffle();
    }
    return path;
  }

  /// The shuffle an attempt that played nothing may have turned on.
  ({String? deviceId, int login})? _shuffleToUndo;

  /// Leaves shuffle on after an attempt that turned it on and played
  /// nothing, as what plays next shuffles too.
  void keepShuffle() => _shuffleToUndo = null;

  /// Turns shuffle off if an attempt since the last [undoShuffle] or
  /// [keepShuffle] may have turned it on and played nothing, so it isn't
  /// left on for what plays next. Takes [undoTimeout] at most, sends one
  /// request, and never fails.
  Future<void> undoShuffle() async {
    final ({String? deviceId, int login})? undo = _shuffleToUndo;
    _shuffleToUndo = null;
    if (undo == null) {
      return;
    }
    bool mayBeSent = true;
    try {
      await _api
          .send(
            'PUT',
            _shuffleUrl(undo.deviceId, on: false),
            beforeSend: () {
              if (!mayBeSent || _devices.generation != undo.login) {
                throw const _Abandoned();
              }
              mayBeSent = false;
            },
          )
          .timeout(undoTimeout);
    } on Object catch (error) {
      debugPrint(
        "Playback: the Web API didn't turn shuffle back off: "
        '${error.runtimeType}',
      );
    } finally {
      mayBeSent = false;
    }
  }

  /// Whether the player plays [request] on the device [attempt] sent it to,
  /// from no longer ago than that: the same tracks may have played before.
  Future<bool> _justStarted(PlayShuffled request, _Attempt attempt) async {
    bool mayBeSent = true;
    try {
      final Map<String, Object?>? player = await _api
          .send(
            'GET',
            _api.endpoint('me/player'),
            beforeSend: () {
              if (!mayBeSent) {
                throw const _Abandoned();
              }
            },
          )
          .timeout(checkTimeout);
      final Object? device = player?['device'];
      final Object? progress = player?['progress_ms'];
      final Object? item = player?['item'];
      final String? deviceId = attempt.playDevice;
      return player != null &&
          player['is_playing'] == true &&
          (deviceId == null ||
              (device is Map<String, Object?> && device['id'] == deviceId)) &&
          progress is int &&
          progress <= attempt.sincePlay.inMilliseconds &&
          (_isPlaying(player, request) ||
              (item is Map<String, Object?> &&
                  (request.queue?.uris.contains(item['uri']) ?? false)));
    } on Object catch (error) {
      debugPrint("Playback: couldn't check what plays: ${error.runtimeType}");
      return false;
    } finally {
      mayBeSent = false;
    }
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
        _shuffleUrl(deviceId, on: false),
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

  /// The request that turns shuffle [on] or off on [deviceId], or on the
  /// active device without one.
  Uri _shuffleUrl(String? deviceId, {required bool on}) => _api.endpoint(
    'me/player/shuffle',
    <String, String>{'state': '$on', 'device_id': ?deviceId},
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
    final String? cached = _devices.id;
    final String? name = _devices.name;
    if (cached != null) {
      attempt.path = WebPlayPath.cachedDevice;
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
    // A phone that is listed but didn't take shuffle may still play.
    if (found == null ||
        (found == cached && attempt.deviceWithoutShuffle != cached)) {
      debugPrint('Playback: the saved phone is not in the Web API devices');
      return null;
    }
    attempt.path = WebPlayPath.lookedUpDevice;
    await _playOn(found, request, attempt);
    return WebPlayPath.lookedUpDevice;
  }

  /// Plays [request] on [deviceId], or on Spotify's active device without
  /// one, with no other device to fall back on: answers null when it isn't
  /// found.
  Future<WebPlayPath?> _playOnly(
    String? deviceId,
    PlayRequest request,
    _Attempt attempt,
  ) async {
    final WebPlayPath path = deviceId == null
        ? WebPlayPath.activeDevice
        : WebPlayPath.givenDevice;
    attempt.path = path;
    try {
      await _playOn(deviceId, request, attempt);
      return path;
    } on _StaleDevice catch (stale) {
      if (!stale.aboutDevice) {
        attempt.failure = WebPlayFailure.refused;
      }
      debugPrint(
        !stale.aboutDevice
            ? "Playback: the Web API didn't find what to play"
            : deviceId == null
            ? 'Playback: the Web API found no active device'
            : "Playback: the Web API didn't find the given device",
      );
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
    attempt.playDevice = deviceId;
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
          ...?_resumeBody(request),
        }, attempt);
        attempt.retryShuffleOn(deviceId, needed: !shuffleOff);
      case PlayContext(:final String uri):
        final bool shuffleOff = await _shuffleOff(deviceId, attempt);
        await _put(url, <String, Object>{'context_uri': uri}, attempt);
        attempt.retryShuffleOn(deviceId, needed: !shuffleOff);
      case PlayInContext():
        final bool shuffleOff = await _shuffleOff(deviceId, attempt);
        final bool isCollection = isQueueOnly(request.contextUri);
        if (isCollection && await _playCollection(url, request, attempt)) {
          // All of it follows.
        } else if (isCollection) {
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
          debugPrint(
            'Playback: ${math.max(1, request.queueUris.length)} listed tracks '
            'play, not the whole collection',
          );
        } else {
          await _playInContext(url, request, attempt);
        }
        attempt.retryShuffleOn(deviceId, needed: !shuffleOff);
      case PlayShuffled():
        await _playShuffled(deviceId, url, request, attempt);
    }
  }

  /// Plays the collection of [request] from its track, if
  /// [triesCollections], and answers whether Spotify took it.
  Future<bool> _playCollection(
    Uri url,
    PlayInContext request,
    _Attempt attempt,
  ) async {
    if (!triesCollections ||
        attempt.listedOnly ||
        _collectionFailures >= maxCollectionFailures) {
      return false;
    }
    for (final String contextUri in <String>[
      request.contextUri,
      ?request.alternativeContextUri,
    ]) {
      String status;
      try {
        await _put(
          url,
          <String, Object>{
            'context_uri': contextUri,
            'offset': <String, Object>{'uri': request.trackUri},
            ...?_resumeBody(request),
          },
          attempt,
          contextMayBeRefused: true,
        );
        debugPrint('Playback: Spotify took the whole collection');
        attempt.playedCollection = true;
        return true;
      } on SpotifyApiForbidden catch (error) {
        if (_isAboutAccount(error)) {
          rethrow;
        }
        status = '403';
      } on SpotifyApiFailed catch (error) {
        if (error.statusCode != 400) {
          rethrow;
        }
        status = '400';
      } on _ContextNotFound {
        status = '404';
      }
      debugPrint('Playback: Spotify refused the collection ($status)');
    }
    _collectionFailures++;
    return false;
  }

  /// Asks for shuffle on, then plays the context. When Spotify refuses
  /// either, it plays random tracks of the context with shuffle off, or the
  /// context's other URI when there are none to draw.
  Future<void> _playShuffled(
    String? deviceId,
    Uri url,
    PlayShuffled request,
    _Attempt attempt,
  ) async {
    final ShuffleQueue? queue = request.queue;
    final bool shuffles =
        (deviceId == null || deviceId != attempt.deviceWithoutShuffle) &&
        await _shuffleOn(deviceId, attempt);
    if (shuffles) {
      for (final String contextUri in <String>[
        request.contextUri,
        // Drawing tracks needs what's left of the time.
        if (queue == null) ?request.alternativeContextUri,
      ]) {
        try {
          await _put(
            url,
            <String, Object>{'context_uri': contextUri},
            attempt,
            contextMayBeRefused: true,
          );
          debugPrint('Playback: shuffle: the context plays');
          return;
        } on SpotifyApiForbidden catch (error) {
          if (_isAboutAccount(error)) {
            rethrow;
          }
          debugPrint('Playback: shuffle: the context was refused (403)');
        } on SpotifyApiFailed catch (error) {
          if (error.statusCode != 400) {
            rethrow;
          }
          debugPrint('Playback: shuffle: the context was refused (400)');
        } on _ContextNotFound {
          debugPrint('Playback: shuffle: the context was refused (404)');
        }
      }
    }
    if (queue == null) {
      throw const _NothingToShuffle();
    }
    attempt.check();
    final (List<String> uris, bool shuffleOff) = await (
      queue.draw(isWanted: () => attempt.isLive),
      // A device that just refused shuffle is asked once it plays.
      shuffles ? _shuffleOff(deviceId, attempt) : Future<bool>.value(false),
    ).wait;
    if (shuffleOff) {
      attempt.mayHaveShuffled = false;
    }
    if (uris.isEmpty) {
      throw const _NothingToShuffle();
    }
    attempt.retryShuffleOn(deviceId, needed: !shuffleOff);
    await _put(url, <String, Object>{'uris': uris}, attempt);
    debugPrint('Playback: shuffle: ${uris.length} drawn tracks play');
  }

  /// Whether Spotify refused because of the account or the login, which no
  /// other way to play changes.
  static bool _isAboutAccount(SpotifyApiForbidden error) =>
      error.isMissingScope ||
      error.reason == SpotifyWebDevices.premiumRequiredReason ||
      (error.detail?.toLowerCase().contains('premium') ?? false);

  /// Asks for shuffle on on [deviceId], and answers whether Spotify agreed.
  /// An idle device may refuse it or answer a server error and still play,
  /// so both answer false. A device that isn't found throws [_StaleDevice].
  Future<bool> _shuffleOn(String? deviceId, _Attempt attempt) async {
    final bool shuffledBefore = attempt.mayHaveShuffled;
    final String? deviceBefore = attempt.shuffledDevice;
    try {
      await _send(
        'PUT',
        _shuffleUrl(deviceId, on: true),
        attempt,
        // Set before the answer, as a request without one may still work.
        onSend: () => attempt.shufflesOn(deviceId),
      );
      return true;
    } on SpotifyApiUnreachable {
      rethrow;
    } on SpotifyApiException catch (error) {
      debugPrint(
        'Playback: shuffle: refused '
        '(${error is SpotifyApiFailed ? error.statusCode : error.runtimeType})',
      );
      if (error is SpotifyApiFailed && error.statusCode >= 500) {
        // It may have worked all the same.
        return false;
      }
      attempt
        ..mayHaveShuffled = shuffledBefore
        ..shuffledDevice = deviceBefore;
      if (error is SpotifyApiForbidden && _isAboutAccount(error)) {
        rethrow;
      }
      if (error is SpotifyApiNotFound && _isAboutDevice(error)) {
        attempt.deviceWithoutShuffle = deviceId;
        throw const _StaleDevice(aboutDevice: true);
      }
      return false;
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
      await _send('PUT', _shuffleUrl(deviceId, on: false), attempt);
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
  /// position, as does an album or playlist that refuses the URI. A position
  /// that isn't certain is never sent, as it could start another track.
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
        if (request case PlayInContext(isIndexCertain: true, :final int index))
          <String, Object>{'position': index},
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
    final bool isListed = request.queueUris.isNotEmpty;
    await _put(url, <String, Object>{
      'uris': isListed ? request.queueUris : <String>[request.trackUri],
      if (isListed) 'offset': <String, Object>{'position': request.queueIndex},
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
      await _send(
        'PUT',
        url,
        attempt,
        body: <String, Object>{
          ...body,
          // Without a position, a given device may go on from where Spotify
          // has the same track, which counts on after an app that was closed
          // while it played.
          if (attempt.path == WebPlayPath.givenDevice &&
              !body.containsKey('position_ms'))
            'position_ms': 0,
        },
        onSend: attempt.playSent,
      );
      attempt.playUnanswered = false;
    } on SpotifyApiUnreachable {
      rethrow;
    } on SpotifyApiException catch (error) {
      attempt.playUnanswered = false;
      _throwRefusal(error, contextMayBeRefused: contextMayBeRefused);
    }
  }

  /// Throws what [_put] does for Spotify's answer [error].
  static Never _throwRefusal(
    SpotifyApiException error, {
    required bool contextMayBeRefused,
  }) {
    if (error is SpotifyApiNotFound) {
      final bool aboutDevice = _isAboutDevice(error);
      if (contextMayBeRefused && !aboutDevice) {
        throw const _ContextNotFound();
      }
      throw _StaleDevice(aboutDevice: aboutDevice);
    }
    // Spotify answers a server error for a device that is asleep or can't
    // be reached, and the API already retried it: a lookup or another way
    // to start wouldn't get further.
    if (error is SpotifyApiFailed && error.statusCode >= 500) {
      throw const _ServerError();
    }
    throw error;
  }

  /// Whether Spotify said the device is what it didn't find, by its reason
  /// code, or by its message when the code is missing or unspecific.
  static bool _isAboutDevice(SpotifyApiNotFound error) {
    final String? reason = error.reason;
    return reason != null && reason != 'UNKNOWN'
        ? reason.contains('DEVICE')
        : error.detail?.toLowerCase().contains('device') ?? false;
  }

  /// Sends a request, checking before each send, retries included, that
  /// [attempt] isn't over. [onSend] runs right before each send.
  Future<Map<String, Object?>?> _send(
    String method,
    Uri url,
    _Attempt attempt, {
    Object? body,
    void Function()? onSend,
  }) {
    attempt.check();
    return _api.send(
      method,
      url,
      body: body,
      beforeSend: () {
        attempt.check();
        onSend?.call();
      },
    );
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
  _Attempt(
    this.limit,
    this.generation, {
    required this.isWanted,
    this.listedOnly = false,
  });

  final Duration limit;

  /// Whether the caller still wants it.
  final bool Function() isWanted;

  /// The [PhoneDeviceCache.generation] when it started.
  final int generation;
  // Timed by [clock], so fake time controls it.
  final Stopwatch _watch = clock.stopwatch()..start();
  bool abandoned = false;

  /// Whether a collection plays only from the tracks listed for it.
  final bool listedOnly;

  /// Whether Spotify took a whole collection.
  bool playedCollection = false;

  /// Why it didn't play, unless it did.
  WebPlayFailure failure = WebPlayFailure.deviceNotFound;

  /// Whether to ask for shuffle off again once the play has succeeded, as
  /// Spotify refused it before the play.
  bool retriesShuffle = false;

  /// The device to ask it of, or null for the active device.
  String? shuffleRetryDevice;

  /// How it reaches the device it tries now.
  WebPlayPath? path;

  /// The device it plays on now, or null for the active device.
  String? playDevice;

  /// Whether a play was sent that Spotify hasn't answered.
  bool playUnanswered = false;
  Duration? _playAt;

  /// Notes that a play is sent now.
  void playSent() {
    playUnanswered = true;
    _playAt ??= _watch.elapsed;
  }

  /// The time since the first play was sent.
  Duration get sincePlay => _watch.elapsed - (_playAt ?? _watch.elapsed);

  /// A device Spotify didn't find when asked for shuffle on.
  String? deviceWithoutShuffle;

  /// Whether it asked for shuffle on and Spotify didn't refuse it.
  bool mayHaveShuffled = false;

  /// The device it asked that of, or null for the active device.
  String? shuffledDevice;

  /// Notes a request for shuffle on on [deviceId].
  void shufflesOn(String? deviceId) {
    mayHaveShuffled = true;
    shuffledDevice = deviceId;
  }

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

/// No shuffled context plays, and there are no tracks to draw instead.
class _NothingToShuffle implements Exception {
  const _NothingToShuffle();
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
