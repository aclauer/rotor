import 'dart:async';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/spotify_playback.dart';
import 'package:rotor/src/playback/spotify_remote.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';

import '../spotify/fakes.dart';
import 'fake_spotify_remote.dart';

PlayerState _state(
  String uri, {
  String? name,
  bool paused = false,
  String? context,
}) => PlayerState(
  trackUri: uri,
  trackName: name ?? uri,
  artistName: 'Artist',
  albumName: 'Album',
  position: Duration.zero,
  duration: const Duration(minutes: 3),
  isPaused: paused,
  contextUri: context,
);

const PlayRequest _inPlaylist = PlayRequest.inContext(
  contextUri: 'spotify:playlist:p',
  trackUri: 'spotify:track:t',
  index: 3,
  trackName: 'Song',
);

void main() {
  late FakeSpotifyRemote remote;
  late FakeSpotifyAuth auth;
  late StreamController<void> resumes;
  late SpotifyPlayback playback;
  late List<PlaybackError> errors;

  SpotifyPlayback make({
    String clientId = 'client',
    Duration connectTimeout = const Duration(seconds: 5),
    Duration startCheckTimeout = const Duration(milliseconds: 50),
    Duration episodeSettle = const Duration(milliseconds: 30),
  }) {
    final SpotifyPlayback made = SpotifyPlayback(
      remote: remote,
      auth: auth,
      clientId: clientId,
      redirectUri: Uri.parse('rotor-dev://callback'),
      appResumed: resumes.stream,
      connectTimeout: connectTimeout,
      authorizationGrace: const Duration(milliseconds: 20),
      startCheckTimeout: startCheckTimeout,
      episodeSettle: episodeSettle,
    );
    made.errors.listen(errors.add);
    return made;
  }

  setUp(() {
    remote = FakeSpotifyRemote();
    auth = FakeSpotifyAuth(loggedIn: true);
    resumes = StreamController<void>.broadcast();
    errors = <PlaybackError>[];
    playback = make();
  });

  tearDown(() {
    playback.dispose();
    unawaited(resumes.close());
  });

  group('connecting', () {
    test('uses Rotor\'s token without leaving the app', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'play spotify:track:a',
      ]);
      expect(remote.token, 'fake-access-token');
      expect(playback.state.value.connection, PlaybackConnection.connected);
      expect(errors, isEmpty);
    });

    test('connects once for several commands', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      await playback.skipNext();

      expect(
        remote.calls.where((String call) => call == 'connect'),
        hasLength(1),
      );
    });

    test('switches to Spotify when it isn\'t running, then plays', () async {
      remote.running = false;

      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        // Spotify starts the track itself, so it isn't started twice.
        'authorize spotify:track:a',
      ]);
      expect(errors, isEmpty);
    });

    test('switches to Spotify when not logged in', () async {
      auth.loggedIn = false;

      await playback.play(const PlayRequest.context('spotify:playlist:p'));

      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'authorize spotify:playlist:p',
      ]);
    });

    test('fails when Spotify isn\'t installed', () async {
      remote.installed = false;

      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(errors, <PlaybackError>[const SpotifyNotInstalled()]);
      expect(errors.single.message, "Spotify isn't installed.");
      expect(remote.calls, <String>['isSpotifyInstalled']);
      expect(playback.state.value.connection, PlaybackConnection.disconnected);
    });

    test('fails where there is no Spotify bridge', () async {
      remote.failNext['isSpotifyInstalled'] = SpotifyRemoteError.unavailable;

      await playback.togglePlayPause();

      expect(errors, <PlaybackError>[const PlaybackUnavailable()]);
      expect(errors.single.message, "Spotify isn't available on this device.");
    });

    test('fails without a Client ID', () async {
      playback.dispose();
      playback = make(clientId: '');
      remote.calls.clear();

      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(errors.single, isA<PlaybackNotSetUp>());
      expect(errors.single.message, const SpotifyConfigMissing().message);
      expect(remote.calls, isEmpty);
    });

    test('fails when the user declines in Spotify', () async {
      remote.running = false;
      remote.authorizeError = SpotifyRemoteError.cancelled;

      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(errors, <PlaybackError>[const ConnectionCancelled()]);
      expect(playback.state.value.connection, PlaybackConnection.disconnected);
    });

    test('fails when Spotify returns an error', () async {
      remote.running = false;
      remote.authorizeError = SpotifyRemoteError.authorizationFailed;

      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(errors, <PlaybackError>[const ConnectionFailed()]);
    });

    test('stops waiting when the user comes back without approving', () async {
      remote.running = false;
      remote.authorizes = false;

      final Future<void> played = playback.play(
        const PlayRequest.track('spotify:track:a'),
      );
      await pumpEventQueue();
      expect(playback.state.value.connection, PlaybackConnection.connecting);
      resumes.add(null);
      await played;

      expect(remote.calls, contains('cancelAuthorization'));
      expect(errors, <PlaybackError>[const ConnectionCancelled()]);
      expect(playback.state.value.connection, PlaybackConnection.disconnected);
    });

    test('switches to Spotify when connecting takes too long', () async {
      playback.dispose();
      playback = make(connectTimeout: const Duration(milliseconds: 20));
      remote.calls.clear();
      remote.connectHangs = true;

      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'authorize spotify:track:a',
      ]);
      expect(errors, isEmpty);
      expect(playback.state.value.connection, PlaybackConnection.connected);
    });

    test(
      'plays itself when the switch finds Spotify connected already',
      () async {
        remote.running = false;
        remote.alreadyConnected = true;

        await playback.play(const PlayRequest.track('spotify:track:a'));

        expect(remote.calls, <String>[
          'isSpotifyInstalled',
          'connect',
          'authorize spotify:track:a',
          'play spotify:track:a',
        ]);
      },
    );

    test('the newest selection wins while connecting', () async {
      remote.running = false;
      remote.authorizes = false;

      final Future<void> first = playback.play(
        const PlayRequest.track('spotify:track:a'),
      );
      await pumpEventQueue();
      expect(remote.isAuthorizing, isTrue);
      final Future<void> second = playback.play(
        const PlayRequest.track('spotify:track:b'),
      );
      final Future<void> third = playback.play(
        const PlayRequest.track('spotify:track:c'),
      );
      remote.returnFromSpotify();
      await Future.wait(<Future<void>>[first, second, third]);

      // Spotify started a, then Rotor plays only the newest selection.
      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'authorize spotify:track:a',
        'play spotify:track:c',
      ]);
      expect(errors, isEmpty);
    });

    test(
      'a button pressed between selections keeps its place (next)',
      () async {
        remote.running = false;
        remote.authorizes = false;

        final Future<void> first = playback.play(
          const PlayRequest.track('spotify:track:a'),
        );
        await pumpEventQueue();
        final Future<void> skipped = playback.skipNext();
        final Future<void> second = playback.play(
          const PlayRequest.track('spotify:track:b'),
        );
        expect(identical(first, second), isFalse);
        remote.returnFromSpotify();
        await Future.wait(<Future<void>>[first, skipped, second]);

        expect(remote.calls, <String>[
          'isSpotifyInstalled',
          'connect',
          'authorize spotify:track:a',
          'skipNext',
          'play spotify:track:b',
        ]);
        expect(errors, isEmpty);
      },
    );

    test(
      'a button pressed between selections keeps its place (play/pause)',
      () async {
        remote.running = false;
        remote.authorizes = false;

        final Future<void> first = playback.play(
          const PlayRequest.track('spotify:track:a'),
        );
        await pumpEventQueue();
        final Future<void> toggled = playback.togglePlayPause();
        final Future<void> second = playback.play(
          const PlayRequest.track('spotify:track:b'),
        );
        remote.returnFromSpotify();
        await Future.wait(<Future<void>>[first, toggled, second]);

        expect(remote.calls, <String>[
          'isSpotifyInstalled',
          'connect',
          'authorize spotify:track:a',
          'resume',
          'play spotify:track:b',
        ]);
        expect(errors, isEmpty);
      },
    );

    test('a failed connection drops what queued behind it', () async {
      remote.running = false;
      remote.authorizes = false;

      final Future<void> played = playback.play(
        const PlayRequest.track('spotify:track:a'),
      );
      await pumpEventQueue();
      final Future<void> skipped = playback.skipNext();
      final Future<void> paused = playback.togglePlayPause();
      final Future<void> replaced = playback.play(
        const PlayRequest.track('spotify:track:b'),
      );
      resumes.add(null);
      await Future.wait(<Future<void>>[played, skipped, paused, replaced]);

      expect(errors, <PlaybackError>[const ConnectionCancelled()]);
      expect(
        remote.calls.where((String call) => call.startsWith('authorize')),
        hasLength(1),
      );
      expect(remote.calls, isNot(contains('skipNext')));

      // A later command tries again.
      remote.authorizes = true;
      await playback.skipNext();
      expect(remote.calls.last, 'skipNext');
    });

    test('dispose stops waiting for the return from Spotify', () async {
      remote.running = false;
      remote.authorizes = false;
      final Future<void> played = playback.play(
        const PlayRequest.track('spotify:track:a'),
      );
      await pumpEventQueue();
      expect(resumes.hasListener, isTrue);

      playback.dispose();
      await played;

      expect(remote.calls, contains('cancelAuthorization'));
      expect(remote.calls.last, 'disconnect');
      expect(resumes.hasListener, isFalse);
      expect(errors, isEmpty);
    });

    test('nothing connects after dispose', () async {
      playback.dispose();
      remote.calls.clear();

      await playback.play(const PlayRequest.track('spotify:track:a'));
      await playback.skipNext();

      expect(remote.calls, isEmpty);
      expect(errors, isEmpty);
    });

    test('fails when the account isn\'t Premium', () async {
      remote.premium = false;

      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(errors, <PlaybackError>[const PremiumRequired()]);
      expect(remote.calls, isNot(contains('play spotify:track:a')));
    });

    test('reads the player state once connected', () async {
      remote.player = _state('spotify:track:now', paused: true);

      await playback.skipNext();

      expect(playback.state.value.player?.trackUri, 'spotify:track:now');
    });
  });

  group('a lost connection', () {
    test('a disconnect is shown, and the next command reconnects', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      remote.dropConnection();
      await pumpEventQueue();
      expect(playback.state.value.connection, PlaybackConnection.disconnected);
      expect(errors, isEmpty);

      await playback.skipNext();

      expect(
        remote.calls.where((String call) => call == 'connect'),
        hasLength(2),
      );
      expect(remote.calls.last, 'skipNext');
      expect(errors, isEmpty);
    });

    test('a command that finds it gone reconnects and retries once', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      // Gone without an event.
      remote.connected = false;

      await playback.skipNext();

      expect(remote.calls.skip(3), <String>[
        'skipNext',
        'isSpotifyInstalled',
        'connect',
        'skipNext',
      ]);
      expect(errors, isEmpty);
    });

    test('fails when it is lost again', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      remote.alwaysFail['skipNext'] = SpotifyRemoteError.connectionLost;

      await playback.skipNext();

      expect(
        remote.calls.where((String call) => call == 'skipNext'),
        hasLength(2),
      );
      expect(errors, <PlaybackError>[const ConnectionLost()]);
      expect(errors.single.message, 'Lost the connection to Spotify.');
    });
  });

  group('playing', () {
    test(
      'an unexpected failure shows a message and keeps the queue going',
      () async {
        await playback.skipPrevious();
        remote.throwNext['skipNext'] = StateError('bad answer');

        final Future<void> skipped = playback.skipNext();
        await expectLater(skipped, completes);
        await playback.skipPrevious();

        expect(errors, <PlaybackError>[const PlayRefused()]);
        expect(remote.calls.last, 'skipPrevious');
      },
    );

    test('another track of the context falls back at once', () async {
      playback.dispose();
      playback = make(startCheckTimeout: const Duration(seconds: 30));
      remote.stateAfterPlay = (String uri) =>
          _state('spotify:track:wrong', context: 'spotify:playlist:p');

      await playback.play(_inPlaylist).timeout(const Duration(seconds: 5));

      expect(remote.calls.skip(4), <String>[
        'setShuffle false',
        'playInContext spotify:playlist:p 3',
        'play spotify:track:t',
      ]);
    });

    test('a disconnect while checking the start ends the command', () async {
      playback.dispose();
      playback = make(startCheckTimeout: const Duration(seconds: 30));
      await playback.skipNext();
      remote.reportsAfterPlay = false;

      final Future<void> played = playback.play(_inPlaylist);
      await pumpEventQueue();
      remote.dropConnection();
      await played.timeout(const Duration(seconds: 5));

      expect(errors, isEmpty);
      expect(remote.calls.last, 'playInContext spotify:playlist:p 3');
      // The queue goes on, and the next command reconnects.
      await playback.skipNext();
      expect(remote.calls.last, 'skipNext');
    });

    test('a refused Liked Songs context tries the other name first', () async {
      remote.failNext['playInContext'] = SpotifyRemoteError.contextFailed;
      remote.stateAfterPlay = (String uri) => _state('spotify:track:t');

      await playback.play(
        const PlayRequest.inContext(
          contextUri: 'spotify:user:me:collection',
          alternativeContextUri: 'spotify:collection:tracks',
          trackUri: 'spotify:track:t',
          index: 4,
        ),
      );

      expect(remote.calls.skip(2), <String>[
        'setShuffle false',
        'playInContext spotify:user:me:collection 4',
        'playInContext spotify:collection:tracks 4',
      ]);
      expect(errors, isEmpty);
    });

    test('a refused command fails with a message', () async {
      remote.failNext['play'] = SpotifyRemoteError.requestFailed;

      await playback.play(const PlayRequest.track('spotify:track:a'));

      expect(errors, <PlaybackError>[const PlayRefused()]);
      expect(errors.single.message, "Spotify couldn't play that.");
      expect(playback.state.value.connection, PlaybackConnection.connected);
    });

    test(
      'a context plays from the index when Spotify starts the track',
      () async {
        remote.stateAfterPlay = (String uri) => _state('spotify:track:t');

        await playback.play(_inPlaylist);

        expect(remote.calls.skip(2), <String>[
          'setShuffle false',
          'playInContext spotify:playlist:p 3',
        ]);
        expect(errors, isEmpty);
      },
    );

    test('a track Spotify reports right away is seen at once', () async {
      remote.stateAfterPlay = (String uri) => _state('spotify:track:t');

      await playback.play(_inPlaylist);

      // Only the read after connecting: the check didn't have to ask.
      expect(remote.playerStateCalls, 1);
    });

    test('a relinked track is recognized by its name', () async {
      remote.stateAfterPlay = (String uri) =>
          _state('spotify:track:other', name: 'Song');

      await playback.play(_inPlaylist);

      expect(remote.calls.skip(2), <String>[
        'setShuffle false',
        'playInContext spotify:playlist:p 3',
      ]);
    });

    test('a context that starts another track plays the track alone', () async {
      remote.stateAfterPlay = _state;

      await playback.play(_inPlaylist);

      expect(remote.calls.skip(2), <String>[
        'setShuffle false',
        'playInContext spotify:playlist:p 3',
        'play spotify:track:t',
      ]);
      expect(errors, isEmpty);
    });

    test('a context Spotify refuses plays the track alone', () async {
      remote.failNext['playInContext'] = SpotifyRemoteError.contextFailed;

      await playback.play(
        const PlayRequest.inContext(
          contextUri: 'spotify:user:me:collection',
          trackUri: 'spotify:track:t',
          index: 0,
        ),
      );

      expect(remote.calls.skip(2), <String>[
        'setShuffle false',
        'playInContext spotify:user:me:collection 0',
        'play spotify:track:t',
      ]);
      expect(errors, isEmpty);
    });

    test('player states update the state and the stream', () async {
      final List<PlayerState> states = <PlayerState>[];
      playback.playerStates.listen(states.add);

      await playback.play(const PlayRequest.track('spotify:track:a'));
      remote.report(_state('spotify:track:b', paused: true));
      await pumpEventQueue();

      expect(states.map((PlayerState state) => state.trackUri), <String>[
        'spotify:track:a',
        'spotify:track:b',
      ]);
      expect(playback.state.value.player?.isPaused, isTrue);
    });

    test('commands run one at a time, in order', () async {
      unawaited(playback.play(const PlayRequest.track('spotify:track:a')));
      unawaited(playback.skipNext());
      await playback.skipPrevious();

      expect(remote.calls.skip(2), <String>[
        'play spotify:track:a',
        'skipNext',
        'skipPrevious',
      ]);
    });
  });

  group('shuffle for a selection', () {
    test('a song in a context turns shuffle off first', () async {
      remote.shuffling = true;
      remote.stateAfterPlay = (String uri) => _state('spotify:track:t');

      await playback.play(_inPlaylist);

      expect(remote.calls.skip(2), <String>[
        'setShuffle false',
        'playInContext spotify:playlist:p 3',
      ]);
      expect(remote.shuffling, isFalse);
    });

    test('a refused shuffle off still plays the song', () async {
      remote.failNext['setShuffle'] = SpotifyRemoteError.requestFailed;
      remote.stateAfterPlay = (String uri) => _state('spotify:track:t');

      await playback.play(_inPlaylist);

      expect(remote.calls.last, 'playInContext spotify:playlist:p 3');
      expect(errors, isEmpty);
    });

    test('a track or a whole playlist leaves shuffle as it is', () async {
      remote.shuffling = true;

      await playback.play(const PlayRequest.track('spotify:track:a'));
      await playback.play(const PlayRequest.context('spotify:playlist:p'));

      expect(remote.calls, isNot(contains(startsWith('setShuffle'))));
      expect(remote.shuffling, isTrue);
    });
  });

  group('shuffling', () {
    const PlayRequest likedSongs = PlayRequest.shuffle(
      'spotify:user:me:collection',
      alternativeContextUri: 'spotify:collection:tracks',
      fallbackTrackUri: 'spotify:track:liked',
    );

    test('turns shuffle on, then plays the context', () async {
      await playback.play(likedSongs);

      expect(remote.calls.skip(2), <String>[
        'setShuffle true',
        'play spotify:user:me:collection',
      ]);
      expect(remote.shuffling, isTrue);
      expect(errors, isEmpty);
    });

    test('plays the context again after a switch to Spotify', () async {
      remote.running = false;

      await playback.play(likedSongs);

      // The switch started it before shuffle was on.
      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'authorize spotify:user:me:collection',
        'setShuffle true',
        'play spotify:user:me:collection',
      ]);
    });

    test('a refused context tries the other name', () async {
      remote.failNext['play'] = SpotifyRemoteError.contextFailed;

      await playback.play(likedSongs);

      expect(remote.calls.skip(2), <String>[
        'setShuffle true',
        'play spotify:user:me:collection',
        'play spotify:collection:tracks',
      ]);
      expect(errors, isEmpty);
    });

    test('plays the fallback track when both names are refused', () async {
      remote.refusedUris.addAll(<String>[
        'spotify:user:me:collection',
        'spotify:collection:tracks',
      ]);

      await playback.play(likedSongs);

      expect(remote.calls.skip(2), <String>[
        'setShuffle true',
        'play spotify:user:me:collection',
        'play spotify:collection:tracks',
        'play spotify:track:liked',
      ]);
      expect(remote.shuffling, isTrue);
      expect(errors, isEmpty);
    });

    test('a context accepted but never started moves on', () async {
      remote.player = _state('spotify:track:old');
      remote.silentUris.add('spotify:user:me:collection');

      await playback.play(likedSongs);

      expect(remote.calls.skip(2), <String>[
        'setShuffle true',
        'play spotify:user:me:collection',
        'play spotify:collection:tracks',
      ]);
      expect(errors, isEmpty);
    });

    test('plays the fallback track when no context starts', () async {
      remote.player = _state('spotify:track:old');
      remote.silentUris.addAll(<String>[
        'spotify:user:me:collection',
        'spotify:collection:tracks',
      ]);

      await playback.play(likedSongs);

      expect(remote.calls.last, 'play spotify:track:liked');
      expect(errors, isEmpty);
    });

    test('a context Spotify reports starting counts, by its URI', () async {
      remote.player = _state('spotify:track:old');
      // The same track as before, but now from the collection.
      remote.stateAfterPlay = (String uri) =>
          _state('spotify:track:old', context: uri);

      await playback.play(likedSongs);

      expect(remote.calls.skip(2), <String>[
        'setShuffle true',
        'play spotify:user:me:collection',
      ]);
    });

    test('fails when nothing starts and there is no fallback', () async {
      remote.player = _state('spotify:track:old');
      remote.silentUris.add('spotify:collection:tracks');

      await playback.play(
        const PlayRequest.shuffle('spotify:collection:tracks'),
      );

      expect(errors, <PlaybackError>[const PlayRefused()]);
    });

    test('fails when every URI is refused', () async {
      remote.alwaysFail['play'] = SpotifyRemoteError.contextFailed;

      await playback.play(
        const PlayRequest.shuffle(
          'spotify:user:me:collection',
          alternativeContextUri: 'spotify:collection:tracks',
        ),
      );

      expect(remote.calls.skip(2), <String>[
        'setShuffle true',
        'play spotify:user:me:collection',
        'play spotify:collection:tracks',
      ]);
      expect(errors, <PlaybackError>[const PlayRefused()]);
    });

    test('plays nothing when shuffle can\'t be turned on', () async {
      remote.failNext['setShuffle'] = SpotifyRemoteError.requestFailed;

      await playback.play(likedSongs);

      expect(remote.calls.skip(2), <String>['setShuffle true']);
      expect(errors, <PlaybackError>[const PlayRefused()]);
    });

    test('needs Premium', () async {
      remote.premium = false;

      await playback.play(likedSongs);

      expect(remote.calls, isNot(contains('setShuffle true')));
      expect(errors, <PlaybackError>[const PremiumRequired()]);
    });
  });

  group('the buttons', () {
    test('play/pause resumes when paused and pauses when playing', () async {
      remote.player = _state('spotify:track:a', paused: true);
      await playback.togglePlayPause();
      expect(remote.calls.last, 'resume');

      remote.report(_state('spotify:track:a'));
      await pumpEventQueue();
      await playback.togglePlayPause();
      expect(remote.calls.last, 'pause');
    });

    test('play/pause with nothing known resumes', () async {
      await playback.togglePlayPause();

      expect(remote.calls.last, 'resume');
    });

    test('play/pause after switching to Spotify leaves it playing', () async {
      remote.running = false;

      await playback.togglePlayPause();

      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'authorize ',
      ]);
    });

    test('previous and next skip', () async {
      await playback.skipPrevious();
      await playback.skipNext();

      expect(remote.calls.skip(2), <String>['skipPrevious', 'skipNext']);
    });
  });

  group('seeking', () {
    test('seeks in milliseconds, connecting first', () async {
      await playback.seek(const Duration(minutes: 1, milliseconds: 500));

      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'seekTo 60500',
      ]);
    });

    test('never seeks before the start', () async {
      await playback.seek(const Duration(seconds: -3));

      expect(remote.calls.last, 'seekTo 0');
    });

    test('a refused seek fails with a message', () async {
      remote.failNext['seekTo'] = SpotifyRemoteError.requestFailed;

      await playback.seek(Duration.zero);

      expect(errors, <PlaybackError>[const PlayRefused()]);
    });
  });

  group('resuming an episode', () {
    const String episode = 'spotify:episode:e';
    const Duration resumeAt = Duration(minutes: 25, seconds: 30);
    PlayerState episodeAt(Duration position, {bool canSeek = true}) =>
        PlayerState(
          trackUri: episode,
          trackName: 'Episode',
          artistName: 'The Show',
          albumName: '',
          position: position,
          duration: const Duration(minutes: 45),
          isPaused: false,
          isEpisode: true,
          canSeek: canSeek,
        );

    test(
      'seeks to the resume point when Spotify starts at the beginning',
      () async {
        remote.stateAfterPlay = (_) => episodeAt(Duration.zero);

        await playback.play(
          const PlayRequest.track(episode, resumeAt: resumeAt),
        );

        expect(remote.calls, <String>[
          'isSpotifyInstalled',
          'connect',
          'play $episode',
          'seekTo 1530000',
        ]);
        expect(errors, isEmpty);
      },
    );

    test('leaves it when Spotify resumed it itself', () async {
      remote.stateAfterPlay = (_) =>
          episodeAt(resumeAt - const Duration(seconds: 3));

      await playback.play(const PlayRequest.track(episode, resumeAt: resumeAt));

      expect(remote.calls.last, 'play $episode');
    });

    test('leaves it when Spotify is further along', () async {
      remote.stateAfterPlay = (_) =>
          episodeAt(resumeAt + const Duration(minutes: 5));

      await playback.play(const PlayRequest.track(episode, resumeAt: resumeAt));

      expect(remote.calls.last, 'play $episode');
    });

    test(
      'never seeks without a resume point, as for a played episode',
      () async {
        remote.stateAfterPlay = (_) => episodeAt(Duration.zero);

        await playback.play(const PlayRequest.track(episode));

        expect(remote.calls.last, 'play $episode');
        expect(remote.playerStateCalls, 1); // Only the connect's read.
      },
    );

    test('reads the player state when Spotify reports nothing', () async {
      remote.silentUris.add(episode);
      remote.player = episodeAt(Duration.zero);

      await playback.play(const PlayRequest.track(episode, resumeAt: resumeAt));

      expect(remote.calls.last, 'seekTo 1530000');
    });

    test('leaves another track playing as it is', () async {
      remote.silentUris.add(episode);
      remote.player = _state('spotify:track:other');

      await playback.play(const PlayRequest.track(episode, resumeAt: resumeAt));

      expect(remote.calls.last, 'play $episode');
    });

    test('seeks after a switch to Spotify started the episode', () async {
      remote.running = false;
      remote.player = episodeAt(Duration.zero);

      await playback.play(const PlayRequest.track(episode, resumeAt: resumeAt));

      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'authorize $episode',
        'seekTo 1530000',
      ]);
    });

    test('seeks an episode played in a playlist', () async {
      remote.stateAfterPlay = (_) => episodeAt(Duration.zero);

      await playback.play(
        const PlayRequest.inContext(
          contextUri: 'spotify:playlist:p',
          trackUri: episode,
          index: 2,
          resumeAt: resumeAt,
        ),
      );

      expect(remote.calls.skip(2), <String>[
        'setShuffle false',
        'playInContext spotify:playlist:p 2',
        'seekTo 1530000',
      ]);
    });

    test('doesn\'t seek where Spotify doesn\'t allow it', () async {
      remote.stateAfterPlay = (_) => episodeAt(Duration.zero, canSeek: false);

      await playback.play(const PlayRequest.track(episode, resumeAt: resumeAt));

      expect(remote.calls.last, 'play $episode');
    });

    test('a refused seek still plays, with no error', () async {
      remote.stateAfterPlay = (_) => episodeAt(Duration.zero);
      remote.failNext['seekTo'] = SpotifyRemoteError.requestFailed;

      await playback.play(const PlayRequest.track(episode, resumeAt: resumeAt));

      expect(remote.calls.last, 'seekTo 1530000');
      expect(errors, isEmpty);
    });

    test('a state from before the play doesn\'t count', () async {
      // The episode is already loaded at its resume point, as when the user
      // continues what they listened to last, and the connect reads it.
      remote.player = episodeAt(resumeAt);
      remote.stateAfterPlay = (_) => episodeAt(Duration.zero);

      await playback.play(const PlayRequest.track(episode, resumeAt: resumeAt));

      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'play $episode',
        'seekTo 1530000',
      ]);
    });

    test('a state from before the play doesn\'t count, nor a song\'s shuffle '
        'off', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      remote.report(episodeAt(resumeAt));
      await pumpEventQueue();
      remote.stateAfterPlay = (_) => episodeAt(Duration.zero);

      await playback.play(
        const PlayRequest.inContext(
          contextUri: 'spotify:playlist:p',
          trackUri: episode,
          index: 2,
          resumeAt: resumeAt,
        ),
      );

      expect(remote.calls.last, 'seekTo 1530000');
    });

    test(
      'doesn\'t seek when Spotify resumes it just after reporting 0:00',
      () async {
        remote.stateAfterPlay = (_) => episodeAt(Duration.zero);

        final Future<void> done = playback.play(
          const PlayRequest.track(episode, resumeAt: resumeAt),
        );
        await Future<void>.delayed(const Duration(milliseconds: 5));
        remote.report(episodeAt(resumeAt - const Duration(seconds: 2)));
        await done;

        expect(remote.calls.last, 'play $episode');
      },
    );

    test('seeks when the next state is still at the start', () async {
      remote.stateAfterPlay = (_) => episodeAt(Duration.zero);

      final Future<void> done = playback.play(
        const PlayRequest.track(episode, resumeAt: resumeAt),
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      remote.report(episodeAt(const Duration(seconds: 1)));
      await done;

      expect(remote.calls.last, 'seekTo 1530000');
    });

    test('another track starting while settling isn\'t sought', () async {
      remote.stateAfterPlay = (_) => episodeAt(Duration.zero);

      final Future<void> done = playback.play(
        const PlayRequest.track(episode, resumeAt: resumeAt),
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      // As from the lock screen, Control Center or headphones.
      remote.report(_state('spotify:track:next'));
      await done;

      expect(remote.calls.last, 'play $episode');
      expect(remote.calls, isNot(contains(startsWith('seekTo'))));
    });

    test('a lost connection while settling leaves it as it is', () async {
      remote.stateAfterPlay = (_) => episodeAt(Duration.zero);

      final Future<void> done = playback.play(
        const PlayRequest.track(episode, resumeAt: resumeAt),
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      remote.dropConnection();
      await done;

      expect(remote.calls.last, 'play $episode');
    });

    test('a lost connection while waiting leaves it as it is', () async {
      remote.silentUris.add(episode);
      final Future<void> done = playback.play(
        const PlayRequest.track(episode, resumeAt: resumeAt),
      );
      await pumpEventQueue();
      remote.player = episodeAt(Duration.zero);
      remote.dropConnection();
      await done;

      expect(remote.calls.last, 'play $episode');
      expect(errors, isEmpty);
    });
  });

  group('player states', () {
    test('are stamped with the time they arrive', () async {
      DateTime now = DateTime.utc(2026, 11, 30, 8);
      final List<PlayerState> states = <PlayerState>[];
      await withClock(Clock(() => now), () async {
        playback.playerStates.listen(states.add);
        await playback.play(const PlayRequest.track('spotify:track:a'));
        await pumpEventQueue();
        expect(playback.state.value.player?.reportedAt, now);

        now = now.add(const Duration(seconds: 5));
        remote.report(_state('spotify:track:b'));
        await pumpEventQueue();
      });

      expect(playback.state.value.player?.reportedAt, now);
      expect(states.last.reportedAt, now);
    });
  });

  group('cover images', () {
    final Uint8List png = Uint8List.fromList(<int>[1, 2, 3]);

    Future<void> connect() =>
        playback.play(const PlayRequest.track('spotify:track:a'));

    test('come from Spotify while connected, once per image', () async {
      await connect();
      remote.images['spotify:image:a'] = png;

      expect(await playback.fetchImage('spotify:image:a'), png);
      expect(await playback.fetchImage('spotify:image:a'), png);

      expect(
        remote.calls.where((String call) => call.startsWith('fetchImage')),
        <String>['fetchImage spotify:image:a'],
      );
      expect(errors, isEmpty);
    });

    test('give null without a connection, and don\'t connect', () async {
      expect(await playback.fetchImage('spotify:image:a'), isNull);

      expect(remote.calls, isEmpty);
    });

    test('a failed image gives null and is asked for again', () async {
      await connect();

      expect(await playback.fetchImage('spotify:image:a'), isNull);
      remote.images['spotify:image:a'] = png;
      expect(await playback.fetchImage('spotify:image:a'), png);

      expect(
        remote.calls.where((String call) => call.startsWith('fetchImage')),
        hasLength(2),
      );
      expect(errors, isEmpty);
    });

    test('keeps only the most recently used', () async {
      await connect();
      for (int i = 0; i <= SpotifyPlayback.imageCacheSize; i++) {
        remote.images['spotify:image:$i'] = png;
      }
      for (int i = 0; i < SpotifyPlayback.imageCacheSize; i++) {
        await playback.fetchImage('spotify:image:$i');
      }
      // Image 0 is used again, so image 1 is the oldest.
      await playback.fetchImage('spotify:image:0');
      await playback.fetchImage(
        'spotify:image:${SpotifyPlayback.imageCacheSize}',
      );
      remote.calls.clear();

      await playback.fetchImage('spotify:image:0');
      await playback.fetchImage('spotify:image:1');

      expect(remote.calls, <String>['fetchImage spotify:image:1']);
    });
  });
}
