import 'dart:async';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart' show DebugPrintCallback, debugPrint;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart' hide test;

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/spotify_playback.dart';
import 'package:rotor/src/playback/spotify_remote.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';

import '../spotify/fakes.dart';
import '../support/fake_time.dart';
import 'fake_spotify_remote.dart';

PlayerState _state(
  String uri, {
  String? name,
  bool paused = false,
  String? context,
  Duration position = Duration.zero,
  bool? shuffling,
}) => PlayerState(
  trackUri: uri,
  trackName: name ?? uri,
  artistName: 'Artist',
  albumName: 'Album',
  position: position,
  duration: const Duration(minutes: 3),
  isPaused: paused,
  contextUri: context,
  isShuffling: shuffling,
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
    Duration episodeSettle = const Duration(milliseconds: 30),
    Duration authorizationGrace = const Duration(milliseconds: 20),
    bool Function()? staysConnectedInBackground,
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
      episodeSettle: episodeSettle,
      resumeSettle: _settle,
      staysConnectedInBackground: staysConnectedInBackground,
    );
    made.errors.listen(errors.add);
    return made;
  }

  setUp(() {
    remote = FakeSpotifyRemote();
    auth = FakeSpotifyAuth(loggedIn: true);
    lifecycle = StreamController<AppLifecycleState>.broadcast();
    errors = <PlaybackError>[];
  });

  setUpInFakeTime(() => playback = make());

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
        // Shuffle may have been on when Spotify started it.
        'setShuffle false',
        'play spotify:playlist:p',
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
    // Runs [body] in fake time, on a playback made inside it, so its
    // timers are fake too.
    void inFakeTime(
      void Function(FakeAsync async) body, {
      String clientId = 'client',
      Duration connectTimeout = const Duration(seconds: 5),
      Duration authorizationGrace = const Duration(seconds: 3),
    }) {
      fakeAsync((FakeAsync async) {
        playback.dispose();
        playback = make(
          clientId: clientId,
          connectTimeout: connectTimeout,
          authorizationGrace: authorizationGrace,
        );
        remote.calls.clear();
        body(async);
        playback.dispose();
        async.flushMicrotasks();
      });
    }

    // As on iOS: inactive first, then the background. With [drop], the
    // bridge's disconnect event arrives too.
    void leave({bool drop = true}) {
      lifecycle
        ..add(AppLifecycleState.inactive)
        ..add(AppLifecycleState.hidden)
        ..add(AppLifecycleState.paused);
      if (drop && remote.connected) {
        remote.dropConnection();
      }
    }

    void comeBack() {
      lifecycle
        ..add(AppLifecycleState.hidden)
        ..add(AppLifecycleState.inactive)
        ..add(AppLifecycleState.resumed);
    }

    void settle(FakeAsync async) => async.elapse(_settle * 2);

    // Lets [future] finish, and checks that it did.
    void finish(FakeAsync async, Future<void> future) {
      bool done = false;
      future.whenComplete(() => done = true);
      async.flushMicrotasks();
      expect(done, isTrue);
    }

    PlaybackConnection connection() => playback.state.value.connection;

    Iterable<String> connects() =>
        remote.calls.where((String call) => call == 'connect');

    Iterable<String> switches() =>
        remote.calls.where((String call) => call.startsWith('authorize'));

    // Connected and playing, then in the background and cleared calls.
    void playThenLeave(FakeAsync async, {bool drop = true}) {
      finish(async, playback.play(const PlayRequest.track('spotify:track:a')));
      leave(drop: drop);
      async.flushMicrotasks();
      remote.calls.clear();
    }

    test('reconnects quietly with the token after a background', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);
        expect(connection(), PlaybackConnection.disconnected);
        remote.player = _state('spotify:track:b');

        comeBack();
        // Not before the app settles.
        async.elapse(_settle ~/ 2);
        expect(remote.calls, isEmpty);
        settle(async);

        expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
        expect(remote.token, 'fake-access-token');
        expect(connection(), PlaybackConnection.connected);
        // The fresh state is read.
        expect(playback.state.value.player?.trackUri, 'spotify:track:b');
        expect(errors, isEmpty);
      });
    });

    test('the background alone marks it disconnected', () {
      inFakeTime((FakeAsync async) {
        // No disconnect event from the bridge.
        playThenLeave(async, drop: false);
        expect(connection(), PlaybackConnection.disconnected);

        comeBack();
        settle(async);

        expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
        expect(connection(), PlaybackConnection.connected);
      });
    });

    test('a button in the background never connects or switches', () {
      final DebugPrintCallback printed = debugPrint;
      final List<String?> log = <String?>[];
      debugPrint = (String? message, {int? wrapWidth}) => log.add(message);
      addTearDown(() => debugPrint = printed);
      inFakeTime((FakeAsync async) {
        playback.dispose();
        playback = make(staysConnectedInBackground: () => true);
        playThenLeave(async, drop: false);
        finish(async, playback.skipNext());
        expect(remote.calls, <String>['skipNext']);
        expect(errors, isEmpty);
        remote.calls.clear();

        // Gone, and only the command finds out.
        remote.connected = false;
        finish(async, playback.skipNext());
        expect(remote.calls, <String>['skipNext']);
        expect(connection(), PlaybackConnection.disconnected);
        remote.calls.clear();

        // Known to be gone.
        finish(async, playback.togglePlayPause());
        finish(async, playback.skipPrevious());
        expect(remote.calls, isEmpty);
        expect(connection(), PlaybackConnection.disconnected);
        // Nothing to show once Rotor is opened again.
        expect(errors, isEmpty);
        expect(
          log.where((String? line) => line!.contains('background')),
          List<String>.filled(
            3,
            'Playback: a button in the background failed: ConnectionLost',
          ),
        );
      });
    });

    test('refresh reports what plays, only while connected', () {
      inFakeTime((FakeAsync async) {
        finish(async, playback.refresh());
        expect(remote.calls, isEmpty);

        finish(
          async,
          playback.play(const PlayRequest.track('spotify:track:a')),
        );
        final DateTime? before = playback.state.value.player!.reportedAt;
        async.elapse(const Duration(minutes: 10));
        finish(async, playback.refresh());
        expect(
          playback.state.value.player!.reportedAt!.difference(before!),
          greaterThanOrEqualTo(const Duration(minutes: 10)),
        );

        remote.failNext['playerState'] = SpotifyRemoteError.connectionLost;
        finish(async, playback.refresh());
        expect(connection(), PlaybackConnection.disconnected);
        expect(errors, isEmpty);
      });
    });

    test('stays connected through a background the bridge stays for', () {
      inFakeTime((FakeAsync async) {
        bool stays = true;
        playback.dispose();
        playback = make(staysConnectedInBackground: () => stays);
        playThenLeave(async, drop: false);
        expect(connection(), PlaybackConnection.connected);

        comeBack();
        settle(async);

        expect(remote.calls, isEmpty);
        expect(connection(), PlaybackConnection.connected);

        // Once the bridge no longer stays, the background drops it again.
        stays = false;
        playThenLeave(async, drop: false);
        expect(connection(), PlaybackConnection.disconnected);
      });
    });

    test('a late disconnect event still ends connected', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async, drop: false);

        comeBack();
        // The bridge's event arrives after the resume.
        remote.dropConnection();
        async.flushMicrotasks();
        settle(async);

        expect(connects(), hasLength(1));
        expect(connection(), PlaybackConnection.connected);
      });
    });

    test('detached counts as a background', () {
      inFakeTime((FakeAsync async) {
        finish(
          async,
          playback.play(const PlayRequest.track('spotify:track:a')),
        );
        lifecycle
          ..add(AppLifecycleState.inactive)
          ..add(AppLifecycleState.detached);
        async.flushMicrotasks();
        expect(connection(), PlaybackConnection.disconnected);
        remote.calls.clear();

        comeBack();
        settle(async);

        expect(connects(), hasLength(1));
      });
    });

    test('never shows connecting while nobody waits', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);
        final List<PlaybackConnection> seen = <PlaybackConnection>[];
        playback.state.addListener(() => seen.add(connection()));

        comeBack();
        settle(async);

        expect(seen, isNot(contains(PlaybackConnection.connecting)));
        expect(connection(), PlaybackConnection.connected);
      });
    });

    test('reconnects when Spotify was playing without a connection', () {
      inFakeTime((FakeAsync async) {
        finish(
          async,
          playback.play(const PlayRequest.track('spotify:track:a')),
        );
        remote.dropConnection();
        async.flushMicrotasks();
        remote.calls.clear();

        leave();
        comeBack();
        settle(async);

        expect(connects(), hasLength(1));
        expect(connection(), PlaybackConnection.connected);
      });
    });

    test('doesn\'t connect when it wasn\'t connected or playing', () {
      inFakeTime((FakeAsync async) {
        remote.report(_state('spotify:track:a', paused: true));
        leave();
        comeBack();
        settle(async);

        expect(remote.calls, isEmpty);
        expect(connection(), PlaybackConnection.disconnected);
      });
    });

    test('doesn\'t connect without a Client ID', () {
      inFakeTime((FakeAsync async) {
        finish(
          async,
          playback.play(const PlayRequest.track('spotify:track:a')),
        );
        errors.clear();
        leave();
        comeBack();
        settle(async);

        expect(remote.calls, isEmpty);
        expect(errors, isEmpty);
      }, clientId: '');
    });

    test('a failure shows no error and doesn\'t switch to Spotify', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);
        remote.running = false;

        comeBack();
        settle(async);

        expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
        expect(switches(), isEmpty);
        expect(errors, isEmpty);
        expect(connection(), PlaybackConnection.disconnected);

        // The next command connects as usual, which may switch to Spotify.
        finish(async, playback.skipNext());
        expect(switches(), hasLength(1));
        expect(remote.calls.last, 'skipNext');
        expect(errors, isEmpty);
      });
    });

    test('a timed-out reconnect makes the next command switch at once', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);
        remote.connectHangs = true;

        comeBack();
        settle(async);
        async.elapse(const Duration(seconds: 5));
        expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
        expect(errors, isEmpty);
        expect(connection(), PlaybackConnection.disconnected);

        // No second token connect and no second timeout.
        finish(async, playback.skipNext());
        expect(remote.calls, <String>[
          'isSpotifyInstalled',
          'connect',
          'isSpotifyInstalled',
          'authorize ',
          'skipNext',
        ]);
        expect(errors, isEmpty);
      });
    });

    test('a command during a reconnect that times out switches at once', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);
        remote.connectHangs = true;

        comeBack();
        settle(async);
        final Future<void> skipped = playback.skipNext();
        async.flushMicrotasks();
        expect(connection(), PlaybackConnection.connecting);
        async.elapse(const Duration(seconds: 5));
        finish(async, skipped);

        expect(connects(), hasLength(1));
        expect(switches(), hasLength(1));
        expect(remote.calls.last, 'skipNext');
        expect(errors, isEmpty);
      });
    });

    test('doesn\'t connect when logged out or without Spotify', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);
        auth.loggedIn = false;
        comeBack();
        settle(async);
        expect(remote.calls, <String>['isSpotifyInstalled']);

        remote.installed = false;
        auth.loggedIn = true;
        remote.calls.clear();
        leave();
        comeBack();
        settle(async);
        expect(remote.calls, <String>['isSpotifyInstalled']);
        expect(errors, isEmpty);
      });
    });

    test('doesn\'t connect while waiting for Spotify\'s return', () {
      inFakeTime((FakeAsync async) {
        finish(
          async,
          playback.play(const PlayRequest.track('spotify:track:a')),
        );
        remote.dropConnection();
        remote.running = false;
        remote.authorizes = false;
        final Future<void> skipped = playback.skipNext();
        async.flushMicrotasks();
        expect(remote.isAuthorizing, isTrue);
        remote.calls.clear();

        // Rotor switches to Spotify, then the user comes back.
        leave();
        comeBack();
        settle(async);

        expect(remote.calls, isEmpty);
        remote.returnFromSpotify();
        finish(async, skipped);
        expect(connects(), isEmpty);
        expect(errors, isEmpty);
      });
    });

    test('doesn\'t connect after the user declined in Spotify', () {
      inFakeTime((FakeAsync async) {
        finish(
          async,
          playback.play(const PlayRequest.track('spotify:track:a')),
        );
        remote.dropConnection();
        remote.running = false;
        remote.authorizes = false;
        final Future<void> skipped = playback.skipNext();
        async.flushMicrotasks();

        leave();
        async.flushMicrotasks();
        comeBack();
        async.flushMicrotasks();
        // Spotify returns at once with a refusal.
        unawaited(remote.cancelAuthorization());
        finish(async, skipped);
        expect(errors, <PlaybackError>[const ConnectionCancelled()]);
        remote.calls.clear();
        settle(async);

        expect(remote.calls, isEmpty);
      });
    });

    test('the grace after coming back stops waiting for Spotify', () {
      inFakeTime((FakeAsync async) {
        remote.running = false;
        remote.authorizes = false;
        final Future<void> played = playback.play(
          const PlayRequest.track('spotify:track:a'),
        );
        async.flushMicrotasks();
        leave();
        comeBack();
        async.elapse(const Duration(milliseconds: 900));
        expect(remote.calls, isNot(contains('cancelAuthorization')));

        async.elapse(const Duration(milliseconds: 200));
        finish(async, played);
        expect(remote.calls, contains('cancelAuthorization'));
        expect(errors, <PlaybackError>[const ConnectionCancelled()]);
      }, authorizationGrace: const Duration(seconds: 1));
    });

    test('doesn\'t connect while a connection is being made', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);
        final Completer<void> gate = Completer<void>();
        remote.connectGate = gate;

        comeBack();
        async.flushMicrotasks();
        // A command connects before the reconnect starts.
        final Future<void> skipped = playback.skipNext();
        async.flushMicrotasks();
        expect(connection(), PlaybackConnection.connecting);
        settle(async);
        gate.complete();
        finish(async, skipped);

        expect(connects(), hasLength(1));
        expect(remote.calls.last, 'skipNext');
        expect(errors, isEmpty);
      });
    });

    test('a command pressed during the reconnect waits for it', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);
        final Completer<void> gate = Completer<void>();
        remote.connectGate = gate;

        comeBack();
        settle(async);
        expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
        final Future<void> skipped = playback.skipNext();
        async.flushMicrotasks();
        // Someone waits now, so it shows.
        expect(connection(), PlaybackConnection.connecting);
        expect(remote.calls, isNot(contains('skipNext')));

        gate.complete();
        finish(async, skipped);

        expect(remote.calls, <String>[
          'isSpotifyInstalled',
          'connect',
          'skipNext',
        ]);
        expect(switches(), isEmpty);
        expect(errors, isEmpty);
      });
    });

    test('a newer selection replaces one waiting behind the reconnect', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);
        final Completer<void> gate = Completer<void>();
        remote.connectGate = gate;

        comeBack();
        settle(async);
        final Future<void> first = playback.play(
          const PlayRequest.track('spotify:track:first'),
        );
        final Future<void> second = playback.play(
          const PlayRequest.track('spotify:track:second'),
        );
        gate.complete();
        finish(async, Future.wait(<Future<void>>[first, second]));

        expect(remote.calls, contains('play spotify:track:second'));
        expect(remote.calls, isNot(contains('play spotify:track:first')));
        expect(errors, isEmpty);
      });
    });

    test('a failed reconnect doesn\'t drop a command waiting for it', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);
        final Completer<void> gate = Completer<void>();
        remote.connectGate = gate;
        remote.running = false;

        comeBack();
        settle(async);
        final Future<void> skipped = playback.skipNext();
        gate.complete();
        remote.connectGate = null;
        finish(async, skipped);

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
    });

    test('leaving again while it connects disconnects', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);
        // Paused, so only the disconnect makes the next return reconnect.
        remote.report(_state('spotify:track:a', paused: true));
        async.flushMicrotasks();
        final Completer<void> gate = Completer<void>();
        remote.connectGate = gate;

        comeBack();
        settle(async);
        leave(drop: false);
        async.flushMicrotasks();
        gate.complete();
        async.flushMicrotasks();

        expect(remote.calls, <String>[
          'isSpotifyInstalled',
          'connect',
          'disconnect',
        ]);
        expect(remote.connected, isFalse);
        expect(connection(), PlaybackConnection.disconnected);
        expect(errors, isEmpty);

        // The next return reconnects, though Spotify is paused.
        remote.connectGate = null;
        remote.calls.clear();
        comeBack();
        settle(async);
        expect(connects(), hasLength(1));
        expect(connection(), PlaybackConnection.connected);
      });
    });

    test('Control Center while it connects keeps the connection', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);
        final Completer<void> gate = Completer<void>();
        remote.connectGate = gate;

        comeBack();
        settle(async);
        lifecycle.add(AppLifecycleState.inactive);
        async.flushMicrotasks();
        gate.complete();
        async.flushMicrotasks();
        lifecycle.add(AppLifecycleState.resumed);
        async.flushMicrotasks();

        expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);
        expect(remote.connected, isTrue);
        expect(connection(), PlaybackConnection.connected);
      });
    });

    test('a quiet timeout counts only until Rotor leaves again', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);
        remote.connectHangs = true;
        comeBack();
        settle(async);
        async.elapse(const Duration(seconds: 5));
        expect(remote.calls, <String>['isSpotifyInstalled', 'connect']);

        // Paused meanwhile, so the next return doesn't reconnect.
        remote.report(_state('spotify:track:a', paused: true));
        async.flushMicrotasks();
        remote.connectHangs = false;
        leave();
        comeBack();
        settle(async);
        remote.calls.clear();

        // Spotify may be running again: the token is tried first.
        finish(async, playback.skipNext());
        expect(remote.calls, <String>[
          'isSpotifyInstalled',
          'connect',
          'skipNext',
        ]);
        expect(switches(), isEmpty);
        expect(errors, isEmpty);
      });
    });

    test('a quick flip back to the background cancels it', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);

        for (int flip = 0; flip < 5; flip++) {
          comeBack();
          async.elapse(_settle ~/ 2);
          leave();
        }
        settle(async);
        expect(remote.calls, isEmpty);

        comeBack();
        settle(async);
        expect(connects(), hasLength(1));
      });
    });

    test('Control Center and notifications don\'t reconnect', () {
      inFakeTime((FakeAsync async) {
        finish(
          async,
          playback.play(const PlayRequest.track('spotify:track:a')),
        );
        remote.calls.clear();

        for (int pull = 0; pull < 5; pull++) {
          lifecycle
            ..add(AppLifecycleState.inactive)
            ..add(AppLifecycleState.resumed);
        }
        settle(async);

        expect(remote.calls, isEmpty);
        expect(connection(), PlaybackConnection.connected);
      });
    });

    test('several resumes reconnect once', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);
        final Completer<void> gate = Completer<void>();
        remote.connectGate = gate;

        comeBack();
        settle(async);
        // Back again while the reconnect runs.
        lifecycle
          ..add(AppLifecycleState.inactive)
          ..add(AppLifecycleState.hidden)
          ..add(AppLifecycleState.inactive)
          ..add(AppLifecycleState.resumed);
        settle(async);
        gate.complete();
        settle(async);

        expect(connects(), hasLength(1));
      });
    });

    test('dispose cancels a reconnect and stops listening', () {
      inFakeTime((FakeAsync async) {
        playThenLeave(async);

        comeBack();
        playback.dispose();
        settle(async);

        expect(remote.calls, <String>['cancelAuthorization', 'disconnect']);
        expect(lifecycle.hasListener, isFalse);
      });
    });
  });

  group('letting go of the Spotify app', () {
    const PlayRequest song = PlayRequest.track('spotify:track:a');

    test('disconnects, and a return does not connect again', () async {
      await playback.play(song);
      playback.release();
      await Future<void>.delayed(Duration.zero);
      expect(remote.connected, isFalse);
      expect(playback.state.value.connection, PlaybackConnection.disconnected);
      expect(playback.state.value.player!.isPaused, isTrue);

      remote.calls.clear();
      for (final AppLifecycleState state in const <AppLifecycleState>[
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.resumed,
      ]) {
        lifecycle.add(state);
        await Future<void>.delayed(Duration.zero);
      }
      await Future<void>.delayed(_settle * 5);
      expect(remote.calls, isEmpty);

      await playback.play(song);
      expect(remote.connected, isTrue);
      expect(errors, isEmpty);
    });

    test('drops a selection that is connecting, without opening it', () async {
      remote.connectGate = Completer<void>();
      final Future<void> played = playback.play(song);
      final Future<void> skipped = playback.skipNext();
      await Future<void>.delayed(Duration.zero);
      playback.release();
      // The token connect fails, which otherwise opens Spotify.
      remote
        ..running = false
        ..connectGate!.complete();
      await played;
      await skipped;
      expect(remote.calls, isNot(contains(startsWith('authorize'))));
      expect(remote.calls, isNot(contains(startsWith('play'))));
      expect(errors, isEmpty);
    });

    test('pauses the music first, when asked to', () async {
      await playback.play(song);
      remote.report(_state('spotify:track:a'));
      await Future<void>.delayed(Duration.zero);
      remote.calls.clear();
      playback.release(pauses: true);
      await Future<void>.delayed(Duration.zero);
      expect(remote.calls, <String>['pause', 'disconnect']);
    });

    test('pauses nothing without a connection, or when it is paused', () async {
      playback.release(pauses: true);
      await Future<void>.delayed(Duration.zero);
      expect(remote.calls, isEmpty);
      await playback.play(song);
      remote.report(_state('spotify:track:a', paused: true));
      await Future<void>.delayed(Duration.zero);
      remote.calls.clear();
      playback.release(pauses: true);
      await Future<void>.delayed(Duration.zero);
      expect(remote.calls, <String>['disconnect']);
    });

    test('does not wait long for a pause that is not answered', () async {
      await playback.play(song);
      remote.report(_state('spotify:track:a'));
      await Future<void>.delayed(Duration.zero);
      remote.pauseHangs = true;
      playback.release(pauses: true);
      await Future<void>.delayed(SpotifyPlayback.releaseTimeout * 2);
      expect(remote.connected, isFalse);
      expect(errors, isEmpty);
    });

    test('drops a selection whose connection comes after all', () async {
      remote.connectGate = Completer<void>();
      final Future<void> played = playback.play(song);
      await Future<void>.delayed(Duration.zero);
      playback.release();
      remote.connectGate!.complete();
      await played;
      await Future<void>.delayed(Duration.zero);
      expect(remote.calls, isNot(contains(startsWith('play'))));
      expect(remote.connected, isFalse);
      expect(errors, isEmpty);
    });

    test('keeps a selection made after it, while one before ends', () async {
      const PlayRequest later = PlayRequest.track('spotify:episode:later');
      remote.connectGate = Completer<void>();
      final Future<void> before = playback.play(song);
      await Future<void>.delayed(Duration.zero);
      playback.release();
      final Future<void> after = playback.play(later);
      final Completer<void> gate = remote.connectGate!;
      remote
        ..connectGate = null
        ..failNext['connect'] = SpotifyRemoteError.connectionFailed;
      gate.completeError(
        const SpotifyRemoteException(SpotifyRemoteError.connectionFailed),
      );
      await before;
      await after;
      expect(
        remote.calls.where((String call) => call.contains('later')),
        isNotEmpty,
      );
      expect(remote.calls, isNot(contains(contains('spotify:track:a'))));
      expect(errors, isEmpty);
    });

    test('drops a selection that would connect again', () async {
      await playback.play(song);
      remote
        ..calls.clear()
        ..running = false
        ..failNext['play'] = SpotifyRemoteError.connectionLost;
      // Let go of once the play finds the connection gone.
      bool released = false;
      playback.state.addListener(() {
        if (!released &&
            playback.state.value.connection ==
                PlaybackConnection.disconnected) {
          released = true;
          playback.release();
        }
      });
      await playback.play(const PlayRequest.track('spotify:track:b'));
      expect(released, isTrue);
      expect(remote.calls, contains('play spotify:track:b'));
      expect(remote.calls, isNot(contains(startsWith('authorize'))));
      expect(errors, isEmpty);
    });

    test('is not undone by a quiet connection that ends after it', () async {
      await playback.play(song);
      lifecycle
        ..add(AppLifecycleState.inactive)
        ..add(AppLifecycleState.paused);
      await Future<void>.delayed(Duration.zero);
      remote
        ..dropConnection()
        ..connectGate = Completer<void>();
      lifecycle.add(AppLifecycleState.resumed);
      await Future<void>.delayed(_settle * 2);
      playback.release();
      remote.connectGate!.complete();
      await Future<void>.delayed(_settle);
      expect(playback.state.value.connection, PlaybackConnection.disconnected);
      expect(playback.state.value.player!.isPaused, isTrue);
      expect(remote.connected, isFalse);
    });

    test('gives up waiting for Spotify to return', () async {
      remote
        ..running = false
        ..authorizes = false;
      final Future<void> played = playback.play(song);
      await Future<void>.delayed(const Duration(milliseconds: 1));
      expect(remote.isAuthorizing, isTrue);
      playback.release();
      await played;
      expect(remote.isAuthorizing, isFalse);
      expect(errors, isEmpty);
    });

    test('does nothing when it was never connected', () async {
      playback.release();
      await Future<void>.delayed(Duration.zero);
      expect(remote.calls, isEmpty);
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

    test('a whole playlist plays in order after a shuffle', () async {
      remote.shuffling = true;

      await playback.play(const PlayRequest.context('spotify:playlist:p'));

      expect(remote.calls.skip(2), <String>[
        'setShuffle false',
        'play spotify:playlist:p',
      ]);
      expect(remote.shuffling, isFalse);
    });

    test('a track leaves shuffle as it is', () async {
      remote.shuffling = true;

      await playback.play(const PlayRequest.track('spotify:track:a'));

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

    for (final String uri in <String>[
      'spotify:artist:a',
      'spotify:playlist:a',
      'spotify:album:a',
    ]) {
      test('plays $uri, or says so when Spotify refuses it', () async {
        await playback.play(PlayRequest.shuffle(uri));
        expect(remote.calls.skip(2), <String>['setShuffle true', 'play $uri']);
        expect(errors, isEmpty);

        remote.refusedUris.add(uri);
        await playback.play(PlayRequest.shuffle(uri));
        expect(errors, <PlaybackError>[const PlayRefused()]);
      });
    }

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

    group('what plays already', () {
      const String album = 'spotify:album:a';
      const Duration minute = Duration(minutes: 1);

      /// A state of the same song, unless [track] is another.
      PlayerState at(
        Duration position, {
        String track = 'spotify:track:old',
        String context = album,
        bool paused = false,
        bool? shuffling = true,
      }) => _state(
        track,
        context: context,
        position: position,
        paused: paused,
        shuffling: shuffling,
      );

      /// Shuffles [uri] while [before] plays, after which Spotify reports
      /// [after], and answers whether that counts as started.
      Future<bool> starts(
        PlayerState before,
        PlayerState after, {
        String uri = album,
      }) async {
        remote.player = before;
        remote.stateAfterPlay = (_) => after;
        errors.clear();
        await playback.play(PlayRequest.shuffle(uri));
        return errors.isEmpty;
      }

      test('plays on with shuffle on or unknown', () async {
        expect(await starts(at(minute), at(minute)), isTrue);
        expect(await starts(at(minute), at(minute, shuffling: null)), isTrue);
      });

      test('fails when it plays on with shuffle off', () async {
        expect(await starts(at(minute), at(minute, shuffling: false)), isFalse);
      });

      test('starts at once with another song or from its start', () async {
        expect(
          await starts(
            at(minute),
            at(Duration.zero, track: 'spotify:track:new', shuffling: false),
          ),
          isTrue,
        );
        expect(
          await starts(at(minute), at(Duration.zero, shuffling: false)),
          isTrue,
        );
      });

      test('starts at once when it was paused and plays on', () async {
        expect(
          await starts(at(minute, paused: true), at(minute, shuffling: false)),
          isTrue,
        );
      });

      test('fails when it stays paused', () async {
        expect(
          await starts(at(minute, paused: true), at(minute, paused: true)),
          isFalse,
        );
      });

      test('fails when another album plays on', () async {
        const String other = 'spotify:album:other';
        expect(
          await starts(at(minute, context: other), at(minute, context: other)),
          isFalse,
        );
      });

      test('Shuffle Songs lets a liked song play on', () async {
        // By whichever name Spotify gives the liked songs.
        final PlayerState liked = at(
          minute,
          context: 'spotify:collection:tracks',
        );
        remote.player = liked;
        remote.stateAfterPlay = (_) => liked;

        await playback.play(likedSongs);

        expect(remote.calls.skip(2), <String>[
          'setShuffle true',
          'play spotify:user:me:collection',
        ]);
        expect(errors, isEmpty);
      });

      test('a switch to Spotify counts like any other start', () async {
        remote.running = false;
        // The album plays on, from before the switch until after it.
        remote.player = at(minute);
        remote.stateAfterPlay = (_) => at(minute);
        await playback.play(const PlayRequest.shuffle(album));

        expect(remote.calls, <String>[
          'isSpotifyInstalled',
          'connect',
          'authorize $album',
          'setShuffle true',
          'play $album',
        ]);
        expect(errors, isEmpty);
      });

      test('a switch to Spotify doesn\'t hide that shuffle is off', () async {
        remote.running = false;
        remote.player = at(minute, shuffling: false);
        remote.stateAfterPlay = (_) => at(minute, shuffling: false);
        await playback.play(const PlayRequest.shuffle(album));

        expect(errors, <PlaybackError>[const PlayRefused()]);
      });
    });

    group('a whole playlist after a switch to Spotify', () {
      const String uri = 'spotify:playlist:p';

      Future<List<String>> callsAfter(PlayerState? player) async {
        remote.running = false;
        remote.player = player;
        await playback.play(const PlayRequest.context(uri));
        expect(errors, isEmpty);
        return remote.calls.skip(3).toList();
      }

      const List<String> again = <String>['setShuffle false', 'play $uri'];

      test('plays on when shuffle was off', () async {
        expect(
          await callsAfter(
            _state('spotify:track:a', context: uri, shuffling: false),
          ),
          isEmpty,
        );
      });

      test('starts again when shuffle was on', () async {
        expect(
          await callsAfter(
            _state('spotify:track:a', context: uri, shuffling: true),
          ),
          again,
        );
      });

      test('starts again when Spotify does not say', () async {
        expect(
          await callsAfter(_state('spotify:track:a', context: uri)),
          again,
        );
      });

      test('starts when Spotify plays something else', () async {
        expect(
          await callsAfter(
            _state(
              'spotify:track:a',
              context: 'spotify:album:b',
              shuffling: false,
            ),
          ),
          again,
        );
      });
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

  group('podcast speed', () {
    PlayerState episode(String uri, {bool paused = false}) => PlayerState(
      trackUri: uri,
      trackName: 'Episode',
      artistName: 'Show',
      albumName: 'Show',
      position: Duration.zero,
      duration: const Duration(minutes: 40),
      isPaused: paused,
      isEpisode: true,
    );

    List<String> speeds() => remote.calls
        .where((String call) => call.startsWith('setPodcastPlaybackSpeed'))
        .toList();

    test('by default nothing is sent', () async {
      await playback.play(const PlayRequest.track('spotify:episode:e'));
      remote.report(episode('spotify:episode:e'));
      await pumpEventQueue();

      expect(speeds(), isEmpty);
    });

    test('is sent once connected, and never connects itself', () async {
      playback.podcastSpeed = 1.5;
      await pumpEventQueue();

      expect(remote.calls, isEmpty);
      expect(playback.state.value.connection, PlaybackConnection.disconnected);

      await playback.play(const PlayRequest.track('spotify:track:a'));
      await pumpEventQueue();

      expect(remote.calls.take(3), <String>[
        'isSpotifyInstalled',
        'connect',
        'setPodcastPlaybackSpeed 1.5',
      ]);
      expect(speeds(), hasLength(1));
    });

    test('is sent for each new episode, once', () async {
      playback.podcastSpeed = 2;
      await playback.play(const PlayRequest.track('spotify:track:a'));
      await pumpEventQueue();
      expect(speeds(), hasLength(1));

      remote.report(episode('spotify:episode:one'));
      await pumpEventQueue();
      expect(speeds(), <String>[
        'setPodcastPlaybackSpeed 2.0',
        'setPodcastPlaybackSpeed 2.0',
      ]);

      // A pause or a seek in the same episode, or a song, sends nothing.
      remote
        ..report(episode('spotify:episode:one', paused: true))
        ..report(_state('spotify:track:b'));
      await pumpEventQueue();
      expect(speeds(), hasLength(2));

      remote.report(episode('spotify:episode:two'));
      await pumpEventQueue();
      expect(speeds(), hasLength(3));
    });

    test('an episode playing when it connects gets it once', () async {
      remote.player = episode('spotify:episode:one');
      playback.podcastSpeed = 0.8;

      await playback.togglePlayPause();
      await pumpEventQueue();

      expect(speeds(), <String>['setPodcastPlaybackSpeed 0.8']);
    });

    test('a change is sent at once while connected', () async {
      playback.podcastSpeed = 1;
      await playback.play(const PlayRequest.track('spotify:episode:e'));
      remote.report(episode('spotify:episode:e'));
      await pumpEventQueue();
      final int sent = speeds().length;

      playback.podcastSpeed = 1.5;
      await pumpEventQueue();
      expect(speeds().skip(sent), <String>['setPodcastPlaybackSpeed 1.5']);

      // The same speed again sends nothing.
      playback.podcastSpeed = 1.5;
      await pumpEventQueue();
      expect(speeds().skip(sent), hasLength(1));
      expect(playback.podcastSpeed, 1.5);
    });

    test('is sent again after the connection drops', () async {
      playback.podcastSpeed = 1.2;
      await playback.play(const PlayRequest.track('spotify:episode:e'));
      remote.report(episode('spotify:episode:e'));
      await pumpEventQueue();
      final int sent = speeds().length;

      remote.dropConnection();
      await pumpEventQueue();
      // Not connected: a change waits for the connection.
      playback.podcastSpeed = 1.5;
      await pumpEventQueue();
      expect(speeds(), hasLength(sent));

      await playback.skipNext();
      await pumpEventQueue();
      expect(speeds().skip(sent), <String>['setPodcastPlaybackSpeed 1.5']);
    });

    test('switching to a speed and back to Spotify\'s stops sending', () async {
      await playback.play(const PlayRequest.track('spotify:track:a'));
      await pumpEventQueue();
      expect(speeds(), isEmpty);

      playback.podcastSpeed = 1.5;
      await pumpEventQueue();
      expect(speeds(), <String>['setPodcastPlaybackSpeed 1.5']);

      // Nothing is restored, and later episodes send nothing.
      playback.podcastSpeed = null;
      remote.report(episode('spotify:episode:one'));
      await pumpEventQueue();
      remote.dropConnection();
      await pumpEventQueue();
      await playback.skipNext();
      await pumpEventQueue();

      expect(speeds(), hasLength(1));
      expect(playback.podcastSpeed, isNull);
    });

    test('a refused speed shows no error, and is retried once per '
        'episode', () async {
      remote.alwaysFail['setPodcastPlaybackSpeed'] =
          SpotifyRemoteError.requestFailed;
      playback.podcastSpeed = 2;

      await playback.play(const PlayRequest.track('spotify:episode:e'));
      remote.report(episode('spotify:episode:e'));
      await pumpEventQueue();
      expect(speeds(), hasLength(2));

      // The episode's next state tries once more, and then no more.
      remote.report(episode('spotify:episode:e', paused: true));
      await pumpEventQueue();
      expect(speeds(), hasLength(3));
      remote.report(episode('spotify:episode:e'));
      await pumpEventQueue();
      await playback.togglePlayPause();
      await pumpEventQueue();

      expect(speeds(), hasLength(3));
      expect(errors, isEmpty);
      expect(playback.state.value.connection, PlaybackConnection.connected);
      expect(remote.calls.last, 'pause');
    });

    test('without a bridge it fails quietly', () async {
      remote.alwaysFail['setPodcastPlaybackSpeed'] =
          SpotifyRemoteError.unavailable;
      playback.podcastSpeed = 1.5;

      await playback.play(const PlayRequest.track('spotify:track:a'));
      await pumpEventQueue();

      expect(speeds(), hasLength(1));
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
