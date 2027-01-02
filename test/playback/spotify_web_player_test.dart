import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart' hide test;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/spotify_playback.dart';
import 'package:rotor/src/playback/spotify_remote.dart';
import 'package:rotor/src/playback/spotify_web_player.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import '../spotify/fakes.dart';
import '../support/fake_settings_store.dart';
import '../support/fake_time.dart';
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

  /// Context URIs refused with a 400.
  Set<String> badContexts = <String>{};

  /// Context URIs refused with a 404 that isn't about the device.
  Set<String> missingContexts = <String>{};

  /// Context URIs refused with a 403 that isn't about the account.
  Set<String> forbiddenContexts = <String>{};

  /// When set, the next play waits for it before answering.
  Completer<void>? hangPlay;

  /// Whether a play with a URI offset is refused with a 400.
  bool refusesUriOffset = false;

  /// The status shuffle requests get, if not the usual one.
  int? shuffleStatus;

  /// The message of a [shuffleStatus].
  String shuffleMessage = 'Player command failed';

  /// Whether a missing device's 404 gives a reason code and a message that
  /// doesn't name the device.
  bool reasonOnly = false;

  /// How many of the next requests get a 401.
  int unauthorizedNext = 0;

  /// Whether the next request fails with a network error.
  bool throwNext = false;

  /// How many of the next play requests get a 502.
  int playServerErrors = 0;

  /// How many of the next requests of any kind get a 502.
  int serverErrorsNext = 0;

  /// Track URIs a play of `uris` gets a 404 for that isn't about the
  /// device.
  Set<String> missingTracks = <String>{};

  /// Runs as each request arrives.
  void Function()? onRequest;

  /// How many of the next device lists get a 502.
  int devicesServerErrors = 0;

  /// Each request, as `METHOD path?query`, with the body of a play.
  final List<String> calls = <String>[];

  /// When set, the next request waits for it before answering.
  Completer<void>? hangNext;

  Map<String, Object?> get phone => <String, Object?>{
    'id': phoneId,
    'is_active': false,
    'is_restricted': false,
    'name': 'Phone',
    'type': 'Smartphone',
  };

  http.Response _json(Object body) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

  http.Response _error(int status, String message, [String? reason]) =>
      _json(<String, Object>{
        'error': <String, Object>{
          'status': status,
          'message': message,
          'reason': ?reason,
        },
      }).withStatus(status);

  Future<http.Response> handle(http.Request request) async {
    final Uri url = request.url;
    final String query = url.query.isEmpty ? '' : '?${url.query}';
    final String body = request.body.isEmpty ? '' : ' ${request.body}';
    calls.add('${request.method} ${url.path}$query$body');
    onRequest?.call();
    final Completer<void>? hang = hangNext;
    hangNext = null;
    await hang?.future;
    if (url.path == '/v1/me/player/play') {
      final Completer<void>? hang = hangPlay;
      hangPlay = null;
      await hang?.future;
    }
    if (throwNext) {
      throwNext = false;
      throw http.ClientException('Connection reset');
    }
    if (unauthorizedNext > 0) {
      unauthorizedNext--;
      return http.Response('', 401);
    }
    if (serverErrorsNext > 0) {
      serverErrorsNext--;
      return http.Response('', 502);
    }
    if (playServerErrors > 0 &&
        request.method == 'PUT' &&
        url.path == '/v1/me/player/play') {
      playServerErrors--;
      return http.Response('', 502);
    }
    if (devicesServerErrors > 0 && url.path == '/v1/me/player/devices') {
      devicesServerErrors--;
      return http.Response('', 502);
    }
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
          return _error(403, 'Player command failed: Premium required');
        }
        if (!phoneAlive || url.queryParameters['device_id'] != phoneId) {
          return reasonOnly
              ? _error(404, 'Player command failed', 'NO_ACTIVE_DEVICE')
              : _error(404, 'Device not found');
        }
        if (url.path.endsWith('shuffle') && shuffleStatus != null) {
          return _error(shuffleStatus!, shuffleMessage);
        }
        final Object? json = request.body.isEmpty
            ? null
            : jsonDecode(request.body);
        if (json is Map<String, Object?>) {
          final Object? context = json['context_uri'];
          final Object? offset = json['offset'];
          if (badContexts.contains(context) ||
              (refusesUriOffset &&
                  offset is Map<String, Object?> &&
                  offset.containsKey('uri'))) {
            return _error(400, 'Invalid context uri');
          }
          if (forbiddenContexts.contains(context)) {
            return _error(403, 'Player command failed: Restriction violated');
          }
          if (missingContexts.contains(context)) {
            return _error(404, 'Not found.', 'UNKNOWN');
          }
          final Object? uris = json['uris'];
          if (uris is List<Object?> && uris.any(missingTracks.contains)) {
            return _error(404, 'Not found.', 'UNKNOWN');
          }
        }
        return http.Response('', 204);
    }
    return http.Response('', 404);
  }
}

extension on http.Response {
  http.Response withStatus(int status) =>
      http.Response.bytes(bodyBytes, status, headers: headers);
}

/// Fixed tracks to draw, [delay] after they are asked for.
class _Queue implements ShuffleQueue {
  _Queue(this._tracks, {this.delay = Duration.zero});

  final List<String> _tracks;
  final Duration delay;
  int draws = 0;

  @override
  List<String> uris = const <String>[];

  @override
  Future<List<String>> draw({required bool Function() isWanted}) async {
    draws++;
    await Future<void>.delayed(delay);
    return uris = _tracks;
  }
}

/// A login whose token refresh takes [delay].
class _SlowRefreshAuth extends FakeSpotifyAuth {
  _SlowRefreshAuth(this.delay) : super(loggedIn: true);

  final Duration delay;

  @override
  Future<String> accessToken({bool forceRefresh = false}) async {
    if (forceRefresh) {
      await Future<void>.delayed(delay);
    }
    return super.accessToken(forceRefresh: forceRefresh);
  }
}

