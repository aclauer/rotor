import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/spotify_playback.dart';
import 'package:rotor/src/playback/spotify_web_player.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import '../spotify/fakes.dart';
import '../support/fake_settings_store.dart';
import 'fake_spotify_remote.dart';

/// The Web API player endpoints, answering like Spotify for a phone with
/// the device ID [phoneId], which is reachable while [phoneAlive].
class _FakePlayerApi {
  String phoneId = 'phone-1';
  bool phoneAlive = true;
  bool premium = true;

  /// Whether `GET /me/player/devices` lists the phone.
  bool listsPhone = true;

  /// Other devices `GET /me/player/devices` lists.
  List<Map<String, Object?>> otherDevices = <Map<String, Object?>>[];

  /// What `GET /me/player` answers with, or null for 204.
  Map<String, Object?>? player;

  /// Context URIs refused as a bad request.
  Set<String> refusedContexts = <String>{};

  /// Each request, as `METHOD path?query`, with the body of a play.
  final List<String> calls = <String>[];

  Completer<void>? hang;

  Map<String, Object?> get phone => <String, Object?>{
    'id': phoneId,
    'is_active': false,
    'is_restricted': false,
    'name': 'Phone',
    'type': 'Smartphone',
  };

  http.Response _json(Object body) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

  Future<http.Response> handle(http.Request request) async {
    final Uri url = request.url;
    final String query = url.query.isEmpty ? '' : '?${url.query}';
    final String body = request.body.isEmpty ? '' : ' ${request.body}';
    calls.add('${request.method} ${url.path}$query$body');
    await hang?.future;
    switch ((request.method, url.path)) {
      case ('GET', '/v1/me/player/devices'):
        return _json(<String, Object?>{
          'devices': <Map<String, Object?>>[
            ...otherDevices,
            if (listsPhone && phoneAlive) phone,
          ],
        });
      case ('GET', '/v1/me/player'):
        final Map<String, Object?>? answer = player;
        return answer == null ? http.Response('', 204) : _json(answer);
      case ('PUT', '/v1/me/player/shuffle' || '/v1/me/player/play'):
        if (!premium) {
          return http.Response('{"error":{"status":403}}', 403);
        }
        if (!phoneAlive || url.queryParameters['device_id'] != phoneId) {
          return http.Response('{"error":{"status":404}}', 404);
        }
        final Object? json = request.body.isEmpty
            ? null
            : jsonDecode(request.body);
        if (json is Map<String, Object?> &&
            refusedContexts.contains(json['context_uri'])) {
          return http.Response('{"error":{"status":400}}', 400);
        }
        return http.Response('', 204);
    }
    return http.Response('', 404);
  }
}

const PlayRequest _inPlaylist = PlayRequest.inContext(
  contextUri: 'spotify:playlist:p',
  trackUri: 'spotify:track:t',
  index: 3,
  trackName: 'Song',
);

