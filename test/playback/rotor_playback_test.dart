import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' hide test;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/rotor_playback.dart';
import 'package:rotor/src/playback/spotify_web_player.dart';
import 'package:rotor/src/playback/web_player.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import '../spotify/fakes.dart';
import '../support/fake_settings_store.dart';
import '../support/fake_time.dart';
import 'fake_web_player.dart';

const String liked = 'spotify:user:me:collection';

WebPlayerState song(
  String id, {
  String? context,
  int seconds = 0,
  bool paused = false,
  bool loading = false,
  bool canSkipPrevious = true,
  String? originalUri,
}) => WebPlayerState(
  uri: 'spotify:track:$id',
  originalUri: originalUri,
  contextUri: context,
  name: 'Song $id',
  artists: const <String>['One', 'Two'],
  albumName: 'Album',
  coverUrl: Uri.parse('https://example.com/$id'),
  position: Duration(seconds: seconds),
  duration: const Duration(minutes: 3),
  isPaused: paused,
  isLoading: loading,
  canSkipPrevious: canSkipPrevious,
);

void main() {
  late FakeWebPlayer page;
  late FakeSpotifyAuth auth;
  late ValueNotifier<bool> inForeground;
  late RotorPlayback playback;
  late List<PlaybackError> errors;
  late int takeovers;
  late int beforeLoads;

  /// Each request to the Web API, as `path body`, without the device ID.
  late List<String> requests;

  /// The device ID of each request.
  late List<String?> devices;

  /// Answers a request, or null to take it.
  late FutureOr<http.Response?> Function(http.Request request) refuse;

  /// What the player shows once a play was taken.
  late WebPlayerState? Function(Map<String, Object?> body) shows;

  /// The devices Spotify lists, or null for the player's own.
  late List<String>? listed;

  http.Response error(int status, String message) => http.Response(
    jsonEncode(<String, Object>{
      'error': <String, Object>{'status': status, 'message': message},
    }),
    status,
  );

  Future<http.Response> answer(http.Request request) async {
    final String path = request.url.path.split('me/player').last;
    requests.add('$path ${request.body}'.trim());
    devices.add(request.url.queryParameters['device_id']);
    final http.Response? refused = await refuse(request);
    if (refused != null) {
      return refused;
    }
    if (path == '/devices') {
      return http.Response(
        jsonEncode(<String, Object>{
          'devices': <Object>[
            for (final String? id in listed ?? <String?>[page.deviceId])
              <String, Object?>{'id': id, 'name': 'Rotor', 'type': 'Computer'},
          ],
        }),
        200,
      );
    }
    if (path == '/play' || path.isEmpty) {
      final WebPlayerState? state = shows(
        jsonDecode(request.body) as Map<String, Object?>,
      );
      if (state != null) {
        page.report(WebPlayerStateChanged(state));
      }
    }
    return http.Response('', 204);
  }

  /// The plays sent, without the shuffle requests around them.
  List<String> plays() => <String>[
    for (final String request in requests)
      if (request.startsWith('/play')) request.substring(6),
  ];

  PlayerState player() => playback.state.value.player!;

  PlaybackConnection connection() => playback.state.value.connection;

  Future<void> pass([Duration time = Duration.zero]) =>
      Future<void>.delayed(time);

  setUpInFakeTime(() {
    page = FakeWebPlayer();
    auth = FakeSpotifyAuth(loggedIn: true);
    inForeground = ValueNotifier<bool>(true);
    requests = <String>[];
    devices = <String?>[];
    refuse = (_) => null;
    listed = null;
    beforeLoads = 0;
    shows = (Map<String, Object?> body) {
      final Object? uris = body['uris'];
      final Map<String, Object?>? offset =
          body['offset'] as Map<String, Object?>?;
      final int index = offset?['position'] as int? ?? 0;
      final String uri = uris is List<Object?>
          ? uris[index]! as String
          : offset?['uri'] as String? ?? 'spotify:track:first';
      return song(
        uri.split(':').last,
        context: body['context_uri'] as String?,
        seconds: (body['position_ms'] as int? ?? 0) ~/ 1000,
      );
    };
    final SpotifyWebApi api = SpotifyWebApi(
      auth: auth,
      httpClient: MockClient(answer),
      maxRateLimitRetries: 0,
      maxServerErrorRetries: 0,
    );
    playback = RotorPlayback(
      player: page,
      web: SpotifyWebPlayer(
        api: api,
        devices: PhoneDeviceCache(FakeSettingsStore()),
        timeout: const Duration(seconds: 6),
        triesCollections: true,
      ),
      devices: SpotifyWebDevices(api),
      accessToken: auth.accessToken,
      loadImage: (String url) async => Uint8List.fromList(utf8.encode(url)),
      inForeground: inForeground,
      beforeLoad: () async => beforeLoads++,
    );
    errors = <PlaybackError>[];
    playback.errors.listen(errors.add);
    takeovers = 0;
    playback.takeovers.listen((_) => takeovers++);
  });

  const PlayRequest a = PlayRequest.track('spotify:track:a');
  const PlayRequest b = PlayRequest.track('spotify:track:b');

  group('a selection', () {
    test('loads the player and plays on it, once it shows', () async {
      await playback.play(a);
      expect(page.calls, <String>['load']);
      expect(beforeLoads, 1);
      expect(plays(), <String>['{"uris":["spotify:track:a"]}']);
      expect(devices.toSet(), <String?>{'rotor-device'});
      expect(connection(), PlaybackConnection.connected);
      expect(player().trackUri, 'spotify:track:a');
      expect(player().artistName, 'One, Two');
      expect(player().imageRef, 'https://example.com/a');
      expect(player().reportedAt, isNotNull);
      expect(errors, isEmpty);
    });

    test('uses a player loaded before', () async {
      await playback.load();
      expect(connection(), PlaybackConnection.connected);
      await playback.play(a);
      expect(page.calls, <String>['load']);
    });

    test('shows the track asked for when another version plays', () async {
      shows = (_) => song('other', originalUri: 'spotify:track:a');
      await playback.play(a);
      expect(player().trackUri, 'spotify:track:a');
    });

    test('ends once the newest has started', () async {
      final Completer<http.Response?> first = Completer<http.Response?>();
      refuse = (_) => first.future;
      final List<String> ended = <String>[];
      unawaited(playback.play(a).then((_) => ended.add('a')));
      await pass(const Duration(milliseconds: 100));
      refuse = (_) => null;
      final Future<void> second = playback.play(b);
      await pass();
      expect(ended, isEmpty);
      first.complete(null);
      await second;
      await pass();
      expect(ended, <String>['a']);
      expect(player().trackUri, 'spotify:track:b');
      expect(errors, isEmpty);
    });

    test('is tried again on a device Spotify does not know yet', () async {
      int left = 2;
      refuse = (http.Request request) =>
          left-- > 0 ? error(404, 'Device not found') : null;
      await playback.play(a);
      expect(plays(), hasLength(3));
      expect(page.calls, <String>['load']);
      expect(errors, isEmpty);
    });

    test('loads the player again when its device stays unknown', () async {
      refuse = (http.Request request) {
        if (request.url.queryParameters['device_id'] == 'rotor-device') {
          page.readyAs = 'new-device';
          return error(404, 'Device not found');
        }
        return null;
      };
      await playback.play(a);
      expect(page.calls, <String>['load', 'load']);
      expect(devices.last, 'new-device');
      expect(errors, isEmpty);

      refuse = (_) => error(404, 'Device not found');
      await playback.play(b);
      expect(page.calls, <String>['load', 'load', 'load']);
      expect(errors.single, isA<ConnectionFailed>());
    });

    test('says why it failed', () async {
      for (final (int status, String message, Matcher matcher)
          in <(int, String, Matcher)>[
            (403, 'Premium required', isA<PremiumRequired>()),
            (403, 'Insufficient client scope', isA<LoginNeeded>()),
            (400, 'Bad request', isA<PlayRefused>()),
            (404, 'Not found', isA<PlayRefused>()),
            (502, 'Bad gateway', isA<ConnectionFailed>()),
          ]) {
        errors.clear();
        refuse = (_) => error(status, message);
        await playback.play(a);
        expect(errors.single, matcher, reason: '$status $message');
      }
    });

    test('that Spotify did not answer may have worked', () async {
      refuse = (_) => throw http.ClientException('Connection reset');
      await playback.play(a);
      expect(errors.single, isA<ConnectionFailed>());
      expect(plays(), hasLength(1));

      errors.clear();
      refuse = (_) {
        page.report(WebPlayerStateChanged(song('b')));
        throw http.ClientException('Connection reset');
      };
      await playback.play(b);
      expect(errors, isEmpty);
    });

    test('ends although the player shows nothing', () async {
      shows = (_) => null;
      await playback.play(a);
      expect(errors, isEmpty);
    });
  });

  group('a song in Liked Songs', () {
    PlayRequest likedSong(String id, int index) => PlayRequest.inContext(
      contextUri: liked,
      trackUri: 'spotify:track:$id',
      index: index,
      trackName: 'Song $id',
      queueUris: const <String>['spotify:track:a', 'spotify:track:b'],
      queueIndex: index,
    );

    test('plays from all of them', () async {
      await playback.play(likedSong('b', 1));
      expect(plays().single, contains('"context_uri":"$liked"'));
      await playback.play(likedSong('a', 0));
      expect(plays(), hasLength(2));
      expect(player().trackUri, 'spotify:track:a');
    });

    test('plays from the listed ones once Spotify refused', () async {
      refuse = (http.Request request) => request.body.contains('context_uri')
          ? error(400, 'Invalid context uri')
          : null;
      await playback.play(likedSong('b', 1));
      expect(plays(), hasLength(2));
      expect(plays().last, contains('"uris"'));
      await playback.play(likedSong('a', 0));
      expect(plays(), hasLength(3));
      expect(errors, isEmpty);
    });

    test('plays from the listed ones when another one started', () async {
      final WebPlayerState? Function(Map<String, Object?>) usual = shows;
      shows = (Map<String, Object?> body) => body.containsKey('context_uri')
          ? song('wrong', context: liked)
          : usual(body);
      await playback.play(likedSong('b', 1));
      expect(plays(), hasLength(2));
      expect(player().trackUri, 'spotify:track:b');
    });

    test('is not mistaken when the song before still reports', () async {
      await playback.play(likedSong('a', 0));
      final WebPlayerState? Function(Map<String, Object?>) usual = shows;
      shows = (Map<String, Object?> body) {
        page.report(
          WebPlayerStateChanged(song('a', context: liked, seconds: 9)),
        );
        return usual(body);
      };
      await playback.play(likedSong('b', 1));
      expect(plays(), hasLength(2));
      expect(player().trackUri, 'spotify:track:b');
    });
  });

  group('the buttons', () {
    setUpInFakeTime(() => unawaited(playback.play(a)));

    test('pause, resume, skip and seek', () async {
      await playback.togglePlayPause();
      page.report(WebPlayerStateChanged(song('a', paused: true)));
      await pass();
      await playback.togglePlayPause();
      await playback.skipNext();
      await playback.seek(const Duration(seconds: 50));
      expect(page.calls.skip(1), <String>[
        'pause',
        'resume',
        'next',
        'seek 50000',
      ]);
    });

    test('go back a track at its start, else to the start', () async {
      await playback.skipPrevious();
      await pass(const Duration(seconds: 4));
      await playback.skipPrevious();
      page.report(WebPlayerStateChanged(song('b', canSkipPrevious: false)));
      await pass();
      await playback.skipPrevious();
      expect(page.calls.skip(1), <String>['previous', 'seek 0', 'seek 0']);
    });

    test('report a playback failure soon after, and not later', () async {
      const WebPlayerFailed failed = WebPlayerFailed(WebPlayerError.playback);
      await playback.skipNext();
      page
        ..report(failed)
        ..report(failed);
      await pass(const Duration(minutes: 1));
      page.report(failed);
      await pass();
      expect(errors.single, isA<PlayRefused>());
    });
  });

  group('when another device takes over', () {
    test('the song stays, paused, and the app is told', () async {
      await playback.play(a);
      await pass(const Duration(seconds: 10));
      page.report(const WebPlayerStateChanged(null));
      await pass();
      expect(player().isPaused, isTrue);
      expect(player().position, const Duration(seconds: 10));
      expect(playback.hasItem, isFalse);
      expect(takeovers, 0);
      await pass(RotorPlayback.takeoverDelay);
      expect(takeovers, 1);
    });

    test('a short gap is not one', () async {
      await playback.play(a);
      page.report(const WebPlayerStateChanged(null));
      await pass(const Duration(milliseconds: 500));
      page.report(WebPlayerStateChanged(song('b')));
      await pass(const Duration(seconds: 5));
      expect(takeovers, 0);
    });

    test('play goes on from there, in the same place', () async {
      await playback.play(
        const PlayRequest.inContext(
          contextUri: 'spotify:playlist:p',
          trackUri: 'spotify:track:a',
          index: 0,
        ),
      );
      await pass(const Duration(seconds: 10));
      page.report(const WebPlayerStateChanged(null));
      await pass();
      await playback.togglePlayPause();
      expect(
        plays().last,
        '{"context_uri":"spotify:playlist:p",'
        '"offset":{"uri":"spotify:track:a"},"position_ms":10000}',
      );
    });

    test('play goes on in a list without a context', () async {
      await playback.play(
        const PlayRequest.trackList(<String>[
          'spotify:track:a',
          'spotify:track:b',
        ], index: 0),
      );
      page
        ..report(WebPlayerStateChanged(song('b', seconds: 7)))
        ..report(const WebPlayerStateChanged(null));
      await pass();
      await playback.togglePlayPause();
      expect(
        plays().last,
        '{"uris":["spotify:track:a","spotify:track:b"],'
        '"offset":{"position":1},"position_ms":7000}',
      );
    });
  });

  test('play with nothing known takes over what the account played', () async {
    await playback.togglePlayPause();
    expect(requests.single, '{"device_ids":["rotor-device"],"play":true}');
    expect(playback.hasItem, isTrue);
  });

  group('loading', () {
    test('is tried once more, then fails', () async {
      page.readyAs = null;
      final Future<void> played = playback.play(a);
      await pass();
      page.report(const WebPlayerFailed(WebPlayerError.start));
      await pass(RotorPlayback.reloadDelay * 1.5);
      expect(page.calls, <String>['load', 'load']);
      expect(connection(), PlaybackConnection.connecting);
      page.report(const WebPlayerFailed(WebPlayerError.start));
      await played;
      expect(errors.single, isA<ConnectionFailed>());
      expect(connection(), PlaybackConnection.disconnected);
    });

    test('that was slow to fail is not tried again', () async {
      page.readyAs = null;
      final Future<void> played = playback.play(a);
      await pass(const Duration(seconds: 25));
      page.report(const WebPlayerFailed(WebPlayerError.start));
      await played;
      expect(page.calls, <String>['load']);
    });

    test('without a good login refreshes it once, then says so', () async {
      page.readyAs = null;
      final Future<void> played = playback.play(a);
      await pass();
      page.report(const WebPlayerFailed(WebPlayerError.login));
      await pass();
      expect(page.calls, <String>['load', 'load']);
      page.report(const WebPlayerFailed(WebPlayerError.login));
      await played;
      expect(errors.single, isA<LoginNeeded>());
    });

    test('without Premium says so', () async {
      page.readyAs = null;
      final Future<void> played = playback.play(a);
      await pass();
      page.report(const WebPlayerFailed(WebPlayerError.account));
      await played;
      expect(errors.single, isA<PremiumRequired>());
    });

    test('without a bridge says so', () async {
      page.available = false;
      await playback.play(a);
      expect(errors.single, isA<PlaybackUnavailable>());
    });

    test('ahead of a command fails silently', () async {
      page.available = false;
      await playback.load();
      expect(errors, isEmpty);
    });
  });

  group('when the system ends the page', () {
    test('in front, it loads and plays on', () async {
      await playback.play(a);
      await pass(const Duration(seconds: 10));
      page.report(const WebPlayerEnded());
      await pass(const Duration(seconds: 1));
      expect(page.calls, <String>['load', 'load']);
      expect(plays().last, '{"uris":["spotify:track:a"],"position_ms":10000}');
    });

    test('while paused, it loads and stays paused', () async {
      await playback.play(a);
      page.report(WebPlayerStateChanged(song('a', paused: true)));
      await pass(const Duration(seconds: 10));
      page.report(const WebPlayerEnded());
      await pass(const Duration(seconds: 1));
      expect(page.calls, <String>['load', 'load']);
      expect(plays(), hasLength(1));
    });

    test('in the background, it loads on return and stays paused', () async {
      await playback.play(a);
      inForeground.value = false;
      page.report(const WebPlayerEnded());
      await pass(const Duration(minutes: 5));
      expect(page.calls, <String>['load']);
      expect(player().isPaused, isTrue);
      inForeground.value = true;
      await pass(const Duration(seconds: 1));
      expect(page.calls, <String>['load', 'load']);
      expect(plays(), hasLength(1));
      expect(connection(), PlaybackConnection.connected);
    });

    test('told only after the return, it stays paused too', () async {
      await playback.play(a);
      inForeground.value = false;
      await pass(const Duration(minutes: 5));
      inForeground.value = true;
      await pass();
      page.report(const WebPlayerEnded());
      await pass(const Duration(seconds: 1));
      expect(page.calls, <String>['load', 'load']);
      expect(plays(), hasLength(1));
    });

    test('while a selection starts, it starts on the new one', () async {
      shows = (_) => null;
      final Future<void> played = playback.play(a);
      await pass(const Duration(seconds: 1));
      page.report(const WebPlayerEnded());
      await played;
      expect(page.calls, <String>['load', 'load']);
      expect(plays(), hasLength(2));
    });

    test('while it loads, it loads once more', () async {
      page.readyAs = null;
      unawaited(playback.load());
      await pass();
      page
        ..report(const WebPlayerEnded())
        ..readyAs = 'new-device';
      await pass(RotorPlayback.reloadDelay * 2);
      expect(page.calls, <String>['load', 'load']);
      expect(playback.deviceId, 'new-device');
    });
  });

  group('after being offline', () {
    Future<void> goOffline() async {
      await playback.play(a);
      page.report(const WebPlayerNotReady());
      await pass(const Duration(seconds: 10));
    }

    test('a selection waits a moment, then fails', () async {
      await goOffline();
      await playback.play(b);
      expect(errors.single, isA<ConnectionFailed>());
      expect(page.calls, <String>['load']);
      expect(plays(), hasLength(1));
    });

    test('a device Spotify still knows is kept', () async {
      await goOffline();
      page
        ..report(const WebPlayerReady('rotor-device'))
        ..report(WebPlayerStateChanged(song('a', paused: true)));
      await pass(const Duration(minutes: 10));
      expect(requests.where((String r) => r == '/devices'), hasLength(1));
      expect(page.calls, <String>['load']);
    });

    test('a lost one is replaced at once while paused', () async {
      await goOffline();
      listed = <String>[];
      page
        ..report(const WebPlayerReady('rotor-device'))
        ..report(WebPlayerStateChanged(song('a', paused: true)));
      await pass(const Duration(seconds: 5));
      expect(page.calls, <String>['load', 'load']);
      expect(plays(), hasLength(1));
    });

    test('a lost one is left alone while it plays, then plays on', () async {
      await goOffline();
      listed = <String>[];
      page.report(const WebPlayerReady('rotor-device'));
      await pass(const Duration(minutes: 2));
      expect(page.calls, <String>['load']);
      await pass(const Duration(minutes: 1, seconds: 10));
      expect(page.calls, <String>['load', 'load']);
      expect(plays().last, contains('"position_ms":180000'));
    });
  });

  test('unloading stops everything and forgets', () async {
    await playback.play(a);
    await playback.unload();
    expect(page.calls, <String>['load', 'unload']);
    expect(playback.state.value, const PlaybackState());
    inForeground
      ..value = false
      ..value = true;
    await pass(const Duration(minutes: 1));
    expect(page.calls, hasLength(2));
  });

  test('unloading ends a selection that is starting', () async {
    page.readyAs = null;
    final Future<void> played = playback.play(a);
    await pass();
    await playback.unload();
    await played;
    page.readyAs = 'rotor-device';
    await playback.load();
    expect(requests, isEmpty);
    expect(errors, isEmpty);
  });

  test('covers come from their web address', () async {
    expect(
      utf8.decode((await playback.fetchImage('https://example.com/a'))!),
      'https://example.com/a',
    );
  });
}