Map<String, Object?> _playing(
  String trackUri, {
  String type = 'Smartphone',
  String id = 'phone-1',
  String? contextUri,
}) => <String, Object?>{
  'device': <String, Object?>{
    'id': id,
    'is_active': true,
    'name': 'Phone',
    'type': type,
  },
  'item': <String, Object?>{'uri': trackUri, 'name': trackUri},
  if (contextUri != null) 'context': <String, Object?>{'uri': contextUri},
};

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

  const String playUrl = 'PUT /v1/me/player/play?device_id=phone-1';
  const String shuffleOff =
      'PUT /v1/me/player/shuffle?state=false&device_id=phone-1';

  SpotifyWebPlayer make({Future<void> Function(Duration)? delay}) =>
      SpotifyWebPlayer(
        api: SpotifyWebApi(
          auth: auth,
          httpClient: MockClient(spotify.handle),
          maxRateLimitRetries: 0,
          delay: delay ?? (_) async {},
        ),
        devices: devices,
        rememberDelay: Duration.zero,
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
      expect(spotify.calls, <String>['$playUrl {"uris":["spotify:track:a"]}']);
    });

    test('starts an episode at its resume point', () async {
      await devices.remember('phone-1', 'Phone');

      await player.play(
        const PlayRequest.track(
          'spotify:episode:e',
          resumeAt: Duration(minutes: 12),
        ),
      );
      await player.play(
        const PlayRequest.inContext(
          contextUri: 'spotify:show:s',
          trackUri: 'spotify:episode:e',
          index: 3,
          resumeAt: Duration(minutes: 12),
        ),
      );

      expect(spotify.calls, <String>[
        '$playUrl {"uris":["spotify:episode:e"],"position_ms":720000}',
        shuffleOff,
        '$playUrl {"context_uri":"spotify:show:s",'
            '"offset":{"position":3},"position_ms":720000}',
      ]);
    });

    test(
      'turns shuffle off, then plays a playlist from the track\'s URI',
      () async {
        await devices.remember('phone-1', 'Phone');

        await player.play(_inPlaylist);

        expect(spotify.calls, <String>[
          shuffleOff,
          '$playUrl {"context_uri":"spotify:playlist:p",'
              '"offset":{"uri":"spotify:track:t"}}',
        ]);
      },
    );

    test('a refused shuffle still plays, then asks again', () async {
      await devices.remember('phone-1', 'Phone');
      spotify.shuffleStatus = 403;

      final WebPlayPath? path = await player.play(_inPlaylist);
      await pumpEventQueue();

      expect(path, WebPlayPath.cachedDevice);
      expect(spotify.calls, <String>[
        shuffleOff,
        '$playUrl {"context_uri":"spotify:playlist:p",'
            '"offset":{"uri":"spotify:track:t"}}',
        shuffleOff,
      ]);
    });

    group('the shuffle retry after the play', () {
      setUp(() async {
        await devices.remember('phone-1', 'Phone');
        spotify.shuffleStatus = 403;
      });

      int plays() =>
          spotify.calls.where((String call) => call.startsWith(playUrl)).length;

      test('a slow one doesn\'t delay or change the answer', () async {
        final WebPlayPath? path = await player.play(_inPlaylist);
        final Completer<void> hang = Completer<void>();
        spotify.hangNext = hang;
        await Future<void>.delayed(player.timeout * 2);

        expect(path, WebPlayPath.cachedDevice);
        expect(spotify.calls.last, shuffleOff);
        hang.complete();
        await pumpEventQueue();
        expect(plays(), 1);
      });

      test('a throwing one is only logged', () async {
        final WebPlayPath? path = await player.play(_inPlaylist);
        spotify.throwNext = true;
        await pumpEventQueue();

        expect(path, WebPlayPath.cachedDevice);
        expect(spotify.calls, hasLength(3));
        expect(plays(), 1);
      });

      test('isn\'t sent after a newer selection', () async {
        await player.play(_inPlaylist);
        player.supersede();
        await pumpEventQueue();

        expect(spotify.calls, hasLength(2));
      });

      test('isn\'t sent after a logout', () async {
        await player.play(_inPlaylist);
        await devices.forget();
        await pumpEventQueue();

        expect(spotify.calls, hasLength(2));
      });
    });

    test('a shuffle 404 doesn\'t look the phone up', () async {
      await devices.remember('phone-1', 'Phone');
      spotify.shuffleStatus = 404;

      expect(await player.play(_inPlaylist), WebPlayPath.cachedDevice);
      expect(spotify.calls, isNot(contains('GET /v1/me/player/devices')));
    });

    test('falls back to the position when a URI offset is refused', () async {
      await devices.remember('phone-1', 'Phone');
      spotify.refusesUriOffset = true;

      await player.play(_inPlaylist);

      expect(
        spotify.calls.last,
        '$playUrl {"context_uri":"spotify:playlist:p","offset":{"position":3}}',
      );
    });

    test('plays the track on its own when only a position that is not certain '
        'is left', () async {
      await devices.remember('phone-1', 'Phone');
      spotify.refusesUriOffset = true;

      for (final int? index in <int?>[3, null]) {
        spotify.calls.clear();
        await player.play(
          PlayRequest.inContext(
            contextUri: 'spotify:album:a',
            trackUri: 'spotify:track:t',
            index: index,
            isIndexCertain: false,
          ),
        );

        expect(
          spotify.calls.where((String call) => call.startsWith(playUrl)),
          <String>[
            '$playUrl {"context_uri":"spotify:album:a",'
                '"offset":{"uri":"spotify:track:t"}}',
            '$playUrl {"uris":["spotify:track:t"]}',
          ],
        );
      }
    });

    test('a track in the list more than once starts at its position', () async {
      await devices.remember('phone-1', 'Phone');

      await player.play(
        const PlayRequest.inContext(
          contextUri: 'spotify:playlist:p',
          trackUri: 'spotify:track:t',
          index: 5,
          trackRepeats: true,
        ),
      );

      expect(
        spotify.calls.last,
        '$playUrl {"context_uri":"spotify:playlist:p","offset":{"position":5}}',
      );
    });

    test('a 404 with a device reason code is a stale device at once', () async {
      await devices.remember('old-id', 'Phone');
      spotify.reasonOnly = true;

      final WebPlayPath? path = await player.play(_inPlaylist);

      expect(path, WebPlayPath.lookedUpDevice);
      expect(
        spotify.calls[1],
        startsWith('PUT /v1/me/player/play?device_id=old-id'),
      );
      expect(spotify.calls[2], 'GET /v1/me/player/devices');
    });

    test('plays a whole context and an episode', () async {
      await devices.remember('phone-1', 'Phone');

      await player.play(const PlayRequest.context('spotify:album:a'));
      await player.play(const PlayRequest.track('spotify:episode:e'));

      expect(spotify.calls, <String>[
        // A whole context plays in order. A track leaves shuffle as it is.
        shuffleOff,
        '$playUrl {"context_uri":"spotify:album:a"}',
        '$playUrl {"uris":["spotify:episode:e"]}',
      ]);
    });

    test(
      'a context starts at the position, then tries the alternative '
      'and the track, on a 400 or a 404 that isn\'t about the device',
      () async {
        await devices.remember('phone-1', 'Phone');
        spotify
          ..badContexts = <String>{'spotify:show:s'}
          ..missingContexts = <String>{'spotify:show:alt'};

        final WebPlayPath? path = await player.play(
          const PlayRequest.inContext(
            contextUri: 'spotify:show:s',
            alternativeContextUri: 'spotify:show:alt',
            trackUri: 'spotify:track:t',
            index: 7,
          ),
        );

        expect(path, WebPlayPath.cachedDevice);
        expect(spotify.calls, <String>[
          shuffleOff,
          '$playUrl {"context_uri":"spotify:show:s",'
              '"offset":{"position":7}}',
          '$playUrl {"context_uri":"spotify:show:alt",'
              '"offset":{"position":7}}',
          '$playUrl {"uris":["spotify:track:t"]}',
        ]);
      },
    );

    test('Liked Songs plays its queue as a list of tracks', () async {
      await devices.remember('phone-1', 'Phone');

      final WebPlayPath? path = await player.play(
        const PlayRequest.inContext(
          contextUri: 'spotify:user:u:collection',
          alternativeContextUri: 'spotify:collection:tracks',
          trackUri: 'spotify:track:t',
          index: 7,
          queueUris: <String>[
            'spotify:track:before',
            'spotify:track:t',
            'spotify:track:next',
          ],
          queueIndex: 1,
        ),
      );

      expect(path, WebPlayPath.cachedDevice);
      expect(spotify.calls, <String>[
        shuffleOff,
        '$playUrl {"uris":["spotify:track:before","spotify:track:t",'
            '"spotify:track:next"],"offset":{"position":1}}',
      ]);
    });

    test('Liked Songs without a queue plays the track', () async {
      await devices.remember('phone-1', 'Phone');

      await player.play(
        const PlayRequest.inContext(
          contextUri: 'spotify:collection:tracks',
          trackUri: 'spotify:track:t',
          index: 7,
        ),
      );

      expect(spotify.calls.last, '$playUrl {"uris":["spotify:track:t"]}');
    });

    group('a server error', () {
      setUp(() async {
        await devices.remember('phone-1', 'Phone');
      });

      test('is retried once, and the retry can play', () async {
        spotify.playServerErrors = 1;

        final WebPlayPath? path = await player.play(
          const PlayRequest.track('spotify:track:a'),
        );

        expect(path, WebPlayPath.cachedDevice);
        expect(spotify.calls, <String>[
          '$playUrl {"uris":["spotify:track:a"]}',
          '$playUrl {"uris":["spotify:track:a"]}',
        ]);
      });

      test('that stays ends the attempt and keeps the device', () async {
        spotify.playServerErrors = 2;

        expect(
          await player.play(const PlayRequest.track('spotify:track:a')),
          isNull,
        );
        // No lookup and no other ways to start.
        expect(spotify.calls, <String>[
          '$playUrl {"uris":["spotify:track:a"]}',
          '$playUrl {"uris":["spotify:track:a"]}',
        ]);
        expect(devices.id, 'phone-1');
      });

      test('in a context ends the attempt without other ways', () async {
        spotify.playServerErrors = 2;

        expect(await player.play(_inPlaylist), isNull);
        expect(spotify.calls, hasLength(3));
        expect(spotify.calls.first, shuffleOff);
      });

      test('isn\'t retried once the caller no longer wants it', () async {
        spotify.playServerErrors = 2;
        bool wanted = true;
        player = make(delay: (_) async => wanted = false);

        expect(
          await player.play(
            const PlayRequest.track('spotify:track:a'),
            isWanted: () => wanted,
          ),
          isNull,
        );
        expect(spotify.calls, <String>[
          '$playUrl {"uris":["spotify:track:a"]}',
        ]);
      });

      test('a newer selection elsewhere doesn\'t end the attempt', () async {
        spotify.playServerErrors = 1;
        player = make(delay: (_) async => player.supersede());

        expect(
          await player.play(const PlayRequest.track('spotify:track:a')),
          WebPlayPath.cachedDevice,
        );
        expect(spotify.calls, hasLength(2));
      });

      test('from the device lookup plays nothing', () async {
        await devices.remember('old-id', 'Phone');
        spotify.devicesServerErrors = 2;

        expect(
          await player.play(const PlayRequest.track('spotify:track:a')),
          isNull,
        );
        expect(spotify.calls, <String>[
          'PUT /v1/me/player/play?device_id=old-id {"uris":["spotify:track:a"]}',
          'GET /v1/me/player/devices',
          'GET /v1/me/player/devices',
        ]);
      });
    });

    test('a 404 that isn\'t about the device keeps its ID', () async {
      await devices.remember('phone-1', 'Phone');
      spotify.missingTracks = <String>{'spotify:track:gone'};

      expect(
        await player.play(const PlayRequest.track('spotify:track:gone')),
        isNull,
      );
      // It still looks the phone up, which finds the same ID.
      expect(spotify.calls.last, 'GET /v1/me/player/devices');
      expect(devices.id, 'phone-1');
    });

    test('a device 404 after the attempt ended still forgets the ID', () async {
      await devices.remember('old-id', 'Phone');
      bool wanted = true;
      spotify.onRequest = () => wanted = false;

      expect(
        await player.play(
          const PlayRequest.track('spotify:track:a'),
          isWanted: () => wanted,
        ),
        isNull,
      );
      // Spotify said the device is gone, whatever became of the selection.
      expect(devices.id, isNull);
      expect(devices.name, 'Phone');
      // Replaced, so no lookup follows.
      expect(spotify.calls, hasLength(1));
    });

    test('a device not found forgets its ID but keeps its name', () async {
      await devices.remember('old-id', 'Phone');
      spotify.listsPhone = false;

      expect(
        await player.play(const PlayRequest.track('spotify:track:a')),
        isNull,
      );
      expect(devices.id, isNull);
      expect(devices.name, 'Phone');

      // The next selection looks the phone up by its name.
      spotify
        ..listsPhone = true
        ..calls.clear();
      expect(
        await player.play(const PlayRequest.track('spotify:track:b')),
        WebPlayPath.lookedUpDevice,
      );
      expect(spotify.calls, <String>[
        'GET /v1/me/player/devices',
        '$playUrl {"uris":["spotify:track:b"]}',
      ]);
      expect(devices.id, 'phone-1');
    });

    test(
      'looks the phone up by name when the saved ID is stale, then retries',
      () async {
        await devices.remember('old-id', 'Phone');

        final WebPlayPath? path = await player.play(_inPlaylist);

        expect(path, WebPlayPath.lookedUpDevice);
        expect(spotify.calls, <String>[
          'PUT /v1/me/player/shuffle?state=false&device_id=old-id',
          // A 404 about the device: no other ways to start are tried.
          'PUT /v1/me/player/play?device_id=old-id {"context_uri":'
              '"spotify:playlist:p","offset":{"uri":"spotify:track:t"}}',
          'GET /v1/me/player/devices',
          shuffleOff,
          '$playUrl {"context_uri":"spotify:playlist:p",'
              '"offset":{"uri":"spotify:track:t"}}',
        ]);
        expect(devices.id, 'phone-1');
      },
    );

    test('plays nothing and sends nothing without a saved phone', () async {
      expect(
        await player.play(const PlayRequest.track('spotify:track:a')),
        isNull,
      );
      expect(spotify.calls, isEmpty);
      expect(devices.id, isNull);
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

    test('never picks a phone with another name, or a computer', () async {
      spotify
        ..listsPhone = false
        ..otherDevices = <Map<String, Object?>>[
          <String, Object?>{
            'id': 'laptop',
            'is_active': true,
            'name': 'Phone',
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
      // The stale ID is forgotten; the name stays for the next lookup.
      expect(devices.id, isNull);
      expect(devices.name, 'Phone');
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

    group('shuffling', () {
      const String shuffleOn =
          'PUT /v1/me/player/shuffle?state=true&device_id=phone-1';
      const String playMine =
          '$playUrl {"context_uri":"spotify:user:me:collection"}';
      const String playOther =
          '$playUrl {"context_uri":"spotify:collection:tracks"}';
      const String playDrawn =
          '$playUrl {"uris":["spotify:track:b","spotify:track:a"]}';
      const String readPlayer = 'GET /v1/me/player';
      const PlayRequest withoutQueue = PlayRequest.shuffle(
        'spotify:user:me:collection',
        alternativeContextUri: 'spotify:collection:tracks',
        fallbackTrackUri: 'spotify:track:a',
      );
      late _Queue queue;

      PlayRequest shuffle(_Queue queue) => PlayRequest.shuffle(
        'spotify:user:me:collection',
        alternativeContextUri: 'spotify:collection:tracks',
        fallbackTrackUri: 'spotify:track:a',
        queue: queue,
      );

      setUp(() async {
        await devices.remember('phone-1', 'Phone');
        queue = _Queue(<String>['spotify:track:b', 'spotify:track:a']);
      });

      test('asks for shuffle, then plays the context, and leaves it '
          'on', () async {
        expect(await player.play(shuffle(queue)), WebPlayPath.cachedDevice);
        await player.undoShuffle();

        expect(spotify.calls, <String>[shuffleOn, playMine]);
        expect(queue.draws, 0);
      });

      test('waits for the shuffle answer before it plays', () async {
        final Completer<void> hang = Completer<void>();
        spotify.hangNext = hang;
        final Future<WebPlayPath?> played = player.play(shuffle(queue));
        await pumpEventQueue();
        expect(spotify.calls, <String>[shuffleOn]);

        hang.complete();
        await played;
        expect(spotify.calls, <String>[shuffleOn, playMine]);
      });

      void refuse(int status, String context) => switch (status) {
        400 => spotify.badContexts,
        403 => spotify.forbiddenContexts,
        _ => spotify.missingContexts,
      }.add(context);

      for (final int status in <int>[400, 403, 404]) {
        test('a context refused with a $status plays drawn tracks with '
            'shuffle off', () async {
          refuse(status, 'spotify:user:me:collection');

          expect(await player.play(shuffle(queue)), WebPlayPath.cachedDevice);
          await pumpEventQueue();
          await player.undoShuffle();

          expect(spotify.calls, <String>[
            shuffleOn,
            playMine,
            shuffleOff,
            playDrawn,
          ]);
        });

        test('without tracks to draw, a $status tries the other '
            'context', () async {
          refuse(status, 'spotify:user:me:collection');

          expect(await player.play(withoutQueue), WebPlayPath.cachedDevice);

          expect(spotify.calls, <String>[shuffleOn, playMine, playOther]);
        });
      }

      for (final (int status, int asks) in <(int, int)>[(403, 1), (502, 2)]) {
        test('shuffle refused with a $status plays drawn tracks, then asks '
            'for shuffle off', () async {
          spotify.shuffleStatus = status;

          expect(await player.play(shuffle(queue)), WebPlayPath.cachedDevice);
          await pumpEventQueue();

          expect(spotify.calls, <String>[
            for (int i = 0; i < asks; i++) shuffleOn,
            playDrawn,
            for (int i = 0; i < asks; i++) shuffleOff,
          ]);
        });
      }

      test('without Premium, nothing else is tried', () async {
        spotify.premium = false;

        expect(await player.play(shuffle(queue)), isNull);
        await player.undoShuffle();

        expect(spotify.calls, <String>[shuffleOn]);
        expect(queue.draws, 0);
      });

      test('tracks that take too long to draw play nothing', () async {
        spotify.shuffleStatus = 403;
        queue = _Queue(<String>[
          'spotify:track:a',
        ], delay: const Duration(seconds: 5));

        expect(await player.play(shuffle(queue)), isNull);
        await Future<void>.delayed(queue.delay);

        expect(spotify.calls, <String>[shuffleOn]);
      });

      test('no tracks to draw play nothing', () async {
        spotify.shuffleStatus = 403;

        expect(await player.play(shuffle(_Queue(<String>[]))), isNull);
        expect(await player.play(withoutQueue), isNull);
        await player.undoShuffle();

        // Never on, so there is nothing to turn off.
        expect(spotify.calls, <String>[shuffleOn, shuffleOn]);
      });

      group('after nothing played,', () {
        setUp(() => spotify.playServerErrors = 2);

        test('undoShuffle turns shuffle off, once', () async {
          expect(await player.play(shuffle(queue)), isNull);
          expect(spotify.calls, <String>[shuffleOn, playMine, playMine]);

          await player.undoShuffle();
          await player.undoShuffle();
          expect(spotify.calls.skip(3), <String>[shuffleOff]);
        });

        test('keepShuffle leaves it on', () async {
          expect(await player.play(shuffle(queue)), isNull);

          player.keepShuffle();
          await player.undoShuffle();
          expect(spotify.calls, isNot(contains(shuffleOff)));
        });

        test('a logout leaves the next login alone', () async {
          expect(await player.play(shuffle(queue)), isNull);

          await devices.forget();
          await player.undoShuffle();
          expect(spotify.calls, isNot(contains(shuffleOff)));
        });

        test('undoShuffle waits only a while', () async {
          expect(await player.play(shuffle(queue)), isNull);

          spotify.hangNext = Completer<void>();
          final Stopwatch watch = clock.stopwatch()..start();
          await player.undoShuffle();
          expect(watch.elapsed, SpotifyWebPlayer.undoTimeout);
        });
      });

      test('a shuffle that plays keeps the shuffle one before it left '
          'on', () async {
        for (final bool answered in <bool>[true, false]) {
          spotify.playServerErrors = 2;
          expect(await player.play(shuffle(queue)), isNull);

          if (!answered) {
            spotify
              ..hangPlay = Completer<void>()
              ..player = <String, Object?>{
                ..._playing(
                  'spotify:track:x',
                  contextUri: 'spotify:user:me:collection',
                ),
                'is_playing': true,
                'progress_ms': 300,
              };
          }
          expect(await player.play(shuffle(queue)), WebPlayPath.cachedDevice);
          await player.undoShuffle();

          expect(spotify.calls, isNot(contains(shuffleOff)));
        }
      });

      test('a shuffle that was never answered is undone too', () async {
        spotify.hangNext = Completer<void>();

        expect(await player.play(shuffle(queue)), isNull);
        await player.undoShuffle();

        expect(spotify.calls, <String>[shuffleOn, shuffleOff]);
      });

      group('a play that is never answered', () {
        late Stopwatch watch;

        setUp(() {
          // Longer than the attempt, so its own limit ends it.
          spotify.hangPlay = Completer<void>();
          watch = clock.stopwatch();
        });

        Map<String, Object?> playing({
          String contextUri = 'spotify:user:me:collection',
          String id = 'phone-1',
          int progress = 300,
        }) => <String, Object?>{
          ..._playing('spotify:track:x', id: id, contextUri: contextUri),
          'is_playing': true,
          'progress_ms': progress,
        };

        test('counts as played when the player just started it', () async {
          spotify.player = playing();

          expect(await player.play(shuffle(queue)), WebPlayPath.cachedDevice);
          await player.undoShuffle();

          expect(spotify.calls, <String>[shuffleOn, playMine, readPlayer]);
        });

        test('counts as played when a drawn track just started', () async {
          spotify
            ..shuffleStatus = 403
            ..player = <String, Object?>{
              ..._playing('spotify:track:b'),
              'is_playing': true,
              'progress_ms': 300,
            };

          expect(await player.play(shuffle(queue)), WebPlayPath.cachedDevice);
        });

        test('plays nothing when the player plays something else, or did '
            'before', () async {
          for (final Map<String, Object?>? state in <Map<String, Object?>?>[
            null,
            playing(contextUri: 'spotify:playlist:p'),
            playing(id: 'other'),
            playing(progress: 60000),
            <String, Object?>{...playing(), 'is_playing': false},
          ]) {
            spotify
              ..hangPlay = Completer<void>()
              ..player = state;

            expect(await player.play(shuffle(queue)), isNull);
          }
        });

        test('adds only a short check', () async {
          // The check itself is never answered.
          spotify.onRequest = () {
            if (spotify.calls.last == readPlayer) {
              spotify.hangNext = Completer<void>();
            }
          };
          watch.start();

          expect(await player.play(shuffle(queue)), isNull);

          expect(
            watch.elapsed,
            lessThanOrEqualTo(player.timeout + SpotifyWebPlayer.checkTimeout),
          );
        });

        test('isn\'t checked once a newer selection replaced it', () async {
          bool wanted = true;
          spotify.onRequest = () => wanted = spotify.calls.last != playMine;

          expect(
            await player.play(shuffle(queue), isWanted: () => wanted),
            isNull,
          );

          expect(spotify.calls, <String>[shuffleOn, playMine]);
        });
      });

      test('looks up a phone whose ID went stale', () async {
        await devices.remember('old-id', 'Phone');

        expect(await player.play(shuffle(queue)), WebPlayPath.lookedUpDevice);

        expect(spotify.calls.skip(1), <String>[
          'GET /v1/me/player/devices',
          shuffleOn,
          playMine,
        ]);
        expect(queue.draws, 0);
      });

      test('a listed phone that shuffle doesn\'t find still plays', () async {
        spotify.shuffleStatus = 404;
        spotify.shuffleMessage = 'Device not found';

        expect(await player.play(shuffle(queue)), WebPlayPath.lookedUpDevice);

        expect(spotify.calls.take(3), <String>[
          shuffleOn,
          'GET /v1/me/player/devices',
          playDrawn,
        ]);
      });

      test('plays on a given device, leaving the saved phone alone', () async {
        await devices.remember('saved', 'Saved');

        expect(
          await player.play(shuffle(queue), deviceId: 'phone-1'),
          WebPlayPath.givenDevice,
        );
        expect(spotify.calls, <String>[
          shuffleOn,
          // Where to start is said, unlike for the phone.
          playMine.replaceFirst('}', ',"position_ms":0}'),
        ]);

        spotify.calls.clear();
        expect(await player.play(shuffle(queue), deviceId: 'gone'), isNull);
        expect(spotify.calls, isNot(contains(startsWith('GET'))));
        expect(devices.id, 'saved');
      });
    });

    test('plays nothing when logged out', () async {
      await devices.remember('phone-1', 'Phone');
      auth.loggedIn = false;

      expect(
        await player.play(const PlayRequest.track('spotify:track:a')),
        isNull,
      );
      expect(spotify.calls, isEmpty);
    });

    test('sends nothing more once its time is up', () async {
      await devices.remember('old-id', 'Phone');
      final Completer<void> hang = Completer<void>();
      spotify.hangNext = hang;

      expect(await player.play(_inPlaylist), isNull);
      // The stale ID's answers arrive late; they would lead to the play,
      // a lookup and a retry.
      hang.complete();
      await Future<void>.delayed(player.timeout);

      expect(spotify.calls, <String>[
        'PUT /v1/me/player/shuffle?state=false&device_id=old-id',
      ]);
      expect(devices.id, 'old-id');
    });

    test(
      'sends nothing after a token refresh that ends past the deadline',
      () async {
        auth = _SlowRefreshAuth(const Duration(seconds: 3));
        player = make();
        await devices.remember('phone-1', 'Phone');
        spotify.unauthorizedNext = 1;

        expect(
          await player.play(const PlayRequest.track('spotify:track:a')),
          isNull,
        );
        await Future<void>.delayed(player.timeout * 2);

        // The 401 retry would send the play again with the new token.
        expect(spotify.calls, <String>[
          '$playUrl {"uris":["spotify:track:a"]}',
        ]);
      },
    );

    test('saves the active phone when it plays the selection', () async {
      spotify.player = _playing('spotify:track:a', id: 'phone-9');

      await player.rememberActiveDevice(
        const PlayRequest.track('spotify:track:a'),
      );

      expect(devices.id, 'phone-9');
      expect(devices.name, 'Phone');
    });

    test(
      'matches a selection in a context by track, a context by URI',
      () async {
        spotify.player = _playing('spotify:track:t', id: 'phone-9');
        await player.rememberActiveDevice(_inPlaylist);
        expect(devices.id, 'phone-9');

        spotify.player = _playing(
          'spotify:track:x',
          id: 'phone-8',
          contextUri: 'spotify:album:a',
        );
        await player.rememberActiveDevice(
          const PlayRequest.context('spotify:album:a'),
        );
        expect(devices.id, 'phone-8');
      },
    );

    test('doesn\'t save a device playing something else', () async {
      spotify.player = _playing('spotify:track:other');

      await player.rememberActiveDevice(
        const PlayRequest.track('spotify:track:a'),
      );

      expect(devices.id, isNull);
    });

    test('doesn\'t save an active computer or an empty player', () async {
      spotify.player = _playing('spotify:track:a', type: 'Computer');
      await player.rememberActiveDevice(
        const PlayRequest.track('spotify:track:a'),
      );
      spotify.player = null;
      await player.rememberActiveDevice(
        const PlayRequest.track('spotify:track:a'),
      );

      expect(devices.id, isNull);
    });
  });

  group('PhoneDeviceCache', () {
    late SpotifyAccount account;

    setUp(() async {
      account = SpotifyAccount(
        auth: auth,
        loadProfile: () async =>
            const SpotifyProfile(id: 'u', displayName: 'User'),
      );
      await account.start();
      devices.forgetOnLoginChange(account);
    });

    tearDown(() => account.dispose());

    test('keeps the device in the settings store', () async {
      await devices.remember('phone-1', 'Phone');

      expect(PhoneDeviceCache(store).id, 'phone-1');
      expect(store.strings, <String, String>{
        PhoneDeviceCache.idKey: 'phone-1',
        PhoneDeviceCache.nameKey: 'Phone',
      });
    });

    test('forgets the device on logout', () async {
      await devices.remember('phone-1', 'Phone');

      await account.logOut();
      await pumpEventQueue();

      expect(devices.id, isNull);
      expect(devices.name, isNull);
    });

    test('a save that started before a logout is skipped', () async {
      spotify.player = _playing('spotify:track:a');
      final Completer<void> hang = Completer<void>();
      spotify.hangNext = hang;
      final Future<void> remembering = player.rememberActiveDevice(
        const PlayRequest.track('spotify:track:a'),
      );
      await pumpEventQueue();

      await account.logOut();
      hang.complete();
      await remembering;

      expect(devices.id, isNull);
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
    late StreamController<AppLifecycleState> lifecycle;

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
    });

    setUpInFakeTime(() {
      lifecycle = StreamController<AppLifecycleState>.broadcast(sync: true);
      playback = SpotifyPlayback(
        remote: remote,
        appLifecycle: lifecycle.stream,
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
        shuffleOff,
        '$playUrl {"context_uri":"spotify:playlist:p",'
            '"offset":{"uri":"spotify:track:t"}}',
      ]);
      // No play through App Remote and no switch to Spotify.
      expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
      expect(playback.state.value.connection, PlaybackConnection.connected);
      expect(logs, <String>[
        'Playback: played through the Web API on the saved device',
      ]);
      expect(errors, isEmpty);
    });

    group('music that plays already', () {
      const String ask = 'GET /v1/me/player';

      Map<String, Object?> music({
        bool playing = true,
        String type = 'Smartphone',
      }) => <String, Object?>{
        ..._playing('spotify:track:a', type: type),
        'is_playing': playing,
      };

      void leave() => <AppLifecycleState>[
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ].forEach(lifecycle.add);

      void comeBack() => <AppLifecycleState>[
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(lifecycle.add);

      setUp(() async {
        await devices.remember('phone-1', 'Phone');
        spotify.player = music();
      });

      test('shows, without a switch, a play or a command', () async {
        await playback.showWhatPlays();
        await pumpEventQueue();

        expect(spotify.calls, <String>[ask]);
        expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
        expect(remote.playerStateCalls, 1);
        expect(playback.state.value.connection, PlaybackConnection.connected);
        // So neither the Live Activity nor the keepalive starts.
        expect(playback.hasCommands.value, isFalse);

        await playback.skipNext();
        expect(playback.hasCommands.value, isTrue);
      });

      test('stays unknown when Spotify can\'t be reached', () async {
        remote.running = false;

        await playback.showWhatPlays();
        await pumpEventQueue();

        expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
        expect(
          playback.state.value.connection,
          PlaybackConnection.disconnected,
        );
        expect(errors, isEmpty);
      });

      for (final (String name, Map<String, Object?>? player)
          in <(String, Map<String, Object?>?)>[
            ('nothing is loaded', null),
            ('music is paused', music(playing: false)),
            ('a speaker plays', music(type: 'Speaker')),
          ]) {
        test('is only asked for when $name', () async {
          spotify.player = player;

          await playback.showWhatPlays();
          await pumpEventQueue();

          expect(spotify.calls, <String>[ask]);
          expect(remote.calls, isEmpty);
        });
      }

      test('isn\'t taken from another phone', () async {
        await devices.remember('phone-2', 'My Phone');

        await playback.showWhatPlays();
        await pumpEventQueue();

        expect(remote.calls, isEmpty);
      });

      test('isn\'t asked for without a saved phone or a login', () async {
        auth.loggedIn = false;
        await playback.showWhatPlays();
        auth.loggedIn = true;
        await devices.forget();
        await playback.showWhatPlays();
        await pumpEventQueue();

        expect(spotify.calls, isEmpty);
        expect(remote.calls, isEmpty);
      });

      for (final (String name, Future<void> Function() change)
          in <(String, Future<void> Function())>[
            (
              'a logout',
              () async {
                auth.loggedIn = false;
                await devices.forget();
              },
            ),
            ('leaving Rotor', () async => leave()),
          ]) {
        test('is dropped after $name meanwhile', () async {
          final Completer<void> hang = Completer<void>();
          spotify.hangNext = hang;
          final Future<void> asked = playback.showWhatPlays();
          await pumpEventQueue();

          await change();
          hang.complete();
          await asked;
          await pumpEventQueue();

          expect(remote.calls, isEmpty);
          expect(errors, isEmpty);
        });
      }

      test('nothing happens without an answer', () async {
        spotify.hangNext = Completer<void>();
        await playback.showWhatPlays();
        await pumpEventQueue();

        expect(remote.calls, isEmpty);
        expect(errors, isEmpty);
      });

      test('a command that comes first doesn\'t wait and isn\'t '
          'doubled', () async {
        final Completer<void> hang = Completer<void>();
        spotify.hangNext = hang;
        final Future<void> asked = playback.showWhatPlays();
        await pumpEventQueue();

        await playback.skipNext();
        expect(remote.calls.last, 'skipNext');
        final int calls = remote.calls.length;

        hang.complete();
        await asked;
        await pumpEventQueue();
        expect(remote.calls, hasLength(calls));
      });

      test('a command waits only a moment for a connection that hangs, and '
          'opens nothing', () async {
        remote.connectGate = Completer<void>();
        await playback.showWhatPlays();
        await pumpEventQueue();
        expect(remote.calls.last, 'connect');

        final Stopwatch watch = clock.stopwatch()..start();
        remote.connectGate = null;
        await playback.skipNext();

        expect(watch.elapsed, SpotifyPlayback.showTimeout);
        expect(remote.calls.skip(2), <String>[
          'isSpotifyInstalled',
          'connect',
          'skipNext',
        ]);
        expect(errors, isEmpty);
      });

      test('counts as unused again after Rotor was used earlier', () async {
        PlayerState state({required bool paused}) => PlayerState(
          trackUri: 'spotify:track:a',
          trackName: 'A',
          artistName: 'Artist',
          albumName: 'Album',
          position: Duration.zero,
          duration: const Duration(minutes: 3),
          isPaused: paused,
        );
        Future<void> awayAndBack() async {
          leave();
          comeBack();
          await Future<void>.delayed(const Duration(minutes: 1));
        }

        lifecycle.add(AppLifecycleState.resumed);
        await playback.play(const PlayRequest.track('spotify:track:a'));
        expect(playback.hasCommands.value, isTrue);

        // A plain reconnect goes on with what Rotor started.
        await awayAndBack();
        expect(playback.state.value.connection, PlaybackConnection.connected);
        expect(playback.hasCommands.value, isTrue);

        // Later, nothing plays and Spotify lets go of the connection.
        remote.report(state(paused: true));
        await pumpEventQueue();
        remote.dropConnection();
        await pumpEventQueue();
        final List<bool> whileConnected = <bool>[];
        playback.state.addListener(() {
          if (playback.state.value.connection == PlaybackConnection.connected) {
            whileConnected.add(playback.hasCommands.value);
          }
        });

        // Music that was started elsewhere shows, as if Rotor wasn't used,
        // from the first state on.
        await awayAndBack();
        expect(playback.state.value.connection, PlaybackConnection.connected);
        expect(whileConnected, isNotEmpty);
        expect(whileConnected, everyElement(isFalse));

        await playback.skipNext();
        expect(playback.hasCommands.value, isTrue);
      });

      test('still counts as unused when the connection comes late', () async {
        await playback.skipNext();
        remote.dropConnection();
        await pumpEventQueue();
        expect(playback.hasCommands.value, isTrue);

        final Completer<void> gate = remote.connectGate = Completer<void>();
        await playback.showWhatPlays();
        await Future<void>.delayed(SpotifyPlayback.showTimeout * 2);
        gate.complete();
        await pumpEventQueue();
        remote.report(
          const PlayerState(
            trackUri: 'spotify:track:a',
            trackName: 'A',
            artistName: 'Artist',
            albumName: 'Album',
            position: Duration.zero,
            duration: Duration(minutes: 3),
            isPaused: false,
          ),
        );
        await pumpEventQueue();

        expect(playback.state.value.player?.trackUri, 'spotify:track:a');
        expect(playback.hasCommands.value, isFalse);
      });

      test('a command pressed while it connects counts', () async {
        final Completer<void> gate = remote.connectGate = Completer<void>();
        await playback.showWhatPlays();
        await pumpEventQueue();

        final Future<void> pressed = playback.skipNext();
        gate.complete();
        await pressed;

        expect(remote.calls.last, 'skipNext');
        expect(playback.hasCommands.value, isTrue);
      });

      test('letting go counts as no use, and asks nothing after', () async {
        playback.release();
        await pumpEventQueue();
        expect(playback.hasCommands.value, isFalse);

        await playback.showWhatPlays();
        lifecycle.add(AppLifecycleState.resumed);
        leave();
        comeBack();
        await Future<void>.delayed(const Duration(minutes: 1));
        expect(spotify.calls, isEmpty);
        expect(remote.calls, isNot(contains('connect')));
      });

      test('letting go while it asks connects nothing', () async {
        final Future<void> shown = playback.showWhatPlays();
        playback.release();
        await shown;
        await Future<void>.delayed(const Duration(minutes: 1));
        expect(remote.calls, isNot(contains('connect')));
      });

      test('shows on a return too, asked for once', () async {
        lifecycle.add(AppLifecycleState.resumed);
        leave();
        comeBack();
        await Future<void>.delayed(const Duration(minutes: 1));

        expect(spotify.calls, <String>[ask]);
        expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
        expect(playback.hasCommands.value, isFalse);

        // Connected when it left: it reconnects, and asks nothing.
        leave();
        comeBack();
        await Future<void>.delayed(const Duration(minutes: 1));
        expect(spotify.calls, <String>[ask]);
        expect(
          remote.calls.where((String call) => call == 'connect'),
          hasLength(2),
        );
      });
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

      expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
      expect(playback.state.value.connection, PlaybackConnection.disconnected);
      expect(errors, isEmpty);
    });

    test(
      'falls back to App Remote without a saved phone, and learns it',
      () async {
        spotify.player = _playing('spotify:track:a');

        await playback.play(const PlayRequest.track('spotify:track:a'));
        await pumpEventQueue();

        expect(remote.calls, <String>[
          'isSpotifyInstalled',
          'connect',
          'play spotify:track:a',
        ]);
        expect(logs, <String>['Playback: played through App Remote']);
        expect(spotify.calls, <String>['GET /v1/me/player']);
        expect(devices.id, 'phone-1');
      },
    );

    test('a first play without a saved phone goes to App Remote, even when '
        'the Web API answers server errors', () async {
      spotify.serverErrorsNext = 100;

      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(spotify.calls.where((String c) => c.startsWith('PUT')), isEmpty);
      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'play spotify:track:a',
      ]);
      expect(errors, isEmpty);
    });

    test('a server error from the saved phone falls back to App Remote, '
        'with no error', () async {
      await devices.remember('phone-1', 'Phone');
      spotify.playServerErrors = 2;

      await playback.play(_inPlaylist);

      expect(remote.calls, contains('connect'));
      expect(remote.calls.last, startsWith('play'));
      expect(logs, <String>['Playback: played through App Remote']);
      expect(errors, isEmpty);
      expect(devices.id, 'phone-1');
    });

    test(
      'every Web API request failing still plays through App Remote',
      () async {
        await devices.remember('phone-1', 'Phone');
        spotify.serverErrorsNext = 100;

        await playback.play(const PlayRequest.track('spotify:track:a'));

        expect(remote.calls, contains('play spotify:track:a'));
        expect(errors, isEmpty);
      },
    );

    test(
      'a newer selection ends a retrying attempt and plays itself',
      () async {
        await devices.remember('phone-1', 'Phone');
        spotify.playServerErrors = 1;
        final Completer<void> retryWait = Completer<void>();
        player = make(delay: (_) => retryWait.future);
        final SpotifyPlayback newer = SpotifyPlayback(
          remote: remote,
          auth: auth,
          clientId: 'client',
          redirectUri: Uri.parse('rotor-dev://callback'),
          webPlayer: player,
        );
        addTearDown(newer.dispose);
        newer.errors.listen(errors.add);

        final Future<void> first = newer.play(
          const PlayRequest.track('spotify:track:a'),
        );
        await pumpEventQueue();
        final Future<void> second = newer.play(
          const PlayRequest.track('spotify:track:b'),
        );
        retryWait.complete();
        await Future.wait(<Future<void>>[first, second]);

        // The first selection's retry is never sent.
        expect(spotify.calls, <String>[
          '$playUrl {"uris":["spotify:track:a"]}',
          '$playUrl {"uris":["spotify:track:b"]}',
        ]);
        expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
        expect(errors, isEmpty);
      },
    );

    test('a selection queued behind a button press doesn\'t end the '
        'attempt', () async {
      await devices.remember('phone-1', 'Phone');
      final Completer<void> hang = Completer<void>();
      spotify.hangNext = hang;

      final Future<void> first = playback.play(
        const PlayRequest.track('spotify:track:a'),
      );
      await pumpEventQueue();
      final Future<void> press = playback.togglePlayPause();
      final Future<void> second = playback.play(
        const PlayRequest.track('spotify:track:b'),
      );
      await pumpEventQueue();
      // Nothing went to App Remote while the first play was on its way.
      expect(remote.calls, isEmpty);
      hang.complete();
      await Future.wait(<Future<void>>[first, press, second]);

      expect(spotify.calls.first, '$playUrl {"uris":["spotify:track:a"]}');
      expect(remote.calls, isNot(contains('play spotify:track:a')));
      expect(remote.calls, isNot(contains(startsWith('authorize'))));
      expect(remote.calls.last, 'play spotify:track:b');
      expect(errors, isEmpty);
    });

    test('falls back when the phone isn\'t found', () async {
      await devices.remember('old-id', 'Phone');
      spotify.listsPhone = false;

      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(remote.calls, contains('play spotify:track:a'));
      expect(logs, <String>['Playback: played through App Remote']);
    });

    test('switches to Spotify when nothing else works', () async {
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

    test('shuffles without the Spotify app, then connects quietly', () async {
      await devices.remember('phone-1', 'Phone');

      await playback.play(
        const PlayRequest.shuffle('spotify:collection:tracks'),
      );

      expect(spotify.calls, <String>[
        'PUT /v1/me/player/shuffle?state=true&device_id=phone-1',
        '$playUrl {"context_uri":"spotify:collection:tracks"}',
      ]);
      expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
      expect(errors, isEmpty);
    });

    test('a shuffle without a phone to play on goes to App Remote', () async {
      await playback.play(
        const PlayRequest.shuffle('spotify:collection:tracks'),
      );

      expect(spotify.calls, isNot(contains(startsWith('PUT'))));
      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'setShuffle true',
        'play spotify:collection:tracks',
      ]);
      expect(errors, isEmpty);
    });

    group('a shuffle that the Web API turned on but didn\'t play', () {
      const String shuffleOn =
          'PUT /v1/me/player/shuffle?state=true&device_id=phone-1';
      const PlayRequest shuffle = PlayRequest.shuffle(
        'spotify:collection:tracks',
      );

      setUp(() async {
        await devices.remember('phone-1', 'Phone');
        spotify.playServerErrors = 2;
      });

      test('goes on through App Remote with nothing to undo', () async {
        await playback.play(shuffle);

        expect(remote.calls.skip(2), <String>[
          'setShuffle true',
          'play spotify:collection:tracks',
        ]);
        expect(spotify.calls, contains(shuffleOn));
        expect(spotify.calls, isNot(contains(shuffleOff)));
      });

      test('isn\'t left on when App Remote fails too', () async {
        remote.failNext['setShuffle'] = SpotifyRemoteError.requestFailed;

        await playback.play(shuffle);

        expect(errors, <PlaybackError>[const PlayRefused()]);
        expect(spotify.calls.last, shuffleOff);
      });

      test('stays on when a second press shuffles', () async {
        spotify.playServerErrors = 0;
        final Completer<void> hang = Completer<void>();
        spotify.hangNext = hang;
        final Future<void> first = playback.play(shuffle);
        await pumpEventQueue();
        final Future<void> second = playback.play(
          // Equal to the first, as for a double press, but a new selection.
          PlayRequest.shuffle(
            'spotify:collection:tracks',
            queue: _Queue(const <String>[]),
          ),
        );
        hang.complete();
        await Future.wait(<Future<void>>[first, second]);
        await pumpEventQueue();

        expect(spotify.calls, <String>[
          shuffleOn,
          shuffleOn,
          '$playUrl {"context_uri":"spotify:collection:tracks"}',
        ]);
        expect(errors, isEmpty);
      });

      test('isn\'t left on for a newer playlist that a switch to Spotify '
          'started shuffled', () async {
        const String uri = 'spotify:playlist:p';
        PlayerState playing({required bool shuffling}) => PlayerState(
          trackUri: 'spotify:track:random',
          trackName: 'Song',
          artistName: 'Artist',
          albumName: 'Album',
          position: Duration.zero,
          duration: const Duration(minutes: 3),
          isPaused: false,
          contextUri: uri,
          isShuffling: shuffling,
        );
        remote
          ..running = false
          ..player = playing(shuffling: true);
        // Spotify reports shuffle off once it's asked for.
        spotify.onRequest = () {
          if (spotify.calls.last == shuffleOff) {
            remote.player = playing(shuffling: false);
          }
        };
        final Completer<void> gate = remote.connectGate = Completer<void>();
        final Future<void> first = playback.play(shuffle);
        while (!remote.calls.contains('connect')) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        final Future<void> second = playback.play(
          const PlayRequest.context(uri),
        );
        gate.complete();
        await Future.wait(<Future<void>>[first, second]);

        expect(spotify.calls, contains(shuffleOff));
        expect(remote.calls.skip(2), <String>[
          'authorize $uri',
          'setShuffle false',
          'play $uri',
        ]);
        expect(errors, isEmpty);
      });

      test('isn\'t left on for a newer track', () async {
        final Completer<void> hang = Completer<void>();
        spotify.hangPlay = hang;
        final Future<void> first = playback.play(shuffle);
        await pumpEventQueue();
        final Future<void> second = playback.play(
          const PlayRequest.track('spotify:track:b'),
        );
        hang.complete();
        await Future.wait(<Future<void>>[first, second]);

        final int undone = spotify.calls.indexOf(shuffleOff);
        final int played = spotify.calls.indexOf(
          '$playUrl {"uris":["spotify:track:b"]}',
        );
        expect(undone, greaterThan(0));
        expect(played, greaterThan(undone));
      });
    });

    test('while connected, plays through App Remote only', () async {
      await devices.remember('phone-1', 'Phone');
      await playback.play(const PlayRequest.track('spotify:track:a'));
      spotify.calls.clear();

      await playback.play(const PlayRequest.track('spotify:track:b'));

      expect(spotify.calls, isNot(contains(startsWith('PUT'))));
      expect(remote.calls.last, 'play spotify:track:b');
    });

    test('a newer selection during the Web API attempt plays next', () async {
      await devices.remember('phone-1', 'Phone');
      final Completer<void> hang = Completer<void>();
      spotify.hangNext = hang;

      final Future<void> first = playback.play(
        const PlayRequest.track('spotify:track:a'),
      );
      await pumpEventQueue();
      final Future<void> second = playback.play(
        const PlayRequest.track('spotify:track:b'),
      );
      hang.complete();
      await Future.wait(<Future<void>>[first, second]);

      expect(spotify.calls, <String>['$playUrl {"uris":["spotify:track:a"]}']);
      // Connected after the first, so the newer one goes through App Remote.
      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'play spotify:track:b',
      ]);
      expect(errors, isEmpty);
    });

    test(
      'a newer selection replaces one whose fallback is still to come',
      () async {
        await devices.remember('old-id', 'Phone');
        spotify.listsPhone = false;
        remote.running = false;
        final Completer<void> hang = Completer<void>();
        spotify.hangNext = hang;

        final Future<void> first = playback.play(
          const PlayRequest.track('spotify:track:a'),
        );
        await pumpEventQueue();
        final Future<void> second = playback.play(
          const PlayRequest.track('spotify:track:b'),
        );
        hang.complete();
        await Future.wait(<Future<void>>[first, second]);

        // The switch to Spotify starts the newer selection only.
        expect(remote.calls, contains('authorize spotify:track:b'));
        expect(remote.calls, isNot(contains('authorize spotify:track:a')));
        expect(errors, isEmpty);
      },
    );
  });
}
