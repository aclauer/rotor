import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' hide test;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/art/art_cache.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/playback/connect_playback.dart';
import 'package:rotor/src/playback/now_playing_activity.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/playback_switch.dart';
import 'package:rotor/src/playback/rotor_playback.dart';
import 'package:rotor/src/playback/spotify_web_player.dart';
import 'package:rotor/src/playback/web_player.dart';
import 'package:rotor/src/settings/play_in_rotor.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/similar/similar_playback.dart';
import 'package:rotor/src/similar/similar_songs.dart';
import 'package:rotor/src/similar/song_name.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import '../spotify/fakes.dart';
import '../support/fake_playback.dart';
import '../support/fake_settings_store.dart';
import '../support/fake_time.dart';
import 'fake_web_player.dart';
import 'now_playing_activity_test.dart'
    show FakeBackgroundKeepalive, FakeNowPlayingActivity;

const PlayRequest _song = PlayRequest.track('spotify:track:a');
const String _album = 'spotify:album:album';
const Duration _length = Duration(minutes: 3);

/// Finds five songs at once.
class _FakeSimilarSongs implements SimilarSongsSource {
  @override
  Future<List<SimilarSong>> find(
    SongName song, {
    required Cancellation cancelled,
  }) async => <SimilarSong>[
    for (int i = 0; i < 5; i++)
      SimilarSong(
        uri: 'spotify:track:like$i',
        title: 'Like $i',
        artist: 'Artist $i',
      ),
  ];
}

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

/// A test that starts once the login has been read and the player has loaded,
/// as when the user gets to a menu that plays.
void testLoggedIn(String description, Future<void> Function() body) =>
    test(description, () async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await body();
    });

