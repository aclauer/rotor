import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/playback/now_playing_activity.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

import '../support/fake_playback.dart';

/// Records the activity's calls. [shown] says whether it shows now; set
/// [allowStart] or [dismissed] to make starts or updates fail.
class FakeNowPlayingActivity implements NowPlayingActivity {
  final List<String> calls = <String>[];
  NowPlayingContent? content;
  bool allowStart = true;
  bool dismissed = false;

  /// Whether iOS ended it.
  bool ended = false;

  /// Makes it refuse covers, and [coverGate] makes it slow to take them.
  bool refusesCovers = false;
  Completer<void>? coverGate;

  ActivityStatus _status() {
    if (content != null && !dismissed && !ended) {
      return ActivityStatus.showing;
    }
    content = null;
    return dismissed ? ActivityStatus.dismissed : ActivityStatus.ended;
  }

  @override
  Future<ActivityStatus> check() async {
    calls.add('check');
    return _status();
  }

  /// The cover it was given, and for which image.
  (String, Uint8List)? cover;

  /// Makes every call hang until it completes, if set.
  Completer<void>? gate;

  bool get shown => content != null;

  @override
  Future<bool> setCover(String imageRef, Uint8List cover) async {
    calls.add('setCover');
    await coverGate?.future;
    if (refusesCovers || content?.imageRef != imageRef) {
      return false;
    }
    this.cover = (imageRef, cover);
    return true;
  }

  @override
  Future<bool> start(NowPlayingContent content) async {
    calls.add('start');
    if (!allowStart) {
      return false;
    }
    this.content = content;
    return true;
  }

  @override
  Future<ActivityStatus> update(NowPlayingContent content) async {
    calls.add('update');
    final ActivityStatus status = _status();
    if (status == ActivityStatus.showing) {
      this.content = content;
    }
    return status;
  }

  @override
  Future<void> end() async {
    calls.add('end');
    await gate?.future;
    content = null;
  }
}

class FakeBackgroundKeepalive implements BackgroundKeepalive {
  bool running = false;
  int starts = 0;

  /// Makes starts fail when false.
  bool canStart = true;

  @override
  Future<bool> start() async {
    starts++;
    running = canStart;
    return canStart;
  }

  @override
  Future<void> stop() async => running = false;
}

PlayerState _player({
  String uri = 'spotify:track:a',
  String name = 'Song A',
  bool paused = false,
  Duration position = Duration.zero,
}) => PlayerState(
  trackUri: uri,
  trackName: name,
  artistName: 'Artist',
  albumName: 'Album',
  imageRef: 'image:$uri',
  position: position,
  duration: const Duration(minutes: 3),
  isPaused: paused,
);

