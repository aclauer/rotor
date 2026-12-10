import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart' hide test;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/spotify_playback.dart';
import 'package:rotor/src/playback/spotify_web_player.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import '../spotify/fakes.dart';
import '../support/fake_settings_store.dart';
import '../support/fake_time.dart';
import 'fake_spotify_remote.dart';

/// The Web API player endpoints for one phone, `phone-1`, recording each
/// request as `METHOD path?query body`.
class _FakePlayerApi {
  final List<String> calls = <String>[];

  /// The status shuffle requests get.
  int shuffleStatus = 204;

  /// The status play requests get.
  int playStatus = 204;

  /// What `GET /me/player` answers with, or null for 204.
  String? player;

  /// When set, the next request waits for it before answering.
  Completer<void>? hangNext;

  Future<http.Response> handle(http.Request request) async {
    final Uri url = request.url;
    final String query = url.query.isEmpty ? '' : '?${url.query}';
    final String body = request.body.isEmpty ? '' : ' ${request.body}';
    calls.add('${request.method} ${url.path}$query$body');
    final Completer<void>? hang = hangNext;
    hangNext = null;
    await hang?.future;
    return switch ((request.method, url.path)) {
      ('PUT', '/v1/me/player/shuffle') => http.Response('', shuffleStatus),
      ('PUT', '/v1/me/player/play') => http.Response(
        playStatus == 204 ? '' : '{"error":{"status":$playStatus}}',
        playStatus,
      ),
      ('GET', '/v1/me/player') =>
        player == null ? http.Response('', 204) : http.Response(player!, 200),
      _ => http.Response('', 404),
    };
  }
}

