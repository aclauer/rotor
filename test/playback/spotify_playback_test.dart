import 'dart:async';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';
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

const Duration _settle = Duration(milliseconds: 20);

void main() {
  late FakeSpotifyRemote remote;
  late FakeSpotifyAuth auth;
  late StreamController<AppLifecycleState> lifecycle;
  late SpotifyPlayback playback;
  late List<PlaybackError> errors;

  SpotifyPlayback make({
    String clientId = 'client',
    Duration connectTimeout = const Duration(seconds: 5),
    Duration startCheckTimeout = const Duration(milliseconds: 50),
    Duration authorizationGrace = const Duration(milliseconds: 20),
  }) {
    final SpotifyPlayback made = SpotifyPlayback(
      remote: remote,
      auth: auth,
      clientId: clientId,
      redirectUri: Uri.parse('rotor-dev://callback'),
      appLifecycle: lifecycle.stream,
      connectTimeout: connectTimeout,
      authorizationGrace: authorizationGrace,
      startCheckTimeout: startCheckTimeout,
      resumeSettle: _settle,
    );
    made.errors.listen(errors.add);
    return made;
  }

  setUp(() {
    remote = FakeSpotifyRemote();
    auth = FakeSpotifyAuth(loggedIn: true);
    lifecycle = StreamController<AppLifecycleState>.broadcast();
    errors = <PlaybackError>[];
    playback = make();
  });

  tearDown(() {
    playback.dispose();
    unawaited(lifecycle.close());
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
      lifecycle.add(AppLifecycleState.resumed);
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
      lifecycle.add(AppLifecycleState.resumed);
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
      expect(lifecycle.hasListener, isTrue);

      playback.dispose();
      await played;

      expect(remote.calls, contains('cancelAuthorization'));
      expect(remote.calls.last, 'disconnect');
      expect(lifecycle.hasListener, isFalse);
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

  group('coming back to the foreground', () {
    // As on iOS: inactive first, then the background.
    void leave() {
      lifecycle
        ..add(AppLifecycleState.inactive)
        ..add(AppLifecycleState.hidden)
        ..add(AppLifecycleState.paused);
      // The bridge disconnects in the background.
      if (remote.connected) {
        remote.dropConnection();
      }
    }

    void comeBack() {
      lifecycle
        ..add(AppLifecycleState.hidden)
        ..add(AppLifecycleState.inactive)
        ..add(AppLifecycleState.resumed);
    }

    Future<void> settle() async {
      await Future<void>.delayed(_settle * 3);
      await pumpEventQueue();
    }

    Iterable<String> connects() =>
        remote.calls.where((String call) => call == 'connect');

    Iterable<String> switches() =>
        remote.calls.where((String call) => call.startsWith('authorize'));

    test('reconnects quietly with the token after a background', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      leave();
      await pumpEventQueue();
      expect(playback.state.value.connection, PlaybackConnection.disconnected);
      remote.calls.clear();
      remote.player = _state('spotify:track:b');

      comeBack();
      // Not before the app settles.
      expect(remote.calls, isEmpty);
      await settle();

      expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
      expect(remote.token, 'fake-access-token');
      expect(playback.state.value.connection, PlaybackConnection.connected);
      // Now Playing gets the fresh state.
      expect(playback.state.value.player?.trackUri, 'spotify:track:b');
      expect(errors, isEmpty);
    });

    test('never shows connecting while it reconnects', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      leave();
      final List<PlaybackConnection> seen = <PlaybackConnection>[];
      playback.state.addListener(
        () => seen.add(playback.state.value.connection),
      );

      comeBack();
      await settle();

      expect(seen, isNot(contains(PlaybackConnection.connecting)));
      expect(playback.state.value.connection, PlaybackConnection.connected);
    });

    test('reconnects when Spotify was playing without a connection', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      remote.dropConnection();
      await pumpEventQueue();
      remote.calls.clear();

      leave();
      comeBack();
      await settle();

      expect(connects(), hasLength(1));
      expect(playback.state.value.connection, PlaybackConnection.connected);
    });

    test('doesn\'t connect when it wasn\'t connected or playing', () async {
      remote.report(_state('spotify:track:a', paused: true));
      leave();
      comeBack();
      await settle();

      expect(remote.calls, isEmpty);
      expect(playback.state.value.connection, PlaybackConnection.disconnected);
    });

    test('a failure shows no error and doesn\'t switch to Spotify', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      leave();
      remote.running = false;
      remote.calls.clear();

      comeBack();
      await settle();

      expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
      expect(switches(), isEmpty);
      expect(errors, isEmpty);
      expect(playback.state.value.connection, PlaybackConnection.disconnected);

      // The next command connects as usual, which may switch to Spotify.
      await playback.skipNext();
      expect(switches(), hasLength(1));
      expect(remote.calls.last, 'skipNext');
      expect(errors, isEmpty);
    });

    test('a connection that takes too long is ended quietly', () async {
      playback.dispose();
      playback = make(connectTimeout: const Duration(milliseconds: 20));
      await playback.play(const PlayRequest.track('spotify:track:a'));
      leave();
      remote.connectHangs = true;
      remote.calls.clear();

      comeBack();
      await settle();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await pumpEventQueue();

      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'disconnect',
      ]);
      expect(errors, isEmpty);
      expect(playback.state.value.connection, PlaybackConnection.disconnected);
    });

    test('doesn\'t connect when logged out or without Spotify', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      leave();
      auth.loggedIn = false;
      remote.calls.clear();
      comeBack();
      await settle();
      expect(remote.calls, <String>['isSpotifyInstalled']);

      remote.installed = false;
      auth.loggedIn = true;
      remote.calls.clear();
      leave();
      comeBack();
      await settle();
      expect(remote.calls, <String>['isSpotifyInstalled']);
      expect(errors, isEmpty);
    });

    test('doesn\'t connect while waiting for Spotify\'s return', () async {
      playback.dispose();
      playback = make(authorizationGrace: const Duration(seconds: 1));
      await playback.play(const PlayRequest.track('spotify:track:a'));
      remote.dropConnection();
      await pumpEventQueue();
      remote.running = false;
      remote.authorizes = false;
      final Future<void> played = playback.skipNext();
      await pumpEventQueue();
      expect(remote.isAuthorizing, isTrue);
      remote.calls.clear();

      // Rotor switches to Spotify, then the user comes back.
      leave();
      comeBack();
      await settle();

      expect(remote.calls, isEmpty);
      remote.returnFromSpotify();
      await played;
      expect(connects(), isEmpty);
      expect(errors, isEmpty);
    });

    test('doesn\'t connect while a connection is being made', () async {
      playback.dispose();
      playback = make(connectTimeout: const Duration(seconds: 1));
      await playback.play(const PlayRequest.track('spotify:track:a'));
      leave();
      remote.calls.clear();
      final Completer<void> gate = Completer<void>();
      remote.connectGate = gate;

      comeBack();
      // A command connects before the reconnect starts.
      final Future<void> skipped = playback.skipNext();
      await pumpEventQueue();
      expect(playback.state.value.connection, PlaybackConnection.connecting);
      await settle();
      gate.complete();
      await skipped;
      await pumpEventQueue();

      expect(connects(), hasLength(1));
      expect(remote.calls.last, 'skipNext');
      expect(errors, isEmpty);
    });

    test('a command pressed during the reconnect waits for it', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      leave();
      remote.calls.clear();
      final Completer<void> gate = Completer<void>();
      remote.connectGate = gate;

      comeBack();
      await settle();
      expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
      final Future<void> skipped = playback.skipNext();
      await pumpEventQueue();
      expect(remote.calls, isNot(contains('skipNext')));

      gate.complete();
      await skipped;

      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'skipNext',
      ]);
      expect(switches(), isEmpty);
      expect(errors, isEmpty);
    });

    test('a failed reconnect doesn\'t drop a command waiting for it', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      leave();
      remote.calls.clear();
      final Completer<void> gate = Completer<void>();
      remote.connectGate = gate;
      remote.running = false;

      comeBack();
      await settle();
      final Future<void> skipped = playback.skipNext();
      gate.complete();
      remote.connectGate = null;
      await skipped;

      expect(remote.calls, <String>[
        'isSpotifyInstalled',
        'connect',
        'isSpotifyInstalled',
        'connect',
        'authorize ',
        'skipNext',
      ]);
      expect(errors, isEmpty);
    });

    test('a quick flip back to the background cancels it', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      leave();
      remote.calls.clear();

      for (int flip = 0; flip < 5; flip++) {
        comeBack();
        leave();
      }
      await settle();
      expect(remote.calls, isEmpty);

      comeBack();
      await settle();
      expect(connects(), hasLength(1));
    });

    test('Control Center and notifications don\'t reconnect', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      remote.calls.clear();

      for (int pull = 0; pull < 5; pull++) {
        lifecycle
          ..add(AppLifecycleState.inactive)
          ..add(AppLifecycleState.resumed);
      }
      await settle();

      expect(remote.calls, isEmpty);
      expect(playback.state.value.connection, PlaybackConnection.connected);
    });

    test('several resumes reconnect once', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      leave();
      remote.calls.clear();
      final Completer<void> gate = Completer<void>();
      remote.connectGate = gate;

      comeBack();
      await settle();
      // Back again while the reconnect runs.
      lifecycle
        ..add(AppLifecycleState.inactive)
        ..add(AppLifecycleState.hidden)
        ..add(AppLifecycleState.inactive)
        ..add(AppLifecycleState.resumed);
      await settle();
      gate.complete();
      await settle();

      expect(connects(), hasLength(1));
    });

    test('dispose cancels a reconnect and stops listening', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      leave();
      remote.calls.clear();

      comeBack();
      playback.dispose();
      await settle();

      expect(remote.calls, <String>['cancelAuthorization', 'disconnect']);
      expect(lifecycle.hasListener, isFalse);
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
        'playInContext spotify:playlist:p 3',
      ]);
    });

    test('a context that starts another track plays the track alone', () async {
      remote.stateAfterPlay = _state;

      await playback.play(_inPlaylist);

      expect(remote.calls.skip(2), <String>[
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