void main() {
  late _FakePlayerApi spotify;
  late FakeSpotifyAuth auth;
  late FakeSettingsStore store;
  late PhoneDeviceCache devices;
  late SpotifyWebPlayer player;

  SpotifyWebPlayer make({Duration timeout = const Duration(seconds: 2)}) =>
      SpotifyWebPlayer(
        api: SpotifyWebApi(
          auth: auth,
          httpClient: MockClient(spotify.handle),
          maxRateLimitRetries: 0,
        ),
        devices: devices,
        timeout: timeout,
      );

  setUp(() {
    spotify = _FakePlayerApi();
    auth = FakeSpotifyAuth(loggedIn: true);
    store = FakeSettingsStore();
    devices = PhoneDeviceCache(store);
    player = make();
  });

  group('SpotifyWebPlayer', () {
    test('plays on the saved device without a lookup', () async {
      await devices.remember('phone-1', 'Phone');

      final WebPlayPath? path = await player.play(
        const PlayRequest.track('spotify:track:a'),
      );

      expect(path, WebPlayPath.cachedDevice);
      expect(spotify.calls, <String>[
        'PUT /v1/me/player/play?device_id=phone-1 '
            '{"uris":["spotify:track:a"]}',
      ]);
    });

    test('turns shuffle off before playing a selection in a context', () async {
      await devices.remember('phone-1', 'Phone');

      await player.play(_inPlaylist);

      expect(spotify.calls, <String>[
        'PUT /v1/me/player/shuffle?state=false&device_id=phone-1',
        'PUT /v1/me/player/play?device_id=phone-1 '
            '{"context_uri":"spotify:playlist:p","offset":{"position":3}}',
      ]);
    });

    test('plays a whole context and an episode', () async {
      await devices.remember('phone-1', 'Phone');

      await player.play(const PlayRequest.context('spotify:album:a'));
      await player.play(const PlayRequest.track('spotify:episode:e'));

      expect(spotify.calls, <String>[
        'PUT /v1/me/player/play?device_id=phone-1 '
            '{"context_uri":"spotify:album:a"}',
        'PUT /v1/me/player/play?device_id=phone-1 '
            '{"uris":["spotify:episode:e"]}',
      ]);
    });

    test('tries the alternative Liked Songs context, then the track', () async {
      await devices.remember('phone-1', 'Phone');
      spotify.refusedContexts = <String>{
        'spotify:user:u:collection',
        'spotify:collection:tracks',
      };

      final WebPlayPath? path = await player.play(
        const PlayRequest.inContext(
          contextUri: 'spotify:user:u:collection',
          alternativeContextUri: 'spotify:collection:tracks',
          trackUri: 'spotify:track:t',
          index: 7,
        ),
      );

      expect(path, WebPlayPath.cachedDevice);
      expect(spotify.calls.skip(1), <String>[
        'PUT /v1/me/player/play?device_id=phone-1 '
            '{"context_uri":"spotify:user:u:collection",'
            '"offset":{"position":7}}',
        'PUT /v1/me/player/play?device_id=phone-1 '
            '{"context_uri":"spotify:collection:tracks",'
            '"offset":{"position":7}}',
        'PUT /v1/me/player/play?device_id=phone-1 '
            '{"uris":["spotify:track:t"]}',
      ]);
    });

    test(
      'looks the phone up when the saved ID is stale, then retries',
      () async {
        await devices.remember('old-id', 'Phone');

        final WebPlayPath? path = await player.play(_inPlaylist);

        expect(path, WebPlayPath.lookedUpDevice);
        expect(spotify.calls, <String>[
          'PUT /v1/me/player/shuffle?state=false&device_id=old-id',
          'GET /v1/me/player/devices',
          'PUT /v1/me/player/shuffle?state=false&device_id=phone-1',
          'PUT /v1/me/player/play?device_id=phone-1 '
              '{"context_uri":"spotify:playlist:p","offset":{"position":3}}',
        ]);
        expect(devices.id, 'phone-1');
      },
    );

    test('looks the phone up when no ID is saved', () async {
      final WebPlayPath? path = await player.play(
        const PlayRequest.track('spotify:track:a'),
      );

      expect(path, WebPlayPath.lookedUpDevice);
      expect(spotify.calls.first, 'GET /v1/me/player/devices');
      expect(devices.id, 'phone-1');
      expect(devices.name, 'Phone');
    });

    test('plays nothing when the phone isn\'t listed', () async {
      await devices.remember('old-id', 'Phone');
      spotify.listsPhone = false;

      expect(
        await player.play(const PlayRequest.track('spotify:track:a')),
        isNull,
      );
      expect(spotify.calls, <String>[
        'PUT /v1/me/player/play?device_id=old-id {"uris":["spotify:track:a"]}',
        'GET /v1/me/player/devices',
      ]);
    });

    test('never picks another phone or a computer', () async {
      spotify
        ..listsPhone = false
        ..otherDevices = <Map<String, Object?>>[
          <String, Object?>{
            'id': 'laptop',
            'is_active': true,
            'name': 'Laptop',
            'type': 'Computer',
          },
          <String, Object?>{
            'id': 'phone-2',
            'is_active': true,
            'name': 'Other phone',
            'type': 'Smartphone',
          },
        ];
      await devices.remember('old-id', 'Phone');

      expect(
        await player.play(const PlayRequest.track('spotify:track:a')),
        isNull,
      );
      expect(devices.id, 'old-id');
    });

    test('without a saved name, only a single phone counts', () async {
      spotify.otherDevices = <Map<String, Object?>>[
        <String, Object?>{
          'id': 'phone-2',
          'name': 'Other phone',
          'type': 'Smartphone',
        },
      ];

      expect(
        await player.play(const PlayRequest.track('spotify:track:a')),
        isNull,
      );
      expect(devices.id, isNull);
    });

    test('plays nothing without Premium', () async {
      await devices.remember('phone-1', 'Phone');
      spotify.premium = false;

      expect(
        await player.play(const PlayRequest.track('spotify:track:a')),
        isNull,
      );
      // A 403 isn't a stale device: no lookup.
      expect(spotify.calls, hasLength(1));
    });

    test('plays nothing when logged out', () async {
      auth.loggedIn = false;

      expect(
        await player.play(const PlayRequest.track('spotify:track:a')),
        isNull,
      );
      expect(spotify.calls, isEmpty);
    });

    test('gives up after its timeout', () async {
      player = make(timeout: const Duration(milliseconds: 30));
      spotify.hang = Completer<void>();
      await devices.remember('phone-1', 'Phone');

      expect(
        await player.play(const PlayRequest.track('spotify:track:a')),
        isNull,
      );
      spotify.hang!.complete();
    });

    test('saves the active device when it is a phone', () async {
      spotify.player = <String, Object?>{
        'device': <String, Object?>{
          'id': 'phone-9',
          'is_active': true,
          'name': 'Phone',
          'type': 'Smartphone',
        },
      };

      await player.rememberActiveDevice();

      expect(devices.id, 'phone-9');
      expect(devices.name, 'Phone');
    });

    test('doesn\'t save an active computer or an empty player', () async {
      spotify.player = <String, Object?>{
        'device': <String, Object?>{
          'id': 'laptop',
          'is_active': true,
          'type': 'Computer',
        },
      };
      await player.rememberActiveDevice();
      spotify.player = null;
      await player.rememberActiveDevice();

      expect(devices.id, isNull);
    });
  });

  group('PhoneDeviceCache', () {
    test('keeps the device in the settings store', () async {
      await devices.remember('phone-1', 'Phone');

      expect(PhoneDeviceCache(store).id, 'phone-1');
      expect(store.strings, <String, String>{
        PhoneDeviceCache.idKey: 'phone-1',
        PhoneDeviceCache.nameKey: 'Phone',
      });
    });

    test('forgets the device on logout', () async {
      final SpotifyAccount account = SpotifyAccount(
        auth: auth,
        loadProfile: () async =>
            const SpotifyProfile(id: 'u', displayName: 'User'),
      );
      await account.start();
      devices.forgetOnLoginChange(account);
      await devices.remember('phone-1', 'Phone');

      await account.logOut();
      await pumpEventQueue();

      expect(devices.id, isNull);
      expect(devices.name, isNull);
      account.dispose();
    });

    test('a failed save is only logged', () async {
      store.failWrites = true;

      await devices.remember('phone-1', 'Phone');

      expect(devices.id, isNull);
    });
  });

  group('SpotifyPlayback with the Web API', () {
    late FakeSpotifyRemote remote;
    late SpotifyPlayback playback;
    late List<PlaybackError> errors;
    late List<String> logs;
    late DebugPrintCallback originalDebugPrint;

    setUp(() {
      remote = FakeSpotifyRemote();
      errors = <PlaybackError>[];
      logs = <String>[];
      originalDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null && message.startsWith('Playback: played')) {
          logs.add(message);
        }
      };
      playback = SpotifyPlayback(
        remote: remote,
        auth: auth,
        clientId: 'client',
        redirectUri: Uri.parse('rotor-dev://callback'),
        webPlayer: player,
        startCheckTimeout: const Duration(milliseconds: 50),
      );
      playback.errors.listen(errors.add);
    });

    tearDown(() {
      playback.dispose();
      debugPrint = originalDebugPrint;
    });

    test('plays through the saved device, then connects quietly', () async {
      await devices.remember('phone-1', 'Phone');

      await playback.play(_inPlaylist);

      expect(spotify.calls, <String>[
        'PUT /v1/me/player/shuffle?state=false&device_id=phone-1',
        'PUT /v1/me/player/play?device_id=phone-1 '
            '{"context_uri":"spotify:playlist:p","offset":{"position":3}}',
      ]);
      // No play through App Remote and no switch to Spotify.
      expect(remote.calls, <String>['connect']);
      expect(playback.state.value.connection, PlaybackConnection.connected);
      expect(logs, <String>[
        'Playback: played through the Web API on the saved device',
      ]);
      expect(errors, isEmpty);
    });

    test('logs a play after a device lookup', () async {
      await devices.remember('old-id', 'Phone');

      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(logs, <String>[
        'Playback: played through the Web API after a device lookup',
      ]);
    });

    test('a failed quiet connect shows no error', () async {
      await devices.remember('phone-1', 'Phone');
      remote.running = false;

      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(remote.calls, <String>['connect']);
      expect(playback.state.value.connection, PlaybackConnection.disconnected);
      expect(errors, isEmpty);
    });

    test('falls back to App Remote when no phone is found', () async {
      spotify.listsPhone = false;
      spotify.player = <String, Object?>{
        'device': <String, Object?>{
          'id': 'phone-1',
          'is_active': true,
          'name': 'Phone',
          'type': 'Smartphone',
        },
      };

      await playback.play(const PlayRequest.track('spotify:track:a'));
      await pumpEventQueue();

      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'play spotify:track:a',
      ]);
      expect(logs, <String>['Playback: played through App Remote']);
      // Learned for next time from the active device.
      expect(spotify.calls.last, 'GET /v1/me/player');
      expect(devices.id, 'phone-1');
    });

    test('switches to Spotify when nothing else works', () async {
      spotify.listsPhone = false;
      remote.running = false;

      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(remote.calls, contains('authorize spotify:track:a'));
      expect(logs, <String>['Playback: played after switching to Spotify']);
    });

    test('falls back without Premium, which App Remote reports', () async {
      await devices.remember('phone-1', 'Phone');
      spotify.premium = false;
      remote.premium = false;

      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(spotify.calls.first, startsWith('PUT /v1/me/player/play'));
      expect(remote.calls, contains('connect'));
      expect(errors, <PlaybackError>[const PremiumRequired()]);
    });

    test('while connected, plays through App Remote only', () async {
      await devices.remember('phone-1', 'Phone');
      await playback.play(const PlayRequest.track('spotify:track:a'));
      spotify.calls.clear();

      await playback.play(const PlayRequest.track('spotify:track:b'));

      expect(spotify.calls, isNot(contains(startsWith('PUT'))));
      expect(remote.calls.last, 'play spotify:track:b');
    });
  });
}
