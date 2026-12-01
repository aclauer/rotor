import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/settings/settings_store.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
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

  /// The device's ID, or null if none is known.
  String? get id => _store.getString(idKey);

  /// The device's name, or null if none is known.
  String? get name => _store.getString(nameKey);

  /// Saves the device. A failed save is only logged: the device is looked
  /// up again next time.
  Future<void> remember(String id, String? name) async {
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

  /// Removes the saved device.
  Future<void> forget() async {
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

  /// A device found in `GET /me/player/devices`.
  lookedUpDevice,
}

/// Starts playback on this phone's Spotify app through the Web API player
/// endpoints, without switching apps.
///
/// Spotify reactivates an idle device that is sent a play command directly,
/// as long as its app is still running. A device only appears in
/// `GET /me/player/devices` while it has an active session, so the ID is
/// saved in a [PhoneDeviceCache] whenever the Web API shows this phone
/// playing, and the list is only read when the saved ID fails.
///
/// The endpoints need Premium. Every attempt ends within [timeout], and any
/// failure answers null, so the caller can fall back to the Spotify app.
class SpotifyWebPlayer {
  SpotifyWebPlayer({
    required this._api,
    required this._devices,
    this.timeout = const Duration(seconds: 2),
  });

  final SpotifyWebApi _api;
  final PhoneDeviceCache _devices;

  /// How long a whole attempt may take, all requests included.
  final Duration timeout;

  /// The Spotify Connect device type of a phone.
  static const String smartphone = 'Smartphone';

  /// Plays [request] on the phone, and answers how it reached it, or null
  /// if it didn't play.
  ///
  /// For a selection in a context, it turns shuffle off first and waits for
  /// that, so the selected track plays on in order.
  Future<WebPlayPath?> play(PlayRequest request) async {
    try {
      return await _play(request).timeout(timeout);
    } on TimeoutException {
      debugPrint('Playback: the Web API took too long');
    } on SpotifyApiException catch (error) {
      debugPrint('Playback: the Web API refused: $error');
    } on SpotifyAuthException catch (error) {
      debugPrint('Playback: no login for the Web API: $error');
    }
    return null;
  }

  /// Reads `GET /me/player` and saves its device if it is a phone that is
  /// active. Never fails.
  Future<void> rememberActiveDevice() async {
    try {
      final Map<String, Object?>? player = await _api
          .send('GET', _api.endpoint('me/player'))
          .timeout(timeout);
      await _rememberIfPhone(player?['device']);
    } on Object catch (error) {
      debugPrint("Playback: couldn't read the active device: $error");
    }
  }

  Future<WebPlayPath?> _play(PlayRequest request) async {
    final String? cached = _devices.id;
    if (cached != null) {
      try {
        await _playOn(cached, request);
        return WebPlayPath.cachedDevice;
      } on SpotifyApiNotFound {
        // A stale ID: look the phone up.
      } on SpotifyApiFailed catch (error) {
        // Spotify can answer a server error for a device that isn't
        // reachable: look it up. Other failures fall back.
        if (error.statusCode < 500) {
          rethrow;
        }
      }
    }
    final String? found = await _lookUpPhone();
    if (found == null || found == cached) {
      debugPrint('Playback: no phone in the Web API devices');
      return null;
    }
    await _playOn(found, request);
    return WebPlayPath.lookedUpDevice;
  }

  /// Turns shuffle off when [request] is a selection in a context, then
  /// plays it on [deviceId]. Throws the [SpotifyApiException] of a refusal.
  Future<void> _playOn(String deviceId, PlayRequest request) async {
    if (request is PlayInContext) {
      await _api.send(
        'PUT',
        _api.endpoint('me/player/shuffle', <String, String>{
          'state': 'false',
          'device_id': deviceId,
        }),
      );
    }
    final Uri url = _api.endpoint('me/player/play', <String, String>{
      'device_id': deviceId,
    });
    switch (request) {
      case PlayTrack(:final String uri):
        await _api.send(
          'PUT',
          url,
          body: <String, Object>{
            'uris': <String>[uri],
          },
        );
      case PlayContext(:final String uri):
        await _api.send('PUT', url, body: <String, Object>{'context_uri': uri});
      case PlayInContext():
        await _playInContext(url, request);
    }
  }

  /// Plays the context from the track's position. If Spotify refuses the
  /// context as a bad request, tries the alternative context, then the
  /// track on its own.
  Future<void> _playInContext(Uri url, PlayInContext request) async {
    for (final String contextUri in <String>[
      request.contextUri,
      ?request.alternativeContextUri,
    ]) {
      try {
        await _api.send(
          'PUT',
          url,
          body: <String, Object>{
            'context_uri': contextUri,
            'offset': <String, int>{'position': request.index},
          },
        );
        return;
      } on SpotifyApiFailed catch (error) {
        if (error.statusCode != 400) {
          rethrow;
        }
        debugPrint('Playback: the Web API refused the context $contextUri');
      }
    }
    await _api.send(
      'PUT',
      url,
      body: <String, Object>{
        'uris': <String>[request.trackUri],
      },
    );
  }

  /// The ID of this phone in `GET /me/player/devices`, which it also saves,
  /// or null if it isn't there. With a saved name, only a phone of that
  /// name counts; without one, only a single phone does, so another phone
  /// of the same account is never picked.
  Future<String?> _lookUpPhone() async {
    final Map<String, Object?>? answer = await _api.send(
      'GET',
      _api.endpoint('me/player/devices'),
    );
    final Object? list = answer?['devices'];
    if (list is! List<Object?>) {
      return null;
    }
    final List<Map<String, Object?>> phones = <Map<String, Object?>>[
      for (final Object? device in list)
        if (device is Map<String, Object?> &&
            device['type'] == smartphone &&
            device['id'] is String &&
            device['is_restricted'] != true)
          device,
    ];
    final String? name = _devices.name;
    final List<Map<String, Object?>> matching = name == null
        ? phones
        : <Map<String, Object?>>[
            for (final Map<String, Object?> phone in phones)
              if (phone['name'] == name) phone,
          ];
    if (matching.length != 1) {
      return null;
    }
    final Map<String, Object?> phone = matching.single;
    final String id = phone['id']! as String;
    await _devices.remember(
      id,
      phone['name'] is String ? phone['name']! as String : name,
    );
    return id;
  }

  Future<void> _rememberIfPhone(Object? device) async {
    if (device is Map<String, Object?> &&
        device['type'] == smartphone &&
        device['is_active'] == true &&
        device['id'] is String) {
      final Object? name = device['name'];
      await _devices.remember(
        device['id']! as String,
        name is String ? name : null,
      );
    }
  }
}
