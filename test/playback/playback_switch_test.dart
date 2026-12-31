import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' hide test;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/art/art_cache.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/playback/connect_playback.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/playback_switch.dart';
import 'package:rotor/src/playback/rotor_playback.dart';
import 'package:rotor/src/playback/spotify_web_player.dart';
import 'package:rotor/src/playback/web_player.dart';
import 'package:rotor/src/settings/play_in_rotor.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import '../spotify/fakes.dart';
import '../support/fake_playback.dart';
import '../support/fake_settings_store.dart';
import '../support/fake_time.dart';
import 'fake_web_player.dart';

const PlayRequest _song = PlayRequest.track('spotify:track:a');
const PlayRequest _episode = PlayRequest.track('spotify:episode:e');

PlayerState _playerState(String uri) => PlayerState(
  trackUri: uri,
  trackName: uri,
  artistName: 'Artist',
  albumName: 'Album',
  position: Duration.zero,
  duration: const Duration(minutes: 3),
  isPaused: false,
);

/// A test that starts once the login has been read, as the menus that play
/// music only show then.
void testLoggedIn(String description, Future<void> Function() body) =>
    test(description, () async {
      await Future<void>.delayed(Duration.zero);
      await body();
    });

void main() {
  late FakeSpotifyAuth auth;
  late SpotifyAccount account;
  late RotorSettings settings;
  late FakePlayback spotifyApp;
  late FakeWebPlayer page;
  late PlaybackSwitch playback;
  late List<PlaybackError> errors;

  /// What happened to the parts that exclude each other, in order.
  late List<String> steps;

  /// Each command sent to the Web API, as `path device`.
  late List<String> sent;

  /// Each request to turn shuffle on or off, as `state device`.
  late List<String> shuffles;

  /// Whether Spotify refuses every play.
  late bool refusesPlay;

  /// What `GET /me/player` answers, or null for no device.
  late Map<String, Object?>? elsewhere;
  late Duration lookDelay;

  Map<String, Object?> playingOn(
    String name, {
    String type = 'Speaker',
    String id = 'other',
    bool isPlaying = true,
    bool isRestricted = false,
  }) => <String, Object?>{
    'device': <String, Object?>{
      'id': id,
      'name': name,
      'type': type,
      'is_restricted': isRestricted,
    },
    'is_playing': isPlaying,
    'progress_ms': 1000,
    'item': <String, Object?>{
      'uri': 'spotify:track:there',
      'name': 'There',
      'type': 'track',
      'duration_ms': 180000,
    },
  };

  Future<http.Response> answer(http.Request request) async {
    final String path = request.url.path.split('me/player').last;
    if (request.method == 'GET') {
      if (path.isEmpty) {
        await Future<void>.delayed(lookDelay);
      }
      final Map<String, Object?>? body = elsewhere;
      return path.isEmpty && body != null
          ? http.Response(jsonEncode(body), 200)
          : http.Response('', 204);
    }
    final String? device = request.url.queryParameters['device_id'];
    if (path == '/shuffle') {
      shuffles.add('${request.url.queryParameters['state']} $device');
    } else {
      sent.add('$path ${device ?? 'active'}');
    }
    if (path == '/play' && refusesPlay) {
      return http.Response('', 400);
    }
    if (path == '/play' && device != null && device == page.deviceId) {
      page.report(
        WebPlayerStateChanged(
          WebPlayerState(
            uri: 'spotify:track:a',
            contextUri:
                (jsonDecode(request.body)
                        as Map<String, Object?>)['context_uri']
                    as String?,
            name: 'Song',
            artists: const <String>['Artist'],
            albumName: 'Album',
            position: Duration.zero,
            duration: const Duration(minutes: 3),
            isPaused: false,
          ),
        ),
      );
    }
    return http.Response('', 204);
  }

  Future<void> pass([Duration time = Duration.zero]) =>
      Future<void>.delayed(time);

  String? playing() => playback.state.value.player?.trackUri;

  setUpInFakeTime(() {
    PlayInRotor.isInBuildForTest = true;
    auth = FakeSpotifyAuth(loggedIn: true)..scopes = PlayInRotor.scopes;
    account = SpotifyAccount(
      auth: auth,
      loadProfile: () async => const SpotifyProfile(id: 'me'),
    );
    unawaited(account.start());
    settings = RotorSettings(FakeSettingsStore())
      ..set(BoolSetting.playInRotor, true);
    spotifyApp = FakePlayback();
    page = FakeWebPlayer();
    steps = <String>[];
    sent = <String>[];
    shuffles = <String>[];
    refusesPlay = false;
    elsewhere = null;
    lookDelay = Duration.zero;
    final ValueNotifier<bool> inForeground = ValueNotifier<bool>(true);
    final SpotifyWebApi api = SpotifyWebApi(
      auth: auth,
      httpClient: MockClient(answer),
      maxRateLimitRetries: 0,
    );
    final SpotifyWebPlayer web = SpotifyWebPlayer(
      api: api,
      devices: PhoneDeviceCache(FakeSettingsStore()),
      timeout: const Duration(seconds: 6),
    );
    Future<void> hold() async {
      steps.add('hold, page ${page.isLoaded ? 'loaded' : 'gone'}');
    }

    playback = PlaybackSwitch(
      spotifyApp: spotifyApp,
      releaseSpotifyApp: () async => steps.add('release Spotify'),
      rotor: RotorPlayback(
        player: page,
        web: web,
        devices: SpotifyWebDevices(api),
        accessToken: auth.accessToken,
        loadImage: (String url) async => Uint8List(1),
        inForeground: inForeground,
        beforeLoad: hold,
      ),
      connect: ConnectPlayback(
        api: api,
        covers: ArtCache(fetch: (Uri url) async => Uint8List(1)),
        playOn:
            (
              PlayRequest request,
              String deviceId, {
              required bool Function() isWanted,
            }) async {
              await web.playOrThrow(request, deviceId, isWanted: isWanted);
              return true;
            },
        inForeground: inForeground,
      ),
      playsInRotor: PlaysInRotor(settings: settings, account: account),
      hold: hold,
      letGo: () =>
          steps.add('let go, page ${page.isLoaded ? 'loaded' : 'gone'}'),
    );
    errors = <PlaybackError>[];
    playback.errors.listen(errors.add);
  });

  tearDown(() => PlayInRotor.isInBuildForTest = null);

  group('everything stays with the Spotify app', () {
    Future<void> expectUntouched() async {
      await pass(const Duration(minutes: 1));
      await playback.play(_song);
      await playback.togglePlayPause();
      await playback.skipNext();
      expect(spotifyApp.commands, <Object>[_song, 'playPause', 'next']);
      spotifyApp.report(_playerState('spotify:track:a'));
      expect(playing(), 'spotify:track:a');
      expect(page.calls, isEmpty);
      expect(steps, isEmpty);
      expect(sent, isEmpty);
    }

    test('with the setting off', () async {
      settings.set(BoolSetting.playInRotor, false);
      await expectUntouched();
    });

    test('in a build that does not offer it', () async {
      PlayInRotor.isInBuildForTest = false;
      await expectUntouched();
    });

    test('without the permission', () async {
      auth.scopes = const <String>{'user-library-read'};
      await expectUntouched();
    });
  });

  group('in Rotor', () {
    testLoggedIn('the player loads ahead, once the rest has stopped', () async {
      await pass(const Duration(seconds: 1));
      expect(page.calls, <String>['load']);
      expect(steps, <String>[
        'hold, page gone',
        'release Spotify',
        'hold, page gone',
      ]);
    });

    testLoggedIn('every kind of song selection plays there', () async {
      const String liked = 'spotify:user:me:collection';
      for (final PlayRequest request in const <PlayRequest>[
        _song,
        PlayRequest.inContext(
          contextUri: liked,
          trackUri: 'spotify:track:a',
          index: 0,
          queueUris: <String>['spotify:track:a'],
        ),
        PlayRequest.inContext(
          contextUri: 'spotify:album:b',
          trackUri: 'spotify:track:a',
          index: 0,
        ),
        PlayRequest.trackList(<String>['spotify:track:a'], index: 0),
        PlayRequest.context('spotify:playlist:p'),
        PlayRequest.shuffle(liked),
      ]) {
        sent.clear();
        await playback.play(request);
        expect(sent, <String>['/play rotor-device'], reason: '$request');
        expect(playing(), 'spotify:track:a');
      }
      expect(errors, isEmpty);
      expect(spotifyApp.commands, isEmpty);
    });

    testLoggedIn('the buttons and errors are its own', () async {
      await playback.play(_song);
      await playback.skipNext();
      expect(page.calls.last, 'next');
      page.report(const WebPlayerFailed(WebPlayerError.playback));
      await pass();
      expect(errors.single, isA<PlayRefused>());
      spotifyApp
        ..error = const ConnectionFailed()
        ..report(_playerState('spotify:track:x'));
      await spotifyApp.skipNext();
      expect(errors, hasLength(1));
      expect(playing(), 'spotify:track:a');
    });

    testLoggedIn(
      'an episode plays in the Spotify app, without the page',
      () async {
        await playback.play(_song);
        steps.clear();
        await playback.play(_episode);
        expect(spotifyApp.requests, <PlayRequest>[_episode]);
        expect(page.isLoaded, isFalse);
        expect(steps, <String>['let go, page gone']);
        await playback.togglePlayPause();
        expect(spotifyApp.commands.last, 'playPause');

        steps.clear();
        await playback.play(_song);
        expect(steps.first, 'hold, page gone');
        expect(page.isLoaded, isTrue);
        expect(playing(), 'spotify:track:a');
      },
    );

    testLoggedIn(
      'turning the setting off goes back to the Spotify app',
      () async {
        await playback.play(_song);
        settings.set(BoolSetting.playInRotor, false);
        await pass(const Duration(seconds: 1));
        expect(page.isLoaded, isFalse);
        expect(steps.last, 'let go, page gone');
        await playback.togglePlayPause();
        expect(spotifyApp.commands, <Object>['playPause']);
      },
    );

    testLoggedIn(
      'logging out removes the player, and a new login loads it',
      () async {
        await playback.play(_song);
        await account.logOut();
        await pass(const Duration(seconds: 1));
        expect(page.isLoaded, isFalse);
        expect(playback.state.value.player, isNull);
        await account.logIn();
        await pass(const Duration(seconds: 1));
        expect(page.isLoaded, isTrue);
      },
    );

    testLoggedIn('a new login over the old one starts afresh', () async {
      await playback.play(_song);
      await account.logIn();
      await pass(const Duration(seconds: 1));
      expect(page.calls, <String>['load', 'unload', 'load']);
    });
  });

  group('another device', () {
    testLoggedIn('that plays keeps the music', () async {
      elsewhere = playingOn('Kitchen');
      await playback.play(_song);
      expect(sent, <String>['/play other']);
      expect(playing(), 'spotify:track:there');
      await playback.skipNext();
      expect(sent.last, '/next active');
      await playback.play(_song);
      expect(sent.last, '/play other');
      expect(spotifyApp.commands, isEmpty);
    });

    testLoggedIn(
      'that is paused, a phone, an old Rotor or takes no commands does not',
      () async {
        for (final Map<String, Object?> other in <Map<String, Object?>>[
          playingOn('Kitchen', isPlaying: false),
          playingOn('My Phone', type: 'Smartphone'),
          playingOn('Rotor', type: 'Computer'),
          playingOn('Locked', isRestricted: true),
        ]) {
          elsewhere = other;
          sent.clear();
          await playback.play(_song);
          expect(sent, <String>['/play rotor-device'], reason: '$other');
          page.report(const WebPlayerStateChanged(null));
        }
      },
    );

    testLoggedIn('is not waited for long', () async {
      lookDelay = const Duration(seconds: 10);
      elsewhere = playingOn('Kitchen');
      await playback.play(_song);
      expect(sent, <String>['/play rotor-device']);
    });

    testLoggedIn('is not looked for while Rotor has a song', () async {
      await playback.play(_song);
      elsewhere = playingOn('Kitchen');
      await playback.play(_song);
      expect(sent, <String>['/play rotor-device', '/play rotor-device']);
    });

    testLoggedIn('is not left shuffling by a shuffle it refused', () async {
      const PlayRequest shuffle = PlayRequest.shuffle(
        'spotify:user:me:collection',
      );
      elsewhere = playingOn('Kitchen');
      refusesPlay = true;
      await playback.play(shuffle);
      expect(errors.single, isA<PlayRefused>());
      expect(shuffles, <String>['true other', 'false other']);

      refusesPlay = false;
      shuffles.clear();
      await playback.play(shuffle);
      expect(shuffles, <String>['true other']);
    });

    testLoggedIn(
      'that takes over is followed, until Rotor plays again',
      () async {
        await playback.play(_song);
        elsewhere = playingOn('Kitchen');
        page.report(const WebPlayerStateChanged(null));
        await pass(const Duration(seconds: 2));
        expect(playing(), 'spotify:track:there');
        await playback.togglePlayPause();
        expect(sent.last, '/pause active');

        page.report(
          const WebPlayerStateChanged(
            WebPlayerState(
              uri: 'spotify:track:back',
              name: 'Back',
              artists: <String>[],
              albumName: '',
              position: Duration.zero,
              duration: Duration(minutes: 3),
              isPaused: false,
            ),
          ),
        );
        await pass();
        expect(playing(), 'spotify:track:back');
        await playback.skipNext();
        expect(page.calls.last, 'next');
      },
    );

    testLoggedIn('that goes away leaves Rotor in charge', () async {
      elsewhere = playingOn('Kitchen');
      await playback.play(_song);
      elsewhere = null;
      await pass(const Duration(seconds: 10));
      await playback.play(_song);
      expect(sent.last, '/play rotor-device');
    });
  });

  testLoggedIn('an older selection ends with the newest', () async {
    lookDelay = const Duration(milliseconds: 500);
    final List<String> ended = <String>[];
    unawaited(playback.play(_song).then((_) => ended.add('song')));
    await pass(const Duration(milliseconds: 100));
    unawaited(playback.play(_episode).then((_) => ended.add('episode')));
    await pass(const Duration(seconds: 5));
    expect(ended.toSet(), <String>{'song', 'episode'});
    expect(sent, isEmpty);
    expect(spotifyApp.requests, <PlayRequest>[_episode]);
  });

  testLoggedIn('covers come from the player that named them', () async {
    spotifyApp.images['spotify:image:x'] = Uint8List(2);
    expect(await playback.fetchImage('spotify:image:x'), hasLength(2));
    expect(await playback.fetchImage('https://example.com/x'), hasLength(1));
  });
}
