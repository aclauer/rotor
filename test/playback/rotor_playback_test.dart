import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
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
  bool? shuffling,
  bool canSkipPrevious = true,
  String? originalUri,
  String? next,
  String? previous,
}) => WebPlayerState(
  nextUri: next == null ? null : 'spotify:track:$next',
  previousUri: previous == null ? null : 'spotify:track:$previous',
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
  isShuffling: shuffling,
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

  List<String> sentPlays() => plays();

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
        timeout: RotorPlayback.playTimeout,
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

  int loads() => page.calls.where((String call) => call == 'load').length;

  const PlayRequest a = PlayRequest.track('spotify:track:a');
  const PlayRequest b = PlayRequest.track('spotify:track:b');

  group('going on by itself', () {
    const PlayTrackList list = PlayTrackList(<String>[
      'spotify:track:a',
      'spotify:track:s0',
      'spotify:track:s1',
    ], index: 1);

    /// Plays a song, then goes on with [list], whose request hangs until the
    /// returned gate completes.
    Future<(Completer<void>, Future<bool>)> goOn() async {
      await playback.play(a);
      await pass(const Duration(seconds: 2));
      requests.clear();
      final Completer<void> gate = Completer<void>();
      refuse = (http.Request request) async {
        if (request.url.path.endsWith('/play') &&
            request.body.contains('track:s1')) {
          await gate.future;
        }
        return null;
      };
      final Future<bool> plays = playback.goOn(list, isWanted: () => true);
      await pass(const Duration(milliseconds: 100));
      expect(sentPlays(), hasLength(1));
      page.calls.clear();
      return (gate, plays);
    }

    test('plays the list, and tells of no takeover while it changes', () async {
      final (Completer<void> gate, Future<bool> plays) = await goOn();
      page.report(const WebPlayerStateChanged(null));
      await pass(const Duration(seconds: 3));
      expect(takeovers, 0);
      gate.complete();

      expect(await plays, isTrue);
      await pass(const Duration(seconds: 10));
      expect(player().trackUri, 'spotify:track:s0');
      expect(player().isPaused, isFalse);
      expect(takeovers, 0);
      expect(page.calls, isEmpty);
      expect(errors, isEmpty);
    });

    test('a pause does not wait for it, and holds when Spotify takes the '
        'list after all', () async {
      final (Completer<void> gate, Future<bool> plays) = await goOn();
      unawaited(playback.togglePlayPause());
      await pass();
      expect(page.calls, <String>['pause']);
      page.report(WebPlayerStateChanged(song('a', paused: true)));

      await pass(const Duration(seconds: 1));
      gate.complete();
      await plays;
      await pass(const Duration(seconds: 1));
      expect(page.calls, <String>['pause', 'pause']);
    });

    test('a pause between the answer and the list holds too', () async {
      final (Completer<void> gate, Future<bool> plays) = await goOn();
      shows = (_) => null;
      gate.complete();
      expect(await plays, isTrue);
      await playback.togglePlayPause();
      page.report(WebPlayerStateChanged(song('s0')));
      await pass();
      expect(page.calls, <String>['pause', 'pause']);

      // Playing on is the user's again.
      page.report(WebPlayerStateChanged(song('s0', paused: true)));
      await pass();
      await playback.togglePlayPause();
      page.report(WebPlayerStateChanged(song('s0', seconds: 1)));
      await pass(const Duration(seconds: 10));
      expect(page.calls, <String>['pause', 'pause', 'resume']);
    });

    test('a chosen song does not wait for it, and plays again when Spotify '
        'takes the list after it', () async {
      final (Completer<void> gate, Future<bool> plays) = await goOn();
      final DateTime chosenAt = clock.now();
      await playback.play(b);
      expect(clock.now().difference(chosenAt).inSeconds, 0);
      expect(player().trackUri, 'spotify:track:b');
      expect(sentPlays(), hasLength(2));

      gate.complete();
      await plays;
      await pass(const Duration(seconds: 10));
      expect(sentPlays(), hasLength(3));
      expect(sentPlays().last, contains('spotify:track:b'));
      expect(player().trackUri, 'spotify:track:b');
      expect(errors, isEmpty);
    });

    test('a second ⏯ after a pause means play, and the list plays', () async {
      final (Completer<void> gate, Future<bool> plays) = await goOn();
      await playback.togglePlayPause();
      page.report(WebPlayerStateChanged(song('a', seconds: 2, paused: true)));
      await pass(const Duration(seconds: 1));
      await playback.togglePlayPause();
      page.report(WebPlayerStateChanged(song('a', seconds: 2)));
      await pass(const Duration(seconds: 1));
      expect(page.calls, <String>['pause', 'resume']);

      gate.complete();
      await plays;
      await pass(const Duration(seconds: 10));
      expect(page.calls, <String>['pause', 'resume']);
      expect(player().trackUri, 'spotify:track:s0');
      expect(player().isPaused, isFalse);
    });

    test('a chosen song the user paused stays paused', () async {
      final (Completer<void> gate, Future<bool> plays) = await goOn();
      await playback.play(b);
      await playback.togglePlayPause();
      page.report(WebPlayerStateChanged(song('b', seconds: 1, paused: true)));
      await pass(const Duration(seconds: 1));
      final int sent = sentPlays().length;
      gate.complete();
      await plays;
      await pass(const Duration(seconds: 10));

      expect(sentPlays(), hasLength(sent));
      expect(page.calls, <String>['pause', 'pause']);
    });

    test('a song reached with ⏭ since plays on, not the one chosen '
        'first', () async {
      final (Completer<void> gate, Future<bool> plays) = await goOn();
      await playback.play(
        const PlayRequest.trackList(<String>[
          'spotify:track:b',
          'spotify:track:c',
        ], index: 0),
      );
      await playback.skipNext();
      page.report(WebPlayerStateChanged(song('c')));
      await pass(const Duration(seconds: 1));
      gate.complete();
      await plays;
      await pass(const Duration(seconds: 10));

      expect(player().trackUri, 'spotify:track:c');
      expect(
        sentPlays().last,
        '{"uris":["spotify:track:b","spotify:track:c"],'
        '"offset":{"position":1},"position_ms":1000}',
      );
    });

    test('a song reached with ⏭ alone plays on too', () async {
      final (Completer<void> gate, Future<bool> plays) = await goOn();
      await playback.skipNext();
      page.report(WebPlayerStateChanged(song('c', context: 'spotify:album:x')));
      await pass(const Duration(seconds: 1));
      gate.complete();
      await plays;
      await pass(const Duration(seconds: 10));

      expect(player().trackUri, 'spotify:track:c');
      expect(sentPlays().last, contains('spotify:album:x'));
    });

    test('once it is over, the list showing again changes nothing', () async {
      final (Completer<void> gate, Future<bool> plays) = await goOn();
      gate.complete();
      await plays;
      await playback.play(b);
      await pass(const Duration(seconds: 10));
      requests.clear();
      page.report(WebPlayerStateChanged(song('s0')));
      await pass(const Duration(seconds: 10));
      expect(requests, isEmpty);
    });
  });

  group('a selection', () {
    test('loads the player and plays on it, once it shows', () async {
      await playback.play(a);
      expect(page.calls, <String>['load']);
      expect(beforeLoads, 1);
      // From its start, whatever Spotify last had of the same song.
      expect(plays(), <String>['{"uris":["spotify:track:a"],"position_ms":0}']);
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

    test('whose new player fails too says so, and shows paused', () async {
      await playback.play(a);
      refuse = (_) {
        page.readyAs = null;
        return error(404, 'Device not found');
      };
      final Future<void> played = playback.play(b);
      for (int i = 0; i < 2; i++) {
        await pass(const Duration(seconds: 4));
        page.report(const WebPlayerFailed(WebPlayerError.start));
      }
      await played;
      expect(errors.single, isA<ConnectionFailed>());
      expect(connection(), PlaybackConnection.disconnected);
      expect(player().isPaused, isTrue);
    });

    test('says why it failed', () async {
      for (final (int status, String message, Matcher matcher)
          in <(int, String, Matcher)>[
            (403, 'Premium required', isA<PremiumRequired>()),
            (403, 'Insufficient client scope', isA<LoginNeeded>()),
            (400, 'Bad request', isA<PlayRefused>()),
            (404, 'Not found', isA<PlayRefused>()),
            (429, 'Too many requests', isA<SpotifyBusy>()),
            (502, 'Bad gateway', isA<ConnectionFailed>()),
          ]) {
        errors.clear();
        refuse = (_) => error(status, message);
        await playback.play(a);
        expect(errors.single, matcher, reason: '$status $message');
      }
    });

    test('that worked despite a server error is not sent again', () async {
      refuse = (_) {
        Timer(
          const Duration(milliseconds: 200),
          () => page.report(WebPlayerStateChanged(song('a'))),
        );
        return error(502, 'Bad gateway');
      };
      await playback.play(a);
      expect(plays(), hasLength(1));
      expect(errors, isEmpty);
    });

    test('that Spotify did not answer may have worked', () async {
      refuse = (_) => throw http.ClientException('Connection reset');
      await playback.play(a);
      expect(errors.single, isA<ConnectionFailed>());
      // Nothing showed, so it was sent once more.
      expect(plays(), hasLength(2));

      errors.clear();
      refuse = (_) {
        page.report(WebPlayerStateChanged(song('b')));
        throw http.ClientException('Connection reset');
      };
      await playback.play(b);
      expect(plays(), hasLength(3));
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

    test('plays from the listed ones when Spotify refuses', () async {
      refuse = (http.Request request) => request.body.contains('context_uri')
          ? error(400, 'Invalid context uri')
          : null;
      await playback.play(likedSong('b', 1));
      expect(plays(), hasLength(2));
      expect(plays().last, contains('"uris"'));
      // Tried once more, then no longer.
      await playback.play(likedSong('a', 0));
      expect(plays(), hasLength(4));
      await playback.play(likedSong('b', 1));
      expect(plays(), hasLength(5));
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
      // One strike doesn't turn it off.
      shows = usual;
      await playback.play(likedSong('a', 0));
      expect(plays().last, contains('context_uri'));
    });

    test('plays from the listed ones when nothing started', () async {
      final WebPlayerState? Function(Map<String, Object?>) usual = shows;
      shows = (Map<String, Object?> body) =>
          body.containsKey('context_uri') ? null : usual(body);
      await playback.play(likedSong('b', 1));
      expect(plays(), hasLength(2));
      expect(player().trackUri, 'spotify:track:b');
    });

    test('chosen quickly after another keeps the collection', () async {
      final WebPlayerState? Function(Map<String, Object?>) usual = shows;
      final Completer<http.Response?> first = Completer<http.Response?>();
      refuse = (http.Request request) =>
          request.url.path.endsWith('/play') ? first.future : null;
      unawaited(playback.play(likedSong('a', 0)));
      await pass(const Duration(milliseconds: 100));
      refuse = (_) => null;
      // The first song shows for a while after Spotify took the second.
      shows = (Map<String, Object?> body) {
        if ('${body['offset']}'.contains('track:b')) {
          Timer(
            const Duration(milliseconds: 100),
            () => page.report(WebPlayerStateChanged(song('a', context: liked))),
          );
          Timer(
            const Duration(seconds: 3),
            () => page.report(WebPlayerStateChanged(usual(body))),
          );
        }
        return null;
      };
      final Future<void> second = playback.play(likedSong('b', 1));
      first.complete(null);
      await second;
      expect(player().trackUri, 'spotify:track:b');
      expect(
        plays().where((String play) => !play.contains('context_uri')),
        isEmpty,
      );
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

  test('tells whether it shuffles, also once it stopped', () async {
    await playback.play(a);
    expect(player().isShuffling, isNull);
    page.report(WebPlayerStateChanged(song('a', shuffling: true)));
    await pass();
    expect(player().isShuffling, isTrue);
    page.report(const WebPlayerStateChanged(null));
    await pass();
    expect(player().isPaused, isTrue);
    expect(player().isShuffling, isTrue);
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

    test('pause and play again when pressed twice quickly', () async {
      await Future.wait(<Future<void>>[
        playback.togglePlayPause(),
        playback.togglePlayPause(),
      ]);
      expect(page.calls.skip(1), <String>['pause', 'resume']);
    });

    test('pause never starts music, even with the player gone', () async {
      await pass(const Duration(seconds: 1));
      page.answerNotReady = true;
      await playback.togglePlayPause();
      await pass(const Duration(seconds: 10));
      expect(plays(), hasLength(1));
      expect(errors, isEmpty);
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

    test('seeking moves where play goes on, and starts nothing', () async {
      await playback.play(a);
      page.report(const WebPlayerStateChanged(null));
      await pass();
      await playback.seek(const Duration(seconds: 70));
      expect(player().position, const Duration(seconds: 70));
      expect(player().isPaused, isTrue);
      expect(plays(), hasLength(1));
      await playback.togglePlayPause();
      expect(plays().last, contains('"position_ms":70000'));
    });

    test('skipping plays the song after or before', () async {
      for (final bool next in <bool>[true, false]) {
        await playback.play(next ? a : b);
        page.report(
          WebPlayerStateChanged(
            song('c', context: 'spotify:album:x', next: 'n', previous: 'p'),
          ),
        );
        await pass();
        page.report(const WebPlayerStateChanged(null));
        await pass();
        await (next ? playback.skipNext() : playback.skipPrevious());
        expect(
          plays().last,
          '{"context_uri":"spotify:album:x",'
          '"offset":{"uri":"spotify:track:${next ? 'n' : 'p'}"},'
          '"position_ms":0}',
        );
      }
    });

    test('the song plays on its own if its album is refused', () async {
      await playback.play(a);
      page
        ..report(
          WebPlayerStateChanged(
            song('c', context: 'spotify:album:x', next: 'n'),
          ),
        )
        ..report(const WebPlayerStateChanged(null));
      await pass();
      requests.clear();
      refuse = (http.Request request) =>
          request.body.contains('context_uri') ? error(400, 'No') : null;
      await playback.skipNext();
      expect(plays(), <String>[
        '{"context_uri":"spotify:album:x",'
            '"offset":{"uri":"spotify:track:n"},"position_ms":0}',
        '{"uris":["spotify:track:n"],"position_ms":0}',
      ]);
    });

    test('does not count while a selection starts', () async {
      await playback.play(a);
      shows = (_) {
        page.report(const WebPlayerStateChanged(null));
        return null;
      };
      unawaited(playback.play(b));
      await pass(const Duration(seconds: 3));
      expect(takeovers, 0);
      page.report(WebPlayerStateChanged(song('b')));
      await pass(const Duration(seconds: 5));
      expect(takeovers, 0);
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

    test('that gets ready after all is not tried again', () async {
      page.readyAs = null;
      unawaited(playback.play(a));
      await pass();
      page.report(const WebPlayerFailed(WebPlayerError.start));
      await pass(const Duration(seconds: 1));
      page.report(const WebPlayerReady('late-device'));
      await pass(const Duration(seconds: 10));
      expect(loads(), 1);
      expect(devices.last, 'late-device');
      expect(errors, isEmpty);
    });

    test('that failed for good does not load later', () async {
      page.readyAs = null;
      final Future<void> played = playback.play(a);
      await pass();
      page
        ..report(const WebPlayerFailed(WebPlayerError.start))
        ..report(const WebPlayerFailed(WebPlayerError.account));
      await played;
      await pass(const Duration(minutes: 1));
      expect(errors.single, isA<PremiumRequired>());
      expect(loads(), 1);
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

    test('just after a pause, it stays paused', () async {
      await playback.play(a);
      await pass(const Duration(seconds: 10));
      unawaited(playback.togglePlayPause());
      page.report(const WebPlayerEnded());
      await pass(const Duration(seconds: 5));
      expect(loads(), 2);
      expect(plays(), hasLength(1));
      await playback.togglePlayPause();
      expect(plays(), hasLength(2));
    });

    test('during a call or another app, it stays paused', () async {
      await playback.play(a);
      await pass(const Duration(seconds: 10));
      page
        ..soundInUse = true
        ..report(const WebPlayerEnded());
      await pass(const Duration(seconds: 5));
      expect(loads(), 2);
      expect(plays(), hasLength(1));
    });

    test('it plays on once the sound of the page before is gone', () async {
      await playback.play(a);
      await pass(const Duration(seconds: 10));
      page
        ..soundInUse = true
        ..report(const WebPlayerEnded());
      await pass(const Duration(seconds: 1));
      page.soundInUse = false;
      expect(plays(), hasLength(1));
      await pass(const Duration(seconds: 2));
      expect(plays(), hasLength(2));
    });

    test('it shows paused meanwhile, and a press then decides', () async {
      await playback.play(a);
      await pass(const Duration(seconds: 10));
      page.readyAs = null;
      page.report(const WebPlayerEnded());
      await pass();
      expect(player().isPaused, isTrue);
      unawaited(playback.play(b));
      await pass(const Duration(seconds: 1));
      page.report(const WebPlayerReady('new-device'));
      await pass(const Duration(seconds: 1));
      expect(plays(), hasLength(2));
      expect(player().trackUri, 'spotify:track:b');
    });

    test('again and again, it stops loading by itself', () async {
      await playback.play(a);
      for (int i = 0; i < 5; i++) {
        await pass(const Duration(seconds: 5));
        page.report(const WebPlayerEnded());
      }
      await pass(const Duration(minutes: 1));
      expect(loads(), 2);
      expect(plays(), hasLength(2));
      expect(connection(), PlaybackConnection.disconnected);

      // A press loads it, and music that plays on earns another try.
      await playback.togglePlayPause();
      expect(loads(), 3);
      await pass(RotorPlayback.provenAfter * 2);
      page.report(const WebPlayerEnded());
      await pass(const Duration(seconds: 1));
      expect(loads(), 4);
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
      await pass(const Duration(minutes: 1));
      inForeground.value = true;
      await pass();
      page.report(const WebPlayerEnded());
      await pass(const Duration(seconds: 1));
      expect(page.calls, <String>['load', 'load']);
      expect(plays(), hasLength(1));
    });

    test('each time a selection starts, that fails', () async {
      shows = (_) {
        Timer(
          const Duration(milliseconds: 100),
          () => page.report(const WebPlayerEnded()),
        );
        return null;
      };
      await playback.play(a);
      expect(loads(), 2);
      expect(errors.single, isA<ConnectionFailed>());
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

  group('when Spotify drops the device of a silent player', () {
    // What Spotify answers about a device that isn't there.
    http.Response? dropped(http.Request request) =>
        request.url.queryParameters['device_id'] == 'rotor-device'
        ? error(404, 'Device not found')
        : null;

    Future<void> pauseAndDrop() async {
      await playback.play(a);
      page
        ..report(WebPlayerStateChanged(song('a', seconds: 5)))
        ..report(WebPlayerStateChanged(song('a', seconds: 5, paused: true)))
        ..readyAs = 'new-device';
      await pass(const Duration(seconds: 1));
      requests.clear();
      devices.clear();
      refuse = dropped;
      listed = <String>['phone'];
    }

    Future<void> beAway(Duration time) async {
      inForeground.value = false;
      await pass(time);
      inForeground.value = true;
      await pass(const Duration(seconds: 1));
    }

    test('a selection loads another at once', () async {
      await pauseAndDrop();
      final Stopwatch waited = clock.stopwatch()..start();
      await playback.play(b);
      expect(loads(), 2);
      expect(plays(), hasLength(2));
      expect(devices, <String>['rotor-device', 'new-device']);
      expect(waited.elapsed, lessThan(RotorPlayback.deviceRetries.first));
      expect(player().trackUri, 'spotify:track:b');
      expect(errors, isEmpty);
    });

    test('pressing again keeps the one new player, and plays the last '
        'song', () async {
      await pauseAndDrop();
      page.readyAs = null;
      final Future<void> first = playback.play(b);
      for (final String id in <String>['c', 'd', 'e']) {
        await pass(const Duration(milliseconds: 700));
        unawaited(playback.play(PlayRequest.track('spotify:track:$id')));
      }
      page.report(const WebPlayerReady('new-device'));
      await first;
      expect(loads(), 2);
      expect(plays(), hasLength(2));
      expect(player().trackUri, 'spotify:track:e');
      expect(errors, isEmpty);
    });

    test('a return after a while replaces it, and starts nothing', () async {
      await pauseAndDrop();
      await beAway(RotorPlayback.checksAfter);
      expect(requests, <String>['/devices']);
      expect(loads(), 2);
      expect(player().isPaused, isTrue);
      expect(connection(), PlaybackConnection.connected);
      expect(takeovers, 0);

      await playback.togglePlayPause();
      expect(plays(), <String>[
        '{"uris":["spotify:track:a"],"position_ms":5000}',
      ]);
      expect(devices.last, 'new-device');
    });

    test('a button waits for the check', () async {
      await pauseAndDrop();
      final Completer<http.Response?> answered = Completer<http.Response?>();
      refuse = (http.Request request) =>
          request.url.path.endsWith('/devices') ? answered.future : null;
      await beAway(RotorPlayback.checksAfter);
      final Future<void> pressed = playback.togglePlayPause();
      await pass(const Duration(milliseconds: 100));
      expect(page.calls, isNot(contains('resume')));
      answered.complete(null);
      await pressed;
      expect(page.calls, isNot(contains('resume')));
      expect(devices.last, 'new-device');
    });

    test('a selection does not wait for the check', () async {
      await pauseAndDrop();
      refuse = (http.Request request) => request.url.path.endsWith('/devices')
          ? Completer<http.Response?>().future
          : dropped(request);
      await beAway(RotorPlayback.checksAfter);
      await playback.play(b);
      await pass(const Duration(minutes: 1));
      expect(loads(), 2);
      expect(player().trackUri, 'spotify:track:b');
    });

    test('one that is still listed, or not known to be gone, stays', () async {
      await pauseAndDrop();
      listed = null;
      await beAway(RotorPlayback.checksAfter);
      refuse = (_) => throw http.ClientException('No network');
      await beAway(RotorPlayback.checksAfter);
      expect(requests, <String>['/devices', '/devices']);
      expect(loads(), 1);
      await playback.togglePlayPause();
      expect(page.calls.last, 'resume');
    });

    test('a short time away, or music, asks nothing', () async {
      await pauseAndDrop();
      await beAway(RotorPlayback.checksAfter - const Duration(seconds: 1));
      page.report(WebPlayerStateChanged(song('a', seconds: 5)));
      await beAway(RotorPlayback.checksAfter);
      expect(requests, isEmpty);
      expect(loads(), 1);
    });
  });

  test('pressing again does not make a device that stays unknown take '
      'longer', () async {
    refuse = (http.Request request) {
      if (request.url.queryParameters['device_id'] == 'rotor-device') {
        page.readyAs = 'new-device';
        return error(404, 'Device not found');
      }
      return null;
    };
    final Stopwatch waited = clock.stopwatch()..start();
    final Future<void> first = playback.play(a);
    // More often than the longest wait between two tries.
    for (int i = 0; i < 3; i++) {
      await pass(const Duration(milliseconds: 900));
      unawaited(playback.play(a));
    }
    await first;
    final Duration waits = RotorPlayback.deviceRetries.reduce(
      (Duration one, Duration two) => one + two,
    );
    expect(waited.elapsed, lessThan(waits + const Duration(milliseconds: 200)));
    expect(loads(), 2);
    expect(player().trackUri, 'spotify:track:a');
    expect(errors, isEmpty);
  });

  group('after being offline', () {
    Future<void> goOffline() async {
      await playback.play(a);
      page.report(const WebPlayerNotReady());
      await pass(const Duration(seconds: 10));
    }

    test('a selection waits a moment, then fails', () async {
      await goOffline();
      refuse = (_) => throw http.ClientException('No network');
      await playback.play(b);
      expect(errors.single, isA<ConnectionFailed>());
      expect(page.calls, <String>['load']);
      expect(plays(), hasLength(1));
    });

    test('and used again from the lock screen, it is left alone', () async {
      await playback.play(a);
      inForeground.value = false;
      page
        ..report(const WebPlayerNotReady())
        ..report(const WebPlayerReady('rotor-device'));
      await pass();
      page.report(WebPlayerStateChanged(song('a', paused: true, seconds: 5)));
      await pass(const Duration(seconds: 5));
      page.report(WebPlayerStateChanged(song('a', seconds: 5)));
      await pass(const Duration(seconds: 5));
      inForeground.value = true;
      await pass(const Duration(seconds: 5));
      expect(loads(), 1);
      expect(player().isPaused, isFalse);
      expect(connection(), PlaybackConnection.connected);
    });

    test('once another song loaded, a pause replaces nothing', () async {
      await goOffline();
      page
        ..report(const WebPlayerReady('rotor-device'))
        ..report(WebPlayerStateChanged(song('b')))
        ..report(WebPlayerStateChanged(song('b', paused: true)));
      await pass(const Duration(seconds: 5));
      expect(loads(), 1);
    });

    test('unloading while a selection waits loads nothing', () async {
      await goOffline();
      final Future<void> played = playback.play(b);
      await pass(const Duration(seconds: 1));
      await playback.unload();
      await played;
      await pass(const Duration(minutes: 1));
      expect(page.calls, <String>['load', 'unload']);
      expect(errors, isEmpty);
    });

    test('a selection does not wait long for Spotify to answer', () async {
      await goOffline();
      refuse = (_) => Completer<http.Response?>().future;
      final Stopwatch waited = clock.stopwatch()..start();
      await playback.play(b);
      expect(waited.elapsed, RotorPlayback.onlineTimeout * 2);
      expect(errors.single, isA<ConnectionFailed>());
    });

    test('that the page missed the end of, a press loads another', () async {
      await goOffline();
      await playback.play(b);
      expect(loads(), 2);
      expect(player().trackUri, 'spotify:track:b');
      expect(errors, isEmpty);
    });

    test('while paused, the player is replaced at once', () async {
      await playback.play(a);
      page
        ..report(WebPlayerStateChanged(song('a', paused: true)))
        ..report(const WebPlayerNotReady());
      await pass(const Duration(seconds: 10));
      page.report(const WebPlayerReady('rotor-device'));
      await pass(const Duration(seconds: 1));
      expect(loads(), 2);
      expect(plays(), hasLength(1));
      await playback.togglePlayPause();
      expect(plays(), hasLength(2));
    });

    test('in the background, it is replaced on return', () async {
      await playback.play(a);
      page.report(WebPlayerStateChanged(song('a', paused: true)));
      inForeground.value = false;
      page
        ..report(const WebPlayerNotReady())
        ..report(const WebPlayerReady('rotor-device'));
      await pass(const Duration(minutes: 1));
      expect(loads(), 1);
      inForeground.value = true;
      await pass(const Duration(seconds: 1));
      expect(loads(), 2);
    });

    test('music from the buffer is left alone, then plays on', () async {
      shows = (_) => song('a', context: 'spotify:album:x', next: 'n');
      await goOffline();
      page.report(const WebPlayerReady('rotor-device'));
      await pass(const Duration(minutes: 2));
      expect(loads(), 1);
      await pass(const Duration(minutes: 1, seconds: 10));
      expect(loads(), 2);
      expect(plays().last, contains('"uri":"spotify:track:n"'));
    });

    test('music that goes on by itself is left alone', () async {
      await goOffline();
      page.report(const WebPlayerReady('rotor-device'));
      await pass(const Duration(minutes: 2, seconds: 50));
      page.report(WebPlayerStateChanged(song('b')));
      await pass(const Duration(minutes: 2));
      expect(loads(), 1);
      expect(plays(), hasLength(1));
    });
  });

  test('the last song that ended is not started again', () async {
    await playback.play(a);
    await pass(const Duration(minutes: 5));
    expect(plays(), hasLength(1));
    expect(player().isPaused, isTrue);
    expect(player().position, player().duration);
  });

  test('music that stopped while the app was away stays paused', () async {
    shows = (_) => song('a', context: 'spotify:album:x', next: 'n');
    await playback.play(a);
    inForeground.value = false;
    await pass(const Duration(minutes: 3, seconds: 9));
    inForeground.value = true;
    await pass(const Duration(seconds: 20));
    expect(loads(), 2);
    expect(plays(), hasLength(1));
    expect(player().isPaused, isTrue);
  });

  test('music stuck while loading plays on in a new player', () async {
    await playback.play(a);
    page.report(WebPlayerStateChanged(song('b', loading: true)));
    await pass(RotorPlayback.stuckAfter * 1.5);
    expect(loads(), 2);
    expect(plays().last, contains('spotify:track:b'));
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

  test('a button waiting while the player unloads does nothing', () async {
    page.readyAs = null;
    unawaited(playback.play(a));
    await pass();
    unawaited(playback.skipNext());
    unawaited(playback.togglePlayPause());
    unawaited(playback.seek(const Duration(seconds: 5)));
    await playback.unload();
    page.readyAs = 'rotor-device';
    await pass(const Duration(minutes: 1));
    expect(page.calls, <String>['load', 'unload']);
    expect(requests, isEmpty);
    expect(errors, isEmpty);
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
