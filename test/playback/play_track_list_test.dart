import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart' hide test;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/now_playing/up_next_jump.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/spotify_playback.dart';
import 'package:rotor/src/playback/spotify_remote.dart';
import 'package:rotor/src/playback/spotify_web_player.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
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

  /// When set with [hangOn], the first request whose call starts with
  /// [hangOn] waits for it before answering.
  Completer<void>? hangMatching;
  String? hangOn;

  Future<http.Response> handle(http.Request request) async {
    final Uri url = request.url;
    final String query = url.query.isEmpty ? '' : '?${url.query}';
    final String body = request.body.isEmpty ? '' : ' ${request.body}';
    calls.add('${request.method} ${url.path}$query$body');
    final Completer<void>? hang = hangNext;
    hangNext = null;
    await hang?.future;
    final String? prefix = hangOn;
    if (prefix != null && calls.last.startsWith(prefix)) {
      hangOn = null;
      await hangMatching?.future;
    }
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
  // On the active device, with no device ID.
  const String activePlayUrl = 'PUT /v1/me/player/play';
  const String activeShuffleOff = 'PUT /v1/me/player/shuffle?state=false';
  const PlayRequest list = PlayRequest.trackList(<String>[
    'spotify:track:a',
    'spotify:track:b',
    'spotify:track:c',
  ], index: 1);
  const String listBody =
      '{"uris":["spotify:track:a","spotify:track:b","spotify:track:c"],'
      '"offset":{"position":1}}';
  const PlayRequest otherList = PlayRequest.trackList(<String>[
    'spotify:track:d',
    'spotify:track:e',
  ], index: 0);
  const String otherListBody =
      '{"uris":["spotify:track:d","spotify:track:e"],"offset":{"position":0}}';

  /// Lets fake time run until [done] holds.
  Future<void> until(bool Function() done) async {
    while (!done()) {
      await Future<void>.delayed(Duration.zero);
    }
  }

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
      // The retry comes after the answer, on its own.
      await until(() => spotify.calls.length == 3);

      expect(path, WebPlayPath.cachedDevice);
      expect(spotify.calls, <String>[
        shuffleOff,
        '$playUrl $listBody',
        shuffleOff,
      ]);
    });

    test('on the active device, sends no device ID and needs no saved '
        'phone', () async {
      final WebPlayPath? path = await player.play(list, onActiveDevice: true);

      expect(path, WebPlayPath.activeDevice);
      expect(spotify.calls, <String>[
        activeShuffleOff,
        '$activePlayUrl $listBody',
      ]);
    });

    test('on the active device, waits for the shuffle retry before '
        'answering', () async {
      spotify.shuffleStatus = 403;

      final WebPlayPath? path = await player.play(list, onActiveDevice: true);

      expect(path, WebPlayPath.activeDevice);
      // Already sent when the play answers.
      expect(spotify.calls, <String>[
        activeShuffleOff,
        '$activePlayUrl $listBody',
        activeShuffleOff,
      ]);
    });

    test('on the active device, a 404 plays nothing and looks nothing '
        'up', () async {
      await devices.remember('phone-1', 'Phone');
      spotify.playStatus = 404;

      final WebPlayPath? path = await player.play(list, onActiveDevice: true);

      expect(path, isNull);
      expect(spotify.calls, <String>[
        activeShuffleOff,
        '$activePlayUrl $listBody',
      ]);
      expect(devices.id, 'phone-1');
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

    /// Connects App Remote through a first play, then forgets the calls.
    Future<void> connect() async {
      await devices.remember('phone-1', 'Phone');
      await playback.play(const PlayRequest.track('spotify:track:x'));
      expect(playback.state.value.connection, PlaybackConnection.connected);
      spotify.calls.clear();
      remote.calls.clear();
    }

    test('while connected, plays a list through the Web API on the active '
        'device', () async {
      await connect();

      await playback.play(list);

      expect(spotify.calls, <String>[
        activeShuffleOff,
        '$activePlayUrl $listBody',
      ]);
      // Nothing more through App Remote, which is still connected.
      expect(remote.calls, isEmpty);
      expect(playback.state.value.connection, PlaybackConnection.connected);
      expect(errors, isEmpty);
    });

    group('going on by itself', () {
      test('plays on the active device, through the Web API only', () async {
        await connect();

        expect(
          await playback.goOn(list as PlayTrackList, isWanted: () => true),
          isTrue,
        );

        expect(spotify.calls, <String>[
          activeShuffleOff,
          '$activePlayUrl $listBody',
        ]);
        expect(remote.calls, isEmpty);
      });

      test('tries nothing else and reports nothing when refused', () async {
        await connect();
        for (final int status in <int>[403, 404, 400]) {
          spotify.playStatus = status;
          expect(
            await playback.goOn(list as PlayTrackList, isWanted: () => true),
            isFalse,
          );
        }
        expect(remote.calls, isEmpty);
        expect(errors, isEmpty);
        expect(playback.state.value.connection, PlaybackConnection.connected);
      });

      test('connects to nothing', () async {
        await devices.remember('phone-1', 'Phone');

        expect(
          await playback.goOn(list as PlayTrackList, isWanted: () => true),
          isFalse,
        );

        expect(spotify.calls, isEmpty);
        expect(remote.calls, isEmpty);
      });

      test('gives way to a command before or after it', () async {
        await connect();
        final Future<void> pressed = playback.skipNext();
        expect(
          await playback.goOn(list as PlayTrackList, isWanted: () => true),
          isFalse,
        );
        await pressed;
        expect(spotify.calls, isEmpty);

        final Completer<void> gate = spotify.hangNext = Completer<void>();
        final Future<bool> goingOn = playback.goOn(list, isWanted: () => true);
        await until(() => spotify.calls.isNotEmpty);
        final Future<void> paused = playback.togglePlayPause();
        gate.complete();
        expect(await goingOn, isFalse);
        await paused;
        expect(spotify.calls, <String>[activeShuffleOff]);
      });

      test('sends nothing once it is not wanted', () async {
        await connect();

        expect(
          await playback.goOn(list as PlayTrackList, isWanted: () => false),
          isFalse,
        );

        expect(spotify.calls, isEmpty);
      });
    });

    group('a track whose place in its album is not known', () {
      const PlayRequest inAlbum = PlayRequest.inContext(
        contextUri: 'spotify:album:a',
        trackUri: 'spotify:track:t',
        isIndexCertain: false,
      );
      const String body =
          '{"context_uri":"spotify:album:a",'
          '"offset":{"uri":"spotify:track:t"}}';

      test('plays through the Web API, also while connected', () async {
        await connect();

        await playback.play(inAlbum);

        expect(spotify.calls, <String>[
          activeShuffleOff,
          '$activePlayUrl $body',
        ]);
        expect(remote.calls, isEmpty);
        expect(errors, isEmpty);
      });

      test('plays on its own through App Remote when the Web API can\'t '
          'play it', () async {
        await connect();
        spotify.playStatus = 403;

        await playback.play(inAlbum);

        expect(remote.calls, <String>['play spotify:track:t']);
        expect(errors, isEmpty);
      });

      test('isn\'t played again after a switch to Spotify started '
          'it', () async {
        remote.failNext['connect'] = SpotifyRemoteError.connectionFailed;

        await playback.play(inAlbum);

        expect(remote.calls, <String>[
          'isSpotifyInstalled',
          'connect',
          'authorize spotify:track:t',
        ]);
      });
    });

    test('while connected, a track with a likely place starts in its album '
        'through App Remote at once', () async {
      await connect();

      await playback.play(
        const PlayRequest.inContext(
          contextUri: 'spotify:album:a',
          trackUri: 'spotify:track:t',
          index: 3,
          isIndexCertain: false,
        ),
      );

      expect(spotify.calls, isEmpty);
      expect(remote.calls, contains('playInContext spotify:album:a 3'));
    });

    test('the first song from Search plays in its album, with no device that '
        'plays yet', () async {
      await playback.play(
        SpotifyMenus.playInAlbum(
          SpotifyTrack(
            id: 't',
            uri: 'spotify:track:t',
            name: 't',
            duration: const Duration(minutes: 3),
            album: SpotifyAlbum(id: 'a', uri: 'spotify:album:a', name: 'a'),
            discNumber: 1,
            trackNumber: 4,
          ),
        ),
      );

      expect(remote.calls, contains('playInContext spotify:album:a 3'));
      expect(errors, isEmpty);
    });

    group('a song of Up Next in a playlist that may have changed', () {
      final List<SpotifyTrack> songs = <SpotifyTrack>[
        for (int i = 0; i < 8; i++) fakeTrack('song$i').atPosition(i),
      ];
      final PlayRequest request = upNextPlan(
        entries: songs.sublist(1),
        index: 2,
        contextUri: 'spotify:playlist:p',
        currentUri: songs.first.uri,
        songs: songs,
        hasAllSongs: true,
        isShuffling: false,
        listed: const <String>[],
      ).ways.first;

      test('starts by its link', () async {
        await connect();

        await playback.play(request);

        expect(
          spotify.calls.last,
          '$activePlayUrl {"context_uri":"spotify:playlist:p",'
          '"offset":{"uri":"spotify:track:song3"}}',
        );
        expect(remote.calls, isEmpty);
      });

      test('plays alone when only App Remote can play it, and no other '
          'song does', () async {
        await connect();
        spotify.playStatus = 403;

        await playback.play(request);

        expect(remote.calls, <String>['play spotify:track:song3']);
        expect(errors, isEmpty);
      });
    });

    test('while connected, a refused list plays the track through App '
        'Remote', () async {
      await connect();
      spotify.playStatus = 403;

      await playback.play(list);

      expect(remote.calls, <String>['play spotify:track:b']);
      expect(errors, isEmpty);
    });

    test('while connected, a play past the time limit plays the track '
        'through App Remote', () async {
      await connect();
      // The play request never answers.
      spotify
        ..hangOn = activePlayUrl
        ..hangMatching = Completer<void>();
      final DateTime start = clock.now();

      await playback.play(list);

      expect(
        clock.now().difference(start),
        SpotifyWebPlayer.activeDeviceTimeout,
      );
      expect(remote.calls, <String>['play spotify:track:b']);
      expect(errors, isEmpty);
    });

    test('while connected, a newer track during the attempt plays through '
        'App Remote instead', () async {
      await connect();
      final Completer<void> hang = spotify.hangNext = Completer<void>();

      final Future<void> first = playback.play(list);
      await until(() => spotify.calls.isNotEmpty);
      final Future<void> second = playback.play(
        const PlayRequest.track('spotify:track:d'),
      );
      hang.complete();
      await Future.wait(<Future<void>>[first, second]);

      // The list's attempt ends after its shuffle request.
      expect(spotify.calls, <String>[activeShuffleOff]);
      expect(remote.calls, <String>['play spotify:track:d']);
      expect(errors, isEmpty);
    });

    test('while connected, a newer list during the attempt goes through the '
        'Web API', () async {
      await connect();
      final Completer<void> hang = spotify.hangNext = Completer<void>();

      final Future<void> first = playback.play(list);
      await until(() => spotify.calls.isNotEmpty);
      final Future<void> second = playback.play(otherList);
      hang.complete();
      await Future.wait(<Future<void>>[first, second]);

      expect(spotify.calls, <String>[
        activeShuffleOff,
        activeShuffleOff,
        '$activePlayUrl $otherListBody',
      ]);
      expect(remote.calls, isEmpty);
      expect(errors, isEmpty);
    });

    test('while connected, a selection made before the shuffle retry stops '
        'it', () async {
      await connect();
      spotify
        ..shuffleStatus = 403
        ..hangOn = activePlayUrl
        ..hangMatching = Completer<void>();

      final Future<void> first = playback.play(list);
      await until(() => spotify.calls.length == 2);
      final Future<void> second = playback.play(
        const PlayRequest.track('spotify:track:d'),
      );
      spotify.hangMatching!.complete();
      await Future.wait(<Future<void>>[first, second]);

      // The list played, but its shuffle retry wasn't sent.
      expect(spotify.calls, <String>[
        activeShuffleOff,
        '$activePlayUrl $listBody',
      ]);
      expect(remote.calls, <String>['play spotify:track:d']);
      expect(errors, isEmpty);
    });

    test('while connected, the shuffle retry is sent before the list\'s '
        'play ends, so a Shuffle Songs after it stays shuffled', () async {
      await connect();
      spotify.shuffleStatus = 403;

      await playback.play(list);
      // Already sent: nothing of the list's can come after the next command.
      expect(spotify.calls, <String>[
        activeShuffleOff,
        '$activePlayUrl $listBody',
        activeShuffleOff,
      ]);

      await playback.play(
        const PlayRequest.shuffle('spotify:collection:tracks'),
      );
      expect(spotify.calls, hasLength(3));
      expect(remote.calls.first, 'setShuffle true');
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