void main() {
  late FakePlayback playback;
  late FakeNowPlayingActivity activity;
  late FakeBackgroundKeepalive keepalive;
  late RotorSettings settings;
  late ValueNotifier<bool> loggedIn;
  late ValueNotifier<bool> inForeground;
  late ValueNotifier<bool> controls;
  late ValueNotifier<bool> playsHere;
  late NowPlayingActivityController controller;

  /// Runs [body] in fake time with a fresh controller.
  void run(void Function(FakeAsync async) body) {
    fakeAsync((FakeAsync async) {
      playback = FakePlayback();
      activity = FakeNowPlayingActivity();
      keepalive = FakeBackgroundKeepalive();
      settings = RotorSettings.inMemory();
      loggedIn = ValueNotifier<bool>(true);
      inForeground = ValueNotifier<bool>(true);
      controls = ValueNotifier<bool>(true);
      playsHere = ValueNotifier<bool>(false);
      controller = NowPlayingActivityController(
        playback: playback,
        activity: activity,
        keepalive: keepalive,
        settings: settings,
        loggedIn: loggedIn,
        inForeground: inForeground,
        controls: controls,
        playsHere: playsHere,
      );
      async.flushMicrotasks();
      body(async);
      controller.dispose();
      async.flushMicrotasks();
    }, initialTime: DateTime.utc(2026, 12, 1, 8));
  }

  test('while held, neither runs, and both come back after', () {
    run((FakeAsync async) {
      playback.report(_player());
      async.flushMicrotasks();
      expect(keepalive.running, isTrue);
      expect(activity.shown, isTrue);

      bool isHeld = false;
      controller.hold().then((_) => isHeld = true);
      async.flushMicrotasks();
      expect(isHeld, isTrue);
      expect(keepalive.running, isFalse);
      expect(activity.shown, isFalse);

      playback.report(_player(uri: 'spotify:track:b'));
      async.elapse(const Duration(minutes: 1));
      expect(keepalive.running, isFalse);
      expect(activity.shown, isFalse);

      controller.release();
      async.flushMicrotasks();
      expect(keepalive.running, isTrue);
      expect(activity.shown, isTrue);
    });
  });

  test('a hold waits for a keepalive that is starting to stop', () {
    run((FakeAsync async) {
      playback.report(_player());
      bool? ranWhenHeld;
      controller.hold().then((_) => ranWhenHeld = keepalive.running);
      async.flushMicrotasks();
      expect(ranWhenHeld, isFalse);
    });
  });

  group('the activity', () {
    test('starts when Spotify plays with Rotor in the foreground', () {
      run((FakeAsync async) {
        playback.report(_player(position: const Duration(seconds: 12)));
        async.flushMicrotasks();

        expect(activity.calls, <String>['start']);
        expect(
          activity.content,
          NowPlayingContent(
            title: 'Song A',
            artist: 'Artist',
            album: 'Album',
            duration: const Duration(minutes: 3),
            position: const Duration(seconds: 12),
            positionAt: clock.now(),
            isPaused: false,
            imageRef: 'image:spotify:track:a',
            trackUri: 'spotify:track:a',
            controlsEnabled: true,
          ),
        );
        expect(controller.isShowing, isTrue);
      });
    });

    test('waits, with the keepalive, until Rotor is used', () {
      run((FakeAsync async) {
        controls.value = false;
        playback.report(_player());
        async.elapse(const Duration(minutes: 1));
        expect(activity.calls, isEmpty);
        expect(keepalive.starts, 0);

        controls.value = true;
        async.flushMicrotasks();
        expect(activity.calls, contains('start'));
        expect(keepalive.running, isTrue);
      });
    });

    test('does not start for a paused state', () {
      run((FakeAsync async) {
        playback.report(_player(paused: true));
        async.flushMicrotasks();

        expect(activity.calls, isEmpty);
      });
    });

    test('does not start in the background, but does on return', () {
      run((FakeAsync async) {
        inForeground.value = false;
        playback.report(_player());
        async.flushMicrotasks();
        expect(activity.calls, isEmpty);

        inForeground.value = true;
        async.flushMicrotasks();
        expect(activity.calls, <String>['start']);
      });
    });

    test('tries again on the next state when a start fails', () {
      run((FakeAsync async) {
        activity.allowStart = false;
        playback.report(_player());
        async.flushMicrotasks();
        activity.allowStart = true;
        playback.report(_player(uri: 'spotify:track:b'));
        async.flushMicrotasks();

        expect(activity.calls, <String>['start', 'start']);
        expect(activity.shown, isTrue);
      });
    });

    test('updates on a new track, a pause and a seek, in the background', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        inForeground.value = false;

        playback.report(_player(uri: 'spotify:track:b', name: 'Song B'));
        async.flushMicrotasks();
        expect(activity.content?.title, 'Song B');

        async.elapse(const Duration(seconds: 30));
        playback.report(
          _player(
            uri: 'spotify:track:b',
            name: 'Song B',
            paused: true,
            position: const Duration(seconds: 30),
          ),
        );
        async.flushMicrotasks();
        expect(activity.content?.isPaused, isTrue);
        expect(activity.content?.positionAt, clock.now());

        playback.report(
          _player(
            uri: 'spotify:track:b',
            name: 'Song B',
            paused: true,
            position: const Duration(seconds: 90),
          ),
        );
        async.flushMicrotasks();
        expect(activity.content?.position, const Duration(seconds: 90));

        expect(activity.calls, <String>['start', 'update', 'update', 'update']);
      });
    });

    test('stays on a disconnect, hiding the buttons', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        expect(activity.content?.controlsEnabled, isTrue);

        playback.setConnection(PlaybackConnection.disconnected);
        async.flushMicrotasks();

        expect(activity.calls, <String>['start', 'update']);
        expect(activity.shown, isTrue);
        expect(activity.content?.controlsEnabled, isFalse);
      });
    });

    test('shows the buttons only while the keepalive runs', () {
      run((FakeAsync async) {
        settings.set(BoolSetting.keepalive, false);
        playback.report(_player());
        async.flushMicrotasks();
        expect(activity.content?.controlsEnabled, isFalse);

        settings.set(BoolSetting.keepalive, true);
        async.flushMicrotasks();
        expect(activity.content?.controlsEnabled, isTrue);
        expect(activity.calls, <String>['start', 'update']);
      });
    });

    test('hides the buttons when the keepalive fails to start', () {
      run((FakeAsync async) {
        keepalive.canStart = false;
        playback.report(_player());
        async.flushMicrotasks();

        expect(activity.shown, isTrue);
        expect(activity.content?.controlsEnabled, isFalse);
      });
    });

    test('ends after a pause of five minutes, not before', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        playback.report(_player(paused: true));
        async.flushMicrotasks();

        async.elapse(
          NowPlayingActivityController.stopAfterPause -
              const Duration(seconds: 1),
        );
        expect(activity.shown, isTrue);

        async.elapse(const Duration(seconds: 1));
        expect(activity.calls.last, 'end');
        expect(activity.shown, isFalse);
      });
    });

    test('stays when playback resumes within five minutes', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        playback.report(_player(paused: true));
        async.elapse(const Duration(minutes: 4));
        playback.report(_player(position: const Duration(seconds: 1)));
        async.elapse(const Duration(minutes: 10));

        expect(activity.calls, isNot(contains('end')));
        expect(activity.shown, isTrue);
      });
    });

    test('ends on logout', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        loggedIn.value = false;
        async.flushMicrotasks();

        expect(activity.calls, <String>['start', 'end']);
      });
    });

    test('does not start while logged out', () {
      run((FakeAsync async) {
        loggedIn.value = false;
        playback.report(_player());
        async.flushMicrotasks();

        expect(activity.calls, isEmpty);
      });
    });

    test('starts again at once when dismissed in the foreground', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        activity.dismissed = true;
        playback.report(_player(uri: 'spotify:track:b'));
        async.flushMicrotasks();

        expect(activity.calls, <String>['start', 'update', 'start']);
        expect(activity.content?.title, 'Song A');
        expect(controller.isShowing, isTrue);
      });
    });

    test('starts again in the foreground after the user dismissed it', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        activity.dismissed = true;
        inForeground.value = false;
        playback.report(_player(uri: 'spotify:track:b'));
        async.flushMicrotasks();
        expect(controller.isShowing, isFalse);

        activity.dismissed = false;
        inForeground.value = true;
        async.flushMicrotasks();
        expect(activity.calls, <String>['start', 'update', 'start']);
      });
    });

    test('ends on dispose', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        controller.dispose();
        async.flushMicrotasks();

        expect(activity.calls, <String>['start', 'end']);
        expect(keepalive.running, isFalse);
      });
    });
  });

  group('the keepalive', () {
    test('runs while Spotify plays', () {
      run((FakeAsync async) {
        expect(keepalive.running, isFalse);
        playback.report(_player());
        async.flushMicrotasks();

        expect(keepalive.running, isTrue);
        expect(controller.isKeepaliveRunning, isTrue);
      });
    });

    test('runs in the background too', () {
      run((FakeAsync async) {
        playback.report(_player());
        inForeground.value = false;
        async.flushMicrotasks();

        expect(keepalive.running, isTrue);
      });
    });

    test('keeps running for five minutes after a pause, then stops', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        playback.report(_player(paused: true));
        async.elapse(const Duration(minutes: 4, seconds: 59));
        expect(keepalive.running, isTrue);

        async.elapse(const Duration(seconds: 1));
        expect(keepalive.running, isFalse);
      });
    });

    test('starts again when playback resumes after it stopped', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        playback.report(_player(paused: true));
        async.elapse(const Duration(minutes: 6));
        expect(keepalive.running, isFalse);

        playback.report(_player(position: const Duration(seconds: 1)));
        async.flushMicrotasks();
        expect(keepalive.running, isTrue);
        expect(keepalive.starts, 2);
      });
    });

    test('does not run for a state that was paused from the start', () {
      run((FakeAsync async) {
        playback.report(_player(paused: true));
        async.flushMicrotasks();

        expect(keepalive.running, isFalse);
      });
    });

    test('stops when the setting is turned off, and starts when on', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();

        settings.set(BoolSetting.keepalive, false);
        async.flushMicrotasks();
        expect(keepalive.running, isFalse);

        settings.set(BoolSetting.keepalive, true);
        async.flushMicrotasks();
        expect(keepalive.running, isTrue);
      });
    });

    test('never runs with the setting off, while the activity still works', () {
      run((FakeAsync async) {
        settings.set(BoolSetting.keepalive, false);
        playback.report(_player());
        async.flushMicrotasks();

        expect(keepalive.starts, 0);
        expect(activity.shown, isTrue);
      });
    });

    test('stops when the connection to Spotify ends', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        playback.setConnection(PlaybackConnection.disconnected);
        async.flushMicrotasks();

        expect(keepalive.running, isFalse);
      });
    });

    test('tries again on the next change when it fails to start', () {
      run((FakeAsync async) {
        keepalive.canStart = false;
        playback.report(_player());
        async.flushMicrotasks();
        expect(controller.isKeepaliveRunning, isFalse);

        keepalive.canStart = true;
        playback.report(_player(uri: 'spotify:track:b'));
        async.flushMicrotasks();
        expect(controller.isKeepaliveRunning, isTrue);
        expect(keepalive.starts, 2);
      });
    });

    test('stops on logout', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        loggedIn.value = false;
        async.flushMicrotasks();

        expect(keepalive.running, isFalse);
      });
    });
  });

  group('the little player, while Rotor plays itself', () {
    /// Like [run], with Rotor in charge and the keepalive held off.
    void runHere(void Function(FakeAsync async) body) => run((FakeAsync async) {
      playsHere.value = true;
      controller.hold();
      async.flushMicrotasks();
      body(async);
    });

    /// Lets a change settle and show.
    void settle(FakeAsync async) =>
        async.elapse(NowPlayingActivityController.updateInterval);

    test('shows with its buttons and without the keepalive', () {
      runHere((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        expect(activity.calls, <String>['start']);
        expect(activity.content!.playsHere, isTrue);
        expect(activity.content!.controlsEnabled, isTrue);
        expect(keepalive.starts, 0);
      });
    });

    test('is never the one for the Spotify app, and the other way around', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        expect(activity.content!.playsHere, isFalse);

        playsHere.value = true;
        controller.hold();
        async.flushMicrotasks();
        expect(activity.content!.playsHere, isTrue);
        expect(activity.calls, <String>['start', 'update']);
      });
    });

    test('shows though the Spotify app was never controlled', () {
      runHere((FakeAsync async) {
        controls.value = false;
        playback.report(_player());
        async.flushMicrotasks();
        expect(activity.calls, <String>['start']);
      });
    });

    test('starts only with Rotor in the foreground', () {
      runHere((FakeAsync async) {
        inForeground.value = false;
        playback.report(_player());
        settle(async);
        expect(activity.calls, isEmpty);

        inForeground.value = true;
        async.flushMicrotasks();
        expect(activity.calls, <String>['start']);
      });
    });

    test('shows a new song once it plays, in one update', () {
      runHere((FakeAsync async) {
        playback.report(_player());
        settle(async);
        activity.calls.clear();

        // A song first loads, which looks like a pause.
        playback.report(_player(uri: 'spotify:track:b', paused: true));
        async.elapse(const Duration(milliseconds: 200));
        playback.report(_player(uri: 'spotify:track:b'));
        settle(async);
        expect(activity.calls, <String>['update']);
        expect(activity.content!.trackUri, 'spotify:track:b');
        expect(activity.content!.isPaused, isFalse);
      });
    });

    test('isn\'t touched while the song just plays on', () {
      runHere((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        activity.calls.clear();
        for (int i = 1; i <= 100; i++) {
          async.elapse(const Duration(seconds: 1));
          playback.report(_player(position: Duration(seconds: i)));
        }
        settle(async);
        expect(activity.calls, isEmpty);
      });
    });

    test('updates at most once a second, however often things change', () {
      runHere((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        activity.calls.clear();
        for (int i = 1; i <= 200; i++) {
          async.elapse(const Duration(milliseconds: 50));
          playback.report(_player(uri: 'spotify:track:$i'));
        }
        settle(async);
        expect(activity.calls.length, inInclusiveRange(8, 11));
        expect(activity.content!.trackUri, 'spotify:track:200');
      });
    });

    test('ends at once when a speaker takes over', () {
      runHere((FakeAsync async) {
        playback.report(_player());
        settle(async);
        playsHere.value = false;
        async.flushMicrotasks();
        expect(activity.calls.last, 'end');

        playback.report(_player(uri: 'spotify:track:there'));
        settle(async);
        expect(activity.shown, isFalse);
      });
    });

    test('ends on logout, also with an update waiting', () {
      runHere((FakeAsync async) {
        playback.report(_player());
        settle(async);
        playback.report(_player(uri: 'spotify:track:b'));
        loggedIn.value = false;
        async.flushMicrotasks();
        expect(activity.calls.last, 'end');
        settle(async);
        expect(activity.calls.last, 'end');
        expect(activity.shown, isFalse);
      });
    });

    test('stays through a short pause and ends after a long one', () {
      runHere((FakeAsync async) {
        playback.report(_player());
        settle(async);
        playback.report(_player(paused: true));
        async.elapse(
          NowPlayingActivityController.stopAfterPause -
              const Duration(seconds: 1),
        );
        expect(activity.content!.isPaused, isTrue);
        async.elapse(const Duration(seconds: 2));
        expect(activity.shown, isFalse);
      });
    });

    test('follows its setting at once', () {
      runHere((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        settings.set(BoolSetting.lockScreenCard, false);
        async.flushMicrotasks();
        expect(activity.calls, <String>['start', 'end']);

        playback.report(_player(uri: 'spotify:track:b'));
        settle(async);
        expect(activity.shown, isFalse);

        settings.set(BoolSetting.lockScreenCard, true);
        async.flushMicrotasks();
        expect(activity.content!.trackUri, 'spotify:track:b');
      });
    });

    test('has a setting that leaves the one for the Spotify app alone', () {
      run((FakeAsync async) {
        settings.set(BoolSetting.lockScreenCard, false);
        playback.report(_player());
        async.flushMicrotasks();
        expect(activity.shown, isTrue);
      });
    });

    test('gets its cover from the player, once for each song', () {
      runHere((FakeAsync async) {
        final Uint8List a = Uint8List.fromList(<int>[1]);
        final Uint8List b = Uint8List.fromList(<int>[2]);
        playback.images['image:spotify:track:a'] = a;
        playback.report(_player());
        async.flushMicrotasks();
        expect(activity.cover, ('image:spotify:track:a', a));

        // One that can't load is tried again with the next state.
        playback.report(_player(uri: 'spotify:track:b'));
        settle(async);
        expect(activity.cover, ('image:spotify:track:a', a));
        playback.images['image:spotify:track:b'] = b;
        playback.report(_player(uri: 'spotify:track:b', paused: true));
        settle(async);
        expect(activity.cover, ('image:spotify:track:b', b));

        playback.report(_player(uri: 'spotify:track:b'));
        settle(async);
        expect(
          activity.calls.where((String call) => call == 'setCover'),
          hasLength(2),
        );
      });
    });

    /// Leaves Rotor and comes back.
    void comeBack(FakeAsync async) {
      inForeground.value = false;
      async.flushMicrotasks();
      inForeground.value = true;
      async.flushMicrotasks();
    }

    test('comes back with Rotor after iOS ended it', () {
      runHere((FakeAsync async) {
        playback.report(_player());
        settle(async);
        activity
          ..ended = true
          ..calls.clear();
        inForeground.value = false;
        async.flushMicrotasks();
        expect(activity.calls, isEmpty);

        activity.ended = false;
        activity.content = null;
        inForeground.value = true;
        async.flushMicrotasks();
        expect(activity.calls, <String>['check', 'start']);
        expect(activity.shown, isTrue);
      });
    });

    test('stays away for the song it was swiped away in', () {
      runHere((FakeAsync async) {
        playback.report(_player());
        settle(async);
        activity
          ..dismissed = true
          ..calls.clear();
        comeBack(async);
        activity.dismissed = false;
        comeBack(async);
        playback.report(
          _player(paused: true, position: const Duration(seconds: 9)),
        );
        settle(async);
        playback.report(_player(position: const Duration(seconds: 9)));
        settle(async);
        expect(activity.calls, <String>['check']);

        playback.report(_player(uri: 'spotify:track:b'));
        async.flushMicrotasks();
        expect(activity.calls, <String>['check', 'start']);
      });
    });

    test('comes back for the next song when that finds it swiped away', () {
      runHere((FakeAsync async) {
        playback.report(_player());
        settle(async);
        inForeground.value = false;
        activity.dismissed = true;
        playback.report(_player(uri: 'spotify:track:b'));
        settle(async);
        expect(activity.calls.last, 'update');

        activity.dismissed = false;
        inForeground.value = true;
        async.flushMicrotasks();
        expect(activity.calls.last, 'start');
        expect(activity.content!.trackUri, 'spotify:track:b');
      });
    });

    test('comes back for the same song once music had stopped for good', () {
      runHere((FakeAsync async) {
        playback.report(_player());
        settle(async);
        activity.dismissed = true;
        comeBack(async);
        activity.dismissed = false;
        playback.report(_player(paused: true));
        async.elapse(NowPlayingActivityController.stopAfterPause);
        playback.report(_player());
        async.flushMicrotasks();
        expect(activity.shown, isTrue);
      });
    });

    test('shows its buttons only while the player is connected', () {
      runHere((FakeAsync async) {
        playback.report(_player());
        settle(async);
        playback.report(_player(paused: true));
        settle(async);
        expect(activity.content!.controlsEnabled, isTrue);

        playback.setConnection(PlaybackConnection.disconnected);
        settle(async);
        expect(activity.shown, isTrue);
        expect(activity.content!.controlsEnabled, isFalse);

        playback.report(_player());
        settle(async);
        expect(activity.content!.controlsEnabled, isTrue);
      });
    });

    test('gets its cover again after the one for the Spotify app', () {
      runHere((FakeAsync async) {
        final Uint8List a = Uint8List.fromList(<int>[1]);
        playback.images['image:spotify:track:a'] = a;
        playback.report(_player());
        settle(async);
        activity.cover = null;

        controller.release();
        playsHere.value = false;
        playback.report(_player(uri: 'spotify:episode:e'));
        settle(async);
        expect(activity.content!.playsHere, isFalse);

        playsHere.value = true;
        controller.hold();
        playback.report(_player());
        settle(async);
        expect(activity.content!.playsHere, isTrue);
        expect(activity.cover, ('image:spotify:track:a', a));
      });
    });

    test('gets its cover when skipping there and back dropped it', () {
      runHere((FakeAsync async) {
        final Uint8List a = Uint8List.fromList(<int>[1]);
        playback.images['image:spotify:track:a'] = a;
        final Completer<void> gate = activity.coverGate = Completer<void>();
        playback.report(_player());
        settle(async);
        playback.report(_player(uri: 'spotify:track:b'));
        settle(async);
        playback.report(_player());
        // Too early: it still shows the other song.
        activity.refusesCovers = true;
        settle(async);
        gate.complete();
        async.flushMicrotasks();
        activity.refusesCovers = false;
        async.flushMicrotasks();
        playback.report(
          _player(paused: true, position: const Duration(seconds: 3)),
        );
        settle(async);
        expect(activity.cover, ('image:spotify:track:a', a));
      });
    });

    test('doesn\'t send a cover it can\'t use over and over', () {
      runHere((FakeAsync async) {
        playback.images['image:spotify:track:a'] = Uint8List(1);
        activity.refusesCovers = true;
        playback.report(_player());
        async.elapse(const Duration(minutes: 2));
        expect(
          activity.calls.where((String call) => call == 'setCover'),
          hasLength(1),
        );
      });
    });

    test('never holds up the music, even if iOS doesn\'t answer', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        activity.gate = Completer<void>();
        bool isHeld = false;
        controller.hold().then((_) => isHeld = true);
        async.flushMicrotasks();
        expect(activity.calls.last, 'end');
        expect(keepalive.running, isFalse);
        expect(isHeld, isTrue);
        activity.gate!.complete();
        async.flushMicrotasks();
      });
    });
  });

  group('the method channels', () {
    test('send the content as a map and read the answer', () async {
      final List<MethodCall> calls = <MethodCall>[];
      const MethodChannel channel = MethodChannel('test/now_playing_activity');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            calls.add(call);
            return switch (call.method) {
              'start' || 'setCover' => true,
              'update' => 'dismissed',
              'check' => 'showing',
              _ => null,
            };
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      const MethodChannelNowPlayingActivity bridge =
          MethodChannelNowPlayingActivity(channel: channel);
      final NowPlayingContent content = NowPlayingContent(
        title: 'Song A',
        artist: 'Artist',
        album: 'Album',
        duration: const Duration(minutes: 3),
        position: const Duration(seconds: 5),
        positionAt: DateTime.fromMillisecondsSinceEpoch(1000),
        isPaused: true,
        imageRef: 'image',
      );

      expect(await bridge.start(content), isTrue);
      expect(await bridge.update(content), ActivityStatus.dismissed);
      expect(await bridge.check(), ActivityStatus.showing);
      expect(await bridge.setCover('image', Uint8List(1)), isTrue);
      await bridge.end();

      expect(calls.map((MethodCall call) => call.method), <String>[
        'start',
        'update',
        'check',
        'setCover',
        'end',
      ]);
      expect(calls.first.arguments, <String, Object?>{
        'title': 'Song A',
        'artist': 'Artist',
        'album': 'Album',
        'durationMs': 180000,
        'positionMs': 5000,
        'positionAtMs': 1000,
        'isPaused': true,
        'imageId': 'image',
        'trackUri': null,
        'controlsEnabled': false,
        'playsHere': false,
      });
    });

    test('do nothing where there is no bridge', () async {
      const MethodChannelNowPlayingActivity bridge =
          MethodChannelNowPlayingActivity(
            channel: MethodChannel('test/missing_activity'),
          );
      const MethodChannelBackgroundKeepalive keepalive =
          MethodChannelBackgroundKeepalive(
            channel: MethodChannel('test/missing_keepalive'),
          );

      expect(
        await bridge.start(
          NowPlayingContent.of(_player(), at: DateTime.utc(2026)),
        ),
        isFalse,
      );
      await bridge.end();
      expect(await keepalive.start(), isFalse);
      await keepalive.stop();
    });
  });
}