void main() {
  late _FakePlayerApi spotify;
  late FakeSpotifyAuth auth;
  late PhoneDeviceCache devices;
  late SpotifyWebPlayer player;

  const String playUrl = 'PUT /v1/me/player/play?device_id=phone-1';
  const String shuffleOff =
      'PUT /v1/me/player/shuffle?state=false&device_id=phone-1';
  const PlayRequest list = PlayRequest.trackList(<String>[
    'spotify:track:a',
    'spotify:track:b',
    'spotify:track:c',
  ], index: 1);
  const String listBody =
      '{"uris":["spotify:track:a","spotify:track:b","spotify:track:c"],'
      '"offset":{"position":1}}';

  // Every test runs in fake time: the Web API attempt's limit and the start
  // checks are timers, so no outcome depends on how fast the machine is.
  setUpInFakeTime(() {
    spotify = _FakePlayerApi();
    auth = FakeSpotifyAuth(loggedIn: true);
    devices = PhoneDeviceCache(FakeSettingsStore());
    player = SpotifyWebPlayer(
      api: SpotifyWebApi(
        auth: auth,
        httpClient: MockClient(spotify.handle),
        maxRateLimitRetries: 0,
        delay: (_) async {},
      ),
      devices: devices,
      rememberDelay: Duration.zero,
    );
  });

  test('a list of tracks starts at the selected one', () {
    expect((list as PlayTrackList).trackUri, 'spotify:track:b');
    expect(list.startUri, 'spotify:track:b');
    expect(list.resumeAt, isNull);
    expect(
      list,
      const PlayRequest.trackList(<String>[
        'spotify:track:a',
        'spotify:track:b',
        'spotify:track:c',
      ], index: 1),
    );
    expect(
      list,
      isNot(
        const PlayRequest.trackList(<String>[
          'spotify:track:a',
          'spotify:track:b',
          'spotify:track:c',
        ], index: 2),
      ),
    );
  });

  group('SpotifyWebPlayer', () {
    test('turns shuffle off, then plays the list from the track', () async {
      await devices.remember('phone-1', 'Phone');

      final WebPlayPath? path = await player.play(list);

      expect(path, WebPlayPath.cachedDevice);
      expect(spotify.calls, <String>[shuffleOff, '$playUrl $listBody']);
    });

    test('a refused shuffle still plays, then asks again', () async {
      await devices.remember('phone-1', 'Phone');
      spotify.shuffleStatus = 403;

      final WebPlayPath? path = await player.play(list);
      await pumpEventQueue();

      expect(path, WebPlayPath.cachedDevice);
      expect(spotify.calls, <String>[
        shuffleOff,
        '$playUrl $listBody',
        shuffleOff,
      ]);
    });

    test('saves the phone when it plays the selected track', () async {
      spotify.player =
          '{"device":{"id":"phone-9","is_active":true,"name":"Phone",'
          '"type":"Smartphone"},"item":{"uri":"spotify:track:b"}}';

      await player.rememberActiveDevice(list);

      expect(devices.id, 'phone-9');
    });
  });

  group('SpotifyPlayback', () {
    late FakeSpotifyRemote remote;
    late SpotifyPlayback playback;
    late List<PlaybackError> errors;

    SpotifyPlayback make({SpotifyWebPlayer? webPlayer}) => SpotifyPlayback(
      remote: remote,
      auth: auth,
      clientId: 'client',
      redirectUri: Uri.parse('rotor-dev://callback'),
      webPlayer: webPlayer,
    );

    setUpInFakeTime(() {
      remote = FakeSpotifyRemote();
      errors = <PlaybackError>[];
      playback = make(webPlayer: player);
      playback.errors.listen(errors.add);
    });

    tearDown(() => playback.dispose());

    test('plays a list through the Web API, then connects quietly', () async {
      await devices.remember('phone-1', 'Phone');

      await playback.play(list);

      expect(spotify.calls, <String>[shuffleOff, '$playUrl $listBody']);
      expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
      expect(playback.state.value.connection, PlaybackConnection.connected);
      expect(errors, isEmpty);
    });

    test('while connected, still plays a list through the Web API', () async {
      await devices.remember('phone-1', 'Phone');
      await playback.play(const PlayRequest.track('spotify:track:x'));
      expect(playback.state.value.connection, PlaybackConnection.connected);
      spotify.calls.clear();
      remote.calls.clear();

      await playback.play(list);

      expect(spotify.calls, <String>[shuffleOff, '$playUrl $listBody']);
      // Nothing more through App Remote, which is still connected.
      expect(remote.calls, isEmpty);
      expect(playback.state.value.connection, PlaybackConnection.connected);
      expect(errors, isEmpty);
    });

    test('without a saved phone, App Remote plays the track on its own, '
        'leaving shuffle as it is', () async {
      await playback.play(list);

      expect(spotify.calls, isNot(contains(startsWith('PUT'))));
      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'play spotify:track:b',
      ]);
      expect(errors, isEmpty);
    });

    test('a refused list falls back to the track through App Remote', () async {
      await devices.remember('phone-1', 'Phone');
      spotify.playStatus = 403;

      await playback.play(list);

      expect(spotify.calls, contains('$playUrl $listBody'));
      expect(remote.calls.last, 'play spotify:track:b');
      expect(errors, isEmpty);
    });

    test('while connected, a refused list plays the track through App '
        'Remote', () async {
      await devices.remember('phone-1', 'Phone');
      await playback.play(const PlayRequest.track('spotify:track:x'));
      spotify.playStatus = 403;
      remote.calls.clear();

      await playback.play(list);

      expect(remote.calls, <String>['play spotify:track:b']);
      expect(errors, isEmpty);
    });

    test('while connected, a newer selection during the Web API attempt '
        'plays instead', () async {
      await devices.remember('phone-1', 'Phone');
      await playback.play(const PlayRequest.track('spotify:track:x'));
      spotify.calls.clear();
      remote.calls.clear();
      final Completer<void> hang = Completer<void>();
      spotify.hangNext = hang;

      final Future<void> first = playback.play(list);
      await pumpEventQueue();
      final Future<void> second = playback.play(
        const PlayRequest.track('spotify:track:d'),
      );
      hang.complete();
      await Future.wait(<Future<void>>[first, second]);

      // The list's attempt ends after its shuffle request, and the newer
      // track goes through App Remote.
      expect(spotify.calls, <String>[shuffleOff]);
      expect(remote.calls, <String>['play spotify:track:d']);
      expect(errors, isEmpty);
    });

    test('while connected, a Web API attempt past its time limit plays the '
        'track through App Remote', () async {
      await devices.remember('phone-1', 'Phone');
      await playback.play(const PlayRequest.track('spotify:track:x'));
      remote.calls.clear();
      // The shuffle request never answers.
      spotify.hangNext = Completer<void>();
      final DateTime start = clock.now();

      await playback.play(list);

      expect(clock.now().difference(start), player.timeout);
      expect(remote.calls, <String>['play spotify:track:b']);
      expect(errors, isEmpty);
    });

    test(
      'without the Web API, App Remote plays the track on its own',
      () async {
        playback.dispose();
        playback = make();

        await playback.play(list);

        expect(remote.calls.last, 'play spotify:track:b');
        expect(remote.calls, isNot(contains(startsWith('setShuffle'))));
      },
    );

    test('after a switch to Spotify started the track, it isn\'t played '
        'again', () async {
      playback.dispose();
      playback = make();
      remote.running = false;

      await playback.play(list);

      expect(remote.calls, contains('authorize spotify:track:b'));
      expect(remote.calls, isNot(contains('play spotify:track:b')));
    });
  });
}