/// The one track a play of tracks names, if it is one.
String? _uriIn(String body) {
  final Object? uris = (jsonDecode(body) as Map<String, Object?>)['uris'];
  return uris is List<Object?> ? uris.first as String? : null;
}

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

  /// Whether the player shows nothing of what plays.
  late bool showsNothing;

  /// What `GET /me/player` answers, or null for no device.
  late Map<String, Object?>? elsewhere;
  late Duration lookDelay;
  late bool looksFail;

  /// Whether no request reaches Spotify.
  late bool isOffline;

  /// Whether Spotify answers no play.
  late bool playsFail;

  /// Whether the answer to the next play is lost.
  late bool losesFirstPlay;

  /// How long Spotify takes to turn shuffle on or off.
  late Duration shuffleDelay;

  /// The track after the one that plays, as the player reports it, which also
  /// stands for the one before.
  late String? nextUri;

  late ValueNotifier<bool> inForeground;

  /// Awaited before the keepalive counts as stopped.
  late Completer<void>? holdGate;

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
    if (isOffline) {
      throw http.ClientException('No network');
    }
    final String path = request.url.path.split('me/player').last;
    if (request.method == 'GET') {
      if (path.isEmpty) {
        await Future<void>.delayed(lookDelay);
        if (looksFail) {
          return http.Response('', 400);
        }
      }
      final Map<String, Object?>? body = elsewhere;
      return path.isEmpty && body != null
          ? http.Response(jsonEncode(body), 200)
          : http.Response('', 204);
    }
    final String? device = request.url.queryParameters['device_id'];
    if (path == '/shuffle') {
      await Future<void>.delayed(shuffleDelay);
      shuffles.add('${request.url.queryParameters['state']} $device');
    } else {
      sent.add('$path ${device ?? 'active'}');
    }
    if (path == '/play' && losesFirstPlay) {
      losesFirstPlay = false;
      throw http.ClientException('No answer');
    }
    if (path == '/play' && playsFail) {
      throw http.ClientException('No answer');
    }
    if (path == '/play' && refusesPlay) {
      return http.Response('', 400);
    }
    if (path == '/play' &&
        !showsNothing &&
        device != null &&
        device == page.deviceId) {
      page.report(
        WebPlayerStateChanged(
          WebPlayerState(
            uri: _uriIn(request.body) ?? 'spotify:track:a',
            contextUri:
                (jsonDecode(request.body)
                        as Map<String, Object?>)['context_uri']
                    as String?,
            nextUri: nextUri,
            previousUri: nextUri,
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

  /// The switch over [page], [spotifyApp] and the Web API.
  PlaybackSwitch make({
    required Future<void> Function() hold,
    required void Function() letGo,
  }) {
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
    return PlaybackSwitch(
      spotifyApp: spotifyApp,
      releaseSpotifyApp: ({required bool pauses}) =>
          steps.add('${pauses ? 'pause and ' : ''}release Spotify'),
      showSpotifyApp: () async => steps.add('show Spotify'),
      refreshSpotifyApp: () async => steps.add('refresh Spotify'),
      rotor: RotorPlayback(
        player: page,
        web: web,
        devices: SpotifyWebDevices(api),
        accessToken: auth.accessToken,
        loadImage: (String url) async => Uint8List(1),
        inForeground: inForeground,
        beforeLoad: () =>
            hold().timeout(PlaybackSwitch.holdTimeout, onTimeout: () {}),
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
      inForeground: inForeground,
      hold: hold,
      letGo: letGo,
    );
  }

  setUpInFakeTime(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    auth = FakeSpotifyAuth(loggedIn: true)..scopes = PlayInRotor.scopes;
    account = SpotifyAccount(
      auth: auth,
      loadProfile: () async => const SpotifyProfile(id: 'me'),
    );
    unawaited(account.start());
    settings = RotorSettings(FakeSettingsStore());
    spotifyApp = FakePlayback();
    page = FakeWebPlayer();
    steps = <String>[];
    sent = <String>[];
    shuffles = <String>[];
    refusesPlay = false;
    showsNothing = false;
    elsewhere = null;
    lookDelay = Duration.zero;
    looksFail = false;
    isOffline = false;
    playsFail = false;
    losesFirstPlay = false;
    shuffleDelay = Duration.zero;
    nextUri = null;
    inForeground = ValueNotifier<bool>(true);
    holdGate = null;
    Future<void> hold() async {
      steps.add('hold, page ${page.isLoaded ? 'loaded' : 'gone'}');
      await holdGate?.future;
    }

    playback = make(
      hold: hold,
      letGo: () =>
          steps.add('let go, page ${page.isLoaded ? 'loaded' : 'gone'}'),
    );
    errors = <PlaybackError>[];
    playback.errors.listen(errors.add);
  });

  tearDown(() => debugDefaultTargetPlatformOverride = null);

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

    test('where there is no player, whatever is saved', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await expectUntouched();
    });

    test('without the permission', () async {
      auth.scopes = const <String>{'user-library-read'};
      await expectUntouched();
    });
  });

  group('similar songs', () {
    const PlayRequest chosen = PlayRequest.inContext(
      contextUri: _album,
      trackUri: 'spotify:track:one',
      similarTo: SongName(title: 'one', artists: <String>['Artist']),
    );
    late SimilarPlayback similar;

    setUpInFakeTime(() {
      similar = SimilarPlayback(
        playback,
        source: _FakeSimilarSongs(),
        playable: (List<SimilarSong> songs, _) async => songs,
        albumSongs: (_) async => <SpotifyTrack>[
          for (final String title in <String>['one', 'two', 'three'])
            SpotifyTrack(
              id: title,
              uri: 'spotify:track:$title',
              name: title,
              duration: _length,
            ),
        ],
        isOn: () => true,
        changes: settings,
      );
    });

    WebPlayerStateChanged plays(String title) => WebPlayerStateChanged(
      WebPlayerState(
        uri: 'spotify:track:$title',
        contextUri: _album,
        name: title,
        artists: const <String>['Artist'],
        albumName: 'Album',
        position: Duration.zero,
        duration: _length,
        isPaused: false,
      ),
    );

    /// Plays the chosen song in Rotor until its end, and forgets the
    /// commands.
    Future<void> playInRotor() async {
      showsNothing = true;
      final Future<void> played = similar.play(chosen);
      await pass(const Duration(milliseconds: 100));
      page.report(plays('one'));
      await played;
      await pass(_length);
      expect(sent, <String>['/play rotor-device']);
      sent.clear();
      steps.clear();
      page.calls.clear();
    }

    /// That neither another player nor the user noticed anything.
    void expectNothingElse() {
      expect(spotifyApp.commands, isEmpty);
      expect(steps, isEmpty);
      expect(page.calls, isEmpty);
      expect(errors, isEmpty);
    }

    testLoggedIn('go on in Rotor', () async {
      await playInRotor();
      showsNothing = false;
      page.report(plays('two'));
      await pass(const Duration(seconds: 10));

      expect(sent, <String>['/play rotor-device']);
      expectNothingElse();
    });

    testLoggedIn('leave the album alone when Rotor\'s player fails', () async {
      for (final void Function() fail in <void Function()>[
        () => refusesPlay = true,
        () => playsFail = true,
        () => isOffline = true,
      ]) {
        refusesPlay = playsFail = isOffline = false;
        await playInRotor();
        fail();
        page.report(plays('two'));
        await pass(const Duration(seconds: 30));

        expect(sent.length, lessThanOrEqualTo(1));
        expect(playing(), 'spotify:track:two');
        expectNothingElse();
        sent.clear();
      }
    });

    testLoggedIn('never load a player that is gone', () async {
      await playInRotor();
      page.report(plays('two'));
      page.report(const WebPlayerNotReady());
      await pass(const Duration(seconds: 2));

      expect(sent, isEmpty);
      expectNothingElse();
    });

    testLoggedIn('a pause as the next song begins wins', () async {
      await playInRotor();
      shuffleDelay = const Duration(milliseconds: 500);
      page.report(plays('two'));
      await pass(const Duration(milliseconds: 100));
      await similar.togglePlayPause();
      await pass(const Duration(seconds: 10));

      expect(sent, isEmpty);
      expect(page.calls, <String>['pause']);
    });

    group('on a speaker', () {
      Map<String, Object?> onSpeaker(
        String title, {
        bool isPlaying = true,
        Duration at = Duration.zero,
      }) => <String, Object?>{
        ...playingOn('Kitchen', isPlaying: isPlaying),
        'progress_ms': at.inMilliseconds,
        'context': <String, Object?>{'uri': _album},
        'item': <String, Object?>{
          'uri': 'spotify:track:$title',
          'name': title,
          'type': 'track',
          'duration_ms': _length.inMilliseconds,
          'artists': <Object>[
            <String, Object?>{'name': 'Artist'},
          ],
        },
      };

      /// Plays the chosen song on the speaker until its end.
      Future<void> playOnSpeaker() async {
        elsewhere = onSpeaker('one');
        await similar.play(chosen);
        await pass(const Duration(seconds: 2));
        elsewhere = onSpeaker('one', at: _length - const Duration(seconds: 4));
        await pass(const Duration(seconds: 7));
        expect(sent, <String>['/play other']);
        sent.clear();
        steps.clear();
        page.calls.clear();
      }

      testLoggedIn('go on there', () async {
        await playOnSpeaker();
        elsewhere = onSpeaker('two');
        await pass(const Duration(seconds: 10));

        expect(sent, <String>['/play other']);
        expectNothingElse();
      });

      testLoggedIn('leave a speaker alone that has just stopped', () async {
        await playOnSpeaker();
        elsewhere = onSpeaker('two');
        // It's stopped once Rotor has heard of the next song.
        late final void Function() stop;
        stop = () {
          if (playing() == 'spotify:track:two') {
            playback.state.removeListener(stop);
            elsewhere = onSpeaker('two', isPlaying: false);
          }
        };
        playback.state.addListener(stop);
        await pass(const Duration(seconds: 30));

        expect(playing(), 'spotify:track:two');
        expect(sent, isEmpty);
        expectNothingElse();
      });
    });
  });

  group('refresh asks the player in charge', () {
    test('the Spotify app', () async {
      settings.set(BoolSetting.playInRotor, false);
      await pass();
      await playback.refresh();
      expect(steps, <String>['refresh Spotify']);
    });

    testLoggedIn('Rotor, which starts and loads nothing for it', () async {
      await playback.play(_song);
      final PlayerState before = playback.state.value.player!;
      page.calls.clear();
      sent.clear();
      await pass(const Duration(minutes: 1));
      await playback.refresh();
      final PlayerState after = playback.state.value.player!;
      expect(
        after.reportedAt!.difference(before.reportedAt!),
        greaterThanOrEqualTo(const Duration(minutes: 1)),
      );
      expect(after.position - before.position, const Duration(minutes: 1));
      expect(
        after
            .at(before.position, isPaused: false)
            .receivedAt(before.reportedAt!),
        before,
      );
      expect(page.calls, isEmpty);
      expect(sent, isEmpty);
    });

    testLoggedIn('Rotor, which says nothing while it is offline', () async {
      await playback.play(_song);
      page.report(const WebPlayerNotReady());
      await pass(const Duration(seconds: 1));
      final PlayerState before = playback.state.value.player!;
      await pass(const Duration(minutes: 1));
      await playback.refresh();
      expect(playback.state.value.player, same(before));
    });

    testLoggedIn('a speaker, also in the background', () async {
      Map<String, Object?> at(Duration position) => <String, Object?>{
        ...playingOn('Kitchen'),
        'progress_ms': position.inMilliseconds,
        'item': <String, Object?>{
          'uri': 'spotify:track:there',
          'name': 'There',
          'type': 'track',
          'duration_ms': const Duration(hours: 1).inMilliseconds,
        },
      };
      elsewhere = at(Duration.zero);
      await playback.play(_song);
      await pass(const Duration(seconds: 30));
      final PlayerState started = playback.state.value.player!;
      inForeground.value = false;
      // The song only plays on, which isn't news.
      await pass(const Duration(minutes: 10));
      final DateTime before = clock.now();
      final Duration position = before.difference(started.reportedAt!);
      elsewhere = at(position);
      await playback.refresh();
      final PlayerState player = playback.state.value.player!;
      expect(player.trackUri, 'spotify:track:there');
      expect(player.position, position);
      expect(player.reportedAt!.isBefore(before), isFalse);
      expect(sent.where((String call) => call.contains('/play')), hasLength(1));
    });
  });

  group('a chosen song that can\'t play in Rotor', () {
    const PlayRequest other = PlayRequest.track('spotify:track:newer');

    /// Ends the page, and makes each new one fail at once.
    void breakPlayer() => page
      ..failsToStart = true
      ..report(const WebPlayerEnded());

    void goOffline() {
      isOffline = true;
      page
        ..offline = true
        ..report(const WebPlayerNotReady());
    }

    void comeOnline() {
      isOffline = false;
      page.offline = false;
    }

    int loads() => page.calls.where((String call) => call == 'load').length;

    testLoggedIn('plays in the Spotify app once the player failed again after '
        'a reload', () async {
      breakPlayer();
      await playback.play(_song);
      expect(spotifyApp.requests, <PlayRequest>[_song]);
      expect(errors, isEmpty);
      expect(page.isLoaded, isFalse);
      expect(steps.last, 'let go, page gone');
      spotifyApp.report(_playerState('spotify:track:a'));
      expect(playing(), 'spotify:track:a');
      await playback.togglePlayPause();
      expect(spotifyApp.commands.last, 'playPause');
    });

    testLoggedIn('leaves the player alone for a while after that', () async {
      breakPlayer();
      await playback.play(_song);
      final int before = loads();
      final Stopwatch waited = clock.stopwatch()..start();
      await playback.play(other);
      expect(spotifyApp.requests, <PlayRequest>[_song, other]);
      expect(loads(), before);
      expect(waited.elapsed, lessThan(const Duration(seconds: 1)));

      page.failsToStart = false;
      await pass(PlaybackSwitch.skipsRotorFor);
      await playback.play(other);
      expect(spotifyApp.requests, hasLength(2));
      expect(playing(), 'spotify:track:newer');
    });

    testLoggedIn('tries the player again after a longer time away, or back '
        'online', () async {
      breakPlayer();
      await playback.play(_song);
      page.failsToStart = false;
      // As when the Spotify app opened.
      inForeground.value = false;
      await pass(const Duration(seconds: 5));
      inForeground.value = true;
      await playback.play(_song);
      expect(spotifyApp.requests, hasLength(2));
      inForeground.value = false;
      await pass(RotorPlayback.checksAfter);
      inForeground.value = true;
      await playback.play(_song);
      expect(spotifyApp.requests, hasLength(2));
      expect(page.isLoaded, isTrue);

      breakPlayer();
      await playback.play(_song);
      goOffline();
      await playback.play(_song);
      expect(spotifyApp.requests, hasLength(4));
      comeOnline();
      page.failsToStart = false;
      await playback.play(_song);
      expect(spotifyApp.requests, hasLength(4));
    });

    testLoggedIn('plays in the Spotify app while offline, and in Rotor again '
        'after', () async {
      await playback.play(_song);
      goOffline();
      await playback.play(_song);
      expect(spotifyApp.requests, <PlayRequest>[_song]);
      expect(errors, isEmpty);

      final int before = loads();
      await playback.play(other);
      expect(spotifyApp.requests, <PlayRequest>[_song, other]);
      expect(loads(), before);

      comeOnline();
      await playback.play(other);
      expect(spotifyApp.requests, hasLength(2));
      expect(page.isLoaded, isTrue);
      expect(playing(), 'spotify:track:newer');
    });

    testLoggedIn('shows the error when the network is only slow', () async {
      await playback.play(_song);
      sent.clear();
      playsFail = true;
      await playback.play(other);
      // Once more, as Spotify didn't answer.
      expect(sent, hasLength(2));
      expect(errors.single, isA<ConnectionFailed>());
      expect(spotifyApp.commands, isEmpty);
    });

    testLoggedIn('is not sent again once it plays after all', () async {
      await playback.play(_song);
      sent.clear();
      // The first play gets through and its answer is lost. The song starts
      // while shuffle is turned off for the second.
      losesFirstPlay = true;
      shuffleDelay = const Duration(seconds: 1);
      final Future<void> played = playback.play(
        const PlayRequest.inContext(
          contextUri: 'spotify:album:b',
          trackUri: 'spotify:track:z',
          index: 0,
        ),
      );
      await pass(const Duration(milliseconds: 3500));
      expect(sent, <String>['/play rotor-device']);
      page.report(
        const WebPlayerStateChanged(
          WebPlayerState(
            uri: 'spotify:track:z',
            contextUri: 'spotify:album:b',
            name: 'Z',
            artists: <String>[],
            albumName: '',
            position: Duration.zero,
            duration: Duration(minutes: 3),
            isPaused: false,
          ),
        ),
      );
      await played;
      expect(sent, <String>['/play rotor-device']);
      expect(playing(), 'spotify:track:z');
      expect(errors, isEmpty);
    });

    testLoggedIn('plays in the Spotify app after a player hung twice in a '
        'row', () async {
      page
        ..readyAs = null
        ..report(const WebPlayerEnded());
      Future<void> playSlowly() async {
        final Future<void> played = playback.play(_song);
        await pass(const Duration(seconds: 25));
        page.report(const WebPlayerFailed(WebPlayerError.start));
        await played;
      }

      await playSlowly();
      expect(errors.single, isA<ConnectionFailed>());
      expect(spotifyApp.commands, isEmpty);
      await playSlowly();
      expect(errors, hasLength(1));
      expect(spotifyApp.requests, <PlayRequest>[_song]);
      // And then leaves it alone.
      final int before = loads();
      await playback.play(other);
      expect(spotifyApp.requests, <PlayRequest>[_song, other]);
      expect(loads(), before);
    });

    testLoggedIn('a player that got ready between two slow ones starts the '
        'count over', () async {
      for (int i = 0; i < 2; i++) {
        page
          ..readyAs = null
          ..report(const WebPlayerEnded());
        final Future<void> played = playback.play(_song);
        await pass(const Duration(seconds: 25));
        page
          ..report(const WebPlayerFailed(WebPlayerError.start))
          ..readyAs = 'rotor-device';
        await played;
        await playback.play(_song);
        // Long enough that it may be loaded again by itself.
        await pass(RotorPlayback.provenAfter);
      }
      expect(spotifyApp.commands, isEmpty);
    });

    testLoggedIn('pauses what the Spotify app still plays', () async {
      breakPlayer();
      await playback.play(_song);
      spotifyApp.report(_playerState('spotify:track:a'));
      page
        ..failsToStart = false
        ..readyAs = null;
      await pass(PlaybackSwitch.skipsRotorFor);
      steps.clear();
      final Future<void> played = playback.play(other);
      await pass(const Duration(seconds: 1));
      expect(steps, contains('pause and release Spotify'));
      page.report(const WebPlayerReady('rotor-device'));
      await played;
      expect(playing(), 'spotify:track:newer');
    });

    testLoggedIn('shows the error when Spotify refuses', () async {
      refusesPlay = true;
      await playback.play(_song);
      expect(errors.single, isA<PlayRefused>());
      expect(spotifyApp.commands, isEmpty);
    });

    testLoggedIn('is given up for a newer one that still looks for a '
        'speaker', () async {
      await playback.play(_episode);
      spotifyApp.commands.clear();
      page.readyAs = null;
      final Future<void> first = playback.play(_song);
      await pass(const Duration(milliseconds: 500));
      page.report(const WebPlayerFailed(WebPlayerError.start));
      await pass(const Duration(seconds: 3));
      lookDelay = const Duration(milliseconds: 800);
      final Future<void> second = playback.play(other);
      await pass(const Duration(milliseconds: 300));
      page
        ..report(const WebPlayerFailed(WebPlayerError.start))
        ..readyAs = 'rotor-device';
      await first;
      await second;
      expect(spotifyApp.commands, isEmpty);
      expect(playing(), 'spotify:track:newer');
      expect(errors, isEmpty);
    });

    testLoggedIn('stays silent when it was paused meanwhile', () async {
      await playback.play(_episode);
      spotifyApp.commands.clear();
      page.readyAs = null;
      final Future<void> first = playback.play(_song);
      await pass(const Duration(milliseconds: 500));
      page.report(const WebPlayerFailed(WebPlayerError.start));
      await pass(const Duration(seconds: 3));
      final Future<void> pause = playback.togglePlayPause();
      await pass(const Duration(seconds: 1));
      page.report(const WebPlayerFailed(WebPlayerError.start));
      await first;
      await pause;
      await pass(const Duration(seconds: 5));
      expect(spotifyApp.commands, isEmpty);
      expect(errors.single, isA<ConnectionFailed>());
    });

    testLoggedIn('does not open the Spotify app from the background', () async {
      breakPlayer();
      final Future<void> played = playback.play(_song);
      inForeground.value = false;
      await played;
      expect(spotifyApp.commands, isEmpty);
    });
  });

  group('the Spotify app never opens by itself', () {
    Future<void> expectNothing() async {
      await pass(const Duration(minutes: 2));
      expect(spotifyApp.commands, isEmpty);
      expect(playback.state.value.player!.isPaused, isTrue);
    }

    testLoggedIn('when the page ends and can\'t play on', () async {
      await playback.play(_song);
      await pass(const Duration(seconds: 40));
      playsFail = true;
      page.report(const WebPlayerEnded());
      await expectNothing();
    });

    testLoggedIn('when the page ends and no new one starts', () async {
      await playback.play(_song);
      await pass(const Duration(seconds: 40));
      page
        ..failsToStart = true
        ..report(const WebPlayerEnded());
      await expectNothing();
    });

    testLoggedIn('when music is stuck while offline', () async {
      await playback.play(_song);
      page.report(
        const WebPlayerStateChanged(
          WebPlayerState(
            uri: 'spotify:track:b',
            name: 'B',
            artists: <String>[],
            albumName: '',
            position: Duration.zero,
            duration: Duration(minutes: 3),
            isPaused: false,
            isLoading: true,
          ),
        ),
      );
      await pass();
      playsFail = true;
      page.offline = true;
      await expectNothing();
    });

    testLoggedIn('for a button, which shows the error', () async {
      for (final Future<void> Function() press in <Future<void> Function()>[
        playback.togglePlayPause,
        playback.skipNext,
        playback.skipPrevious,
      ]) {
        playsFail = false;
        page.offline = false;
        nextUri = 'spotify:track:n';
        await playback.play(_song);
        page.report(const WebPlayerStateChanged(null));
        await pass();
        errors.clear();
        playsFail = true;
        page.offline = true;
        await press();
        await pass(const Duration(seconds: 30));
        expect(errors, hasLength(1));
        expect(spotifyApp.commands, isEmpty);
      }
    });
  });

  testLoggedIn(
    'asked again what plays, the player in charge answers',
    () async {
      await playback.play(_song);
      final PlayerState before = playback.state.value.player!;
      steps.clear();
      await pass(const Duration(seconds: 40));
      await playback.refresh();
      final PlayerState after = playback.state.value.player!;
      expect(after.trackUri, before.trackUri);
      expect(after.isPaused, isFalse);
      expect(after.position - before.position, const Duration(seconds: 40));
      expect(
        after.reportedAt!.difference(before.reportedAt!),
        const Duration(seconds: 40),
      );
      expect(steps, isEmpty);

      // Paused, there's nothing to confirm.
      page.report(
        const WebPlayerStateChanged(
          WebPlayerState(
            uri: 'spotify:track:a',
            name: 'Song',
            artists: <String>['Artist'],
            albumName: 'Album',
            position: Duration(seconds: 50),
            duration: Duration(minutes: 3),
            isPaused: true,
          ),
        ),
      );
      await pass();
      final PlayerState paused = playback.state.value.player!;
      await pass(const Duration(seconds: 40));
      await playback.refresh();
      expect(playback.state.value.player, same(paused));

      await playback.play(_episode);
      steps.clear();
      await playback.refresh();
      expect(steps, <String>['refresh Spotify']);
    },
  );

  group('in Rotor', () {
    testLoggedIn('a shuffle of the list that plays is sent, although its next '
        'song starts just then', () async {
      const String liked = 'spotify:user:me:collection';
      await playback.play(
        const PlayRequest.inContext(
          contextUri: liked,
          trackUri: 'spotify:track:a',
          index: 0,
          queueUris: <String>['spotify:track:a'],
        ),
      );
      sent.clear();
      shuffles.clear();
      shuffleDelay = const Duration(seconds: 1);
      final Future<void> played = playback.play(
        const PlayRequest.shuffle(liked),
      );
      await pass(const Duration(milliseconds: 500));
      page.report(
        const WebPlayerStateChanged(
          WebPlayerState(
            uri: 'spotify:track:next',
            contextUri: liked,
            name: 'Next',
            artists: <String>[],
            albumName: '',
            position: Duration.zero,
            duration: Duration(minutes: 3),
            isPaused: false,
          ),
        ),
      );
      await played;
      expect(shuffles, <String>['true rotor-device']);
      expect(sent, <String>['/play rotor-device']);
      expect(errors, isEmpty);
    });

    testLoggedIn('the player loads ahead, once the rest has stopped', () async {
      await pass(const Duration(seconds: 1));
      expect(page.calls, <String>['load']);
      expect(steps, <String>[
        'release Spotify',
        'hold, page gone',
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
        expect(steps.take(2), <String>[
          'pause and release Spotify',
          'hold, page gone',
        ]);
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
      'that is followed keeps the music when a look fails',
      () async {
        elsewhere = playingOn('Kitchen');
        await playback.play(_song);
        looksFail = true;
        await playback.play(_song);
        expect(sent, <String>['/play other', '/play other']);
        looksFail = false;
        lookDelay = const Duration(seconds: 3);
        await playback.play(_song);
        expect(sent, hasLength(3));
        expect(sent.last, '/play other');
      },
    );

    test(
      'that plays when the app opens keeps its music on Play/Pause',
      () async {
        elsewhere = playingOn('Kitchen');
        await pass();
        await playback.togglePlayPause();
        expect(sent, <String>['/pause active']);
        expect(playing(), 'spotify:track:there');
        expect(page.isLoaded, isTrue);
      },
    );

    testLoggedIn('that Spotify names late after a takeover is found', () async {
      await playback.play(_song);
      page.report(const WebPlayerStateChanged(null));
      await pass(const Duration(seconds: 2));
      expect(playing(), 'spotify:track:a');
      elsewhere = playingOn('Kitchen');
      await pass(const Duration(seconds: 3));
      expect(playing(), 'spotify:track:there');
    });

    testLoggedIn('is not looked for while a song starts', () async {
      await playback.play(_song);
      page.report(const WebPlayerStateChanged(null));
      await pass(const Duration(milliseconds: 1500));
      // The song doesn't show yet, and Spotify still names the device before.
      showsNothing = true;
      unawaited(playback.play(_song));
      await pass(const Duration(milliseconds: 500));
      elsewhere = playingOn('Kitchen');
      await pass(const Duration(seconds: 4));
      expect(playing(), isNot('spotify:track:there'));
    });

    testLoggedIn('gives way without showing an old song', () async {
      await playback.play(_song);
      elsewhere = playingOn('Kitchen');
      page.report(const WebPlayerStateChanged(null));
      await pass(const Duration(seconds: 2));
      elsewhere = playingOn('Kitchen', isPlaying: false);
      final List<String?> shown = <String?>[];
      playback.state.addListener(() => shown.add(playing()));
      await playback.play(const PlayRequest.track('spotify:track:b'));
      expect(shown, isNot(contains('spotify:track:a')));
      expect(playing(), 'spotify:track:b');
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

  testLoggedIn('a keepalive that never stops holds up nothing', () async {
    settings.set(BoolSetting.playInRotor, false);
    await pass(const Duration(seconds: 1));
    holdGate = Completer<void>();
    settings.set(BoolSetting.playInRotor, true);
    unawaited(playback.play(_song));
    await pass(PlaybackSwitch.holdTimeout * 3);
    expect(sent, <String>['/play rotor-device']);
  });

  group('once turned off or logged out, the page stays gone', () {
    Future<void> expectGone() async {
      page.readyAs = 'late-device';
      await pass(const Duration(minutes: 1));
      expect(page.isLoaded, isFalse);
      expect(steps.last, 'let go, page gone');
      expect(sent, isEmpty);
      expect(spotifyApp.commands, isEmpty);
    }

    test('with buttons waiting for a song to start', () async {
      page.readyAs = null;
      unawaited(playback.play(_song));
      await pass(const Duration(seconds: 1));
      unawaited(playback.togglePlayPause());
      unawaited(playback.skipNext());
      settings.set(BoolSetting.playInRotor, false);
      await expectGone();
    });

    testLoggedIn('with a button pressed as the page goes', () async {
      await pass(const Duration(seconds: 1));
      settings.set(BoolSetting.playInRotor, false);
      unawaited(playback.togglePlayPause());
      await expectGone();
    });

    testLoggedIn('while it looks for a device', () async {
      await pass(const Duration(seconds: 1));
      lookDelay = const Duration(milliseconds: 800);
      unawaited(playback.play(_song));
      await pass(const Duration(milliseconds: 100));
      unawaited(account.logOut());
      await expectGone();
    });

    testLoggedIn('while the keepalive stops', () async {
      final Completer<void> gate = holdGate = Completer<void>();
      settings.set(BoolSetting.playInRotor, false);
      await pass(const Duration(milliseconds: 10));
      settings.set(BoolSetting.playInRotor, true);
      await pass(const Duration(milliseconds: 100));
      unawaited(playback.play(_song));
      await pass(const Duration(milliseconds: 100));
      settings.set(BoolSetting.playInRotor, false);
      gate.complete();
      await expectGone();
    });

    testLoggedIn('and comes back when turned on again', () async {
      settings
        ..set(BoolSetting.playInRotor, false)
        ..set(BoolSetting.playInRotor, true);
      await pass(const Duration(seconds: 1));
      expect(page.isLoaded, isTrue);
      expect(steps.last, startsWith('hold'));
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

  testLoggedIn('what plays in the Spotify app is only asked for while it is in '
      'charge', () async {
    steps.clear();
    await playback.showWhatPlays();
    expect(steps, isNot(contains('show Spotify')));

    settings.set(BoolSetting.playInRotor, false);
    await pass(const Duration(seconds: 1));
    await playback.showWhatPlays();
    expect(steps, contains('show Spotify'));
  });

  testLoggedIn('with the real Live Activity controller, nothing runs beside '
      'the page', () async {
    final FakeNowPlayingActivity activity = FakeNowPlayingActivity();
    final FakeBackgroundKeepalive keepalive = FakeBackgroundKeepalive();
    // The page may only load once both are off, and they may only start
    // again once it's gone.
    final List<String> broken = <String>[];
    void check() {
      if (page.isLoaded && (keepalive.running || activity.shown)) {
        broken.add('${page.calls}');
      }
    }

    late final NowPlayingActivityController controller;
    settings.set(BoolSetting.playInRotor, false);
    await pass(const Duration(seconds: 1));
    final ValueNotifier<bool> yes = ValueNotifier<bool>(true);
    final PlaybackSwitch joined = make(
      hold: () => controller.hold(),
      letGo: () => controller.release(),
    );
    controller = NowPlayingActivityController(
      playback: joined,
      activity: activity,
      keepalive: keepalive,
      settings: settings,
      loggedIn: yes,
      inForeground: yes,
      controls: yes,
    );
    final Timer checks = Timer.periodic(
      const Duration(milliseconds: 1),
      (_) => check(),
    );

    spotifyApp.report(_playerState('spotify:track:x'));
    await pass(const Duration(milliseconds: 10));
    expect(keepalive.running, isTrue);
    expect(activity.shown, isTrue);

    settings.set(BoolSetting.playInRotor, true);
    await pass(const Duration(seconds: 1));
    expect(page.isLoaded, isTrue);
    await joined.play(_song);
    expect(joined.state.value.player!.trackUri, 'spotify:track:a');
    await pass(const Duration(seconds: 1));
    expect(keepalive.running, isFalse);
    expect(activity.shown, isFalse);

    await joined.play(_episode);
    spotifyApp.report(_playerState('spotify:episode:e'));
    await pass(const Duration(seconds: 1));
    expect(keepalive.running, isTrue);
    expect(activity.shown, isTrue);

    await joined.play(_song);
    await pass(const Duration(seconds: 1));
    expect(keepalive.running, isFalse);
    checks.cancel();
    expect(broken, isEmpty);
    await controller.dispose();
  });
}
