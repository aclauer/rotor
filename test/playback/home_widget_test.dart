import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/playback/home_widget.dart';
import 'package:rotor/src/playback/playback.dart';

import '../support/fake_playback.dart';

/// Records what the widget was told. [press] is a tap on one of its buttons,
/// and [draw] a widget with no track being drawn. Set [added] to false for a
/// home screen without the widget, and [saveGate] to make saving slow.
class FakeHomeWidget implements HomeWidget {
  final List<String> calls = <String>[];
  PlayerState? shown;
  Uint8List? cover;
  bool added = true;
  Completer<void>? saveGate;
  Future<bool> Function(HomeWidgetCommand command)? _handler;
  void Function()? _emptyHandler;

  @override
  Future<bool> isAdded() async => added;

  @override
  set onEmpty(void Function() handler) => _emptyHandler = handler;

  void draw() => _emptyHandler!();

  @override
  Future<void> show(PlayerState player, {Uint8List? cover}) async {
    await saveGate?.future;
    calls.add('show');
    shown = player;
    this.cover = cover;
  }

  @override
  Future<void> showLastPlayed() async => calls.add('lastPlayed');

  @override
  Future<void> clear() async => calls.add('clear');

  @override
  set onCommand(Future<bool> Function(HomeWidgetCommand command) handler) =>
      _handler = handler;

  @override
  Stream<void> get taps => const Stream<void>.empty();

  Future<bool> press(HomeWidgetCommand command) => _handler!(command);
}

PlayerState _player({
  String uri = 'spotify:track:a',
  bool paused = false,
  Duration position = Duration.zero,
  double speed = 1,
}) => PlayerState(
  trackUri: uri,
  trackName: 'Song',
  artistName: 'Artist',
  albumName: 'Album',
  imageRef: 'image:$uri',
  position: position,
  duration: const Duration(minutes: 3),
  isPaused: paused,
  playbackSpeed: speed,
);

void main() {
  final Uint8List coverA = Uint8List.fromList(<int>[1]);
  final Uint8List coverB = Uint8List.fromList(<int>[2]);

  late FakePlayback playback;
  late FakeHomeWidget widget;
  late ValueNotifier<bool> loggedIn;

  /// What asking the player again does: nothing, unless a test sets it.
  late Future<void> Function() refresh;

  /// Runs [body] in fake time with a fresh controller, after its first
  /// calls.
  void run(void Function(FakeAsync async) body) {
    fakeAsync((FakeAsync async) {
      playback = FakePlayback()
        ..images['image:spotify:track:a'] = coverA
        ..images['image:spotify:track:b'] = coverB;
      widget = FakeHomeWidget();
      loggedIn = ValueNotifier<bool>(true);
      refresh = () async {};
      final HomeWidgetController controller = HomeWidgetController(
        playback: playback,
        widget: widget,
        loggedIn: loggedIn,
        refresh: () => refresh(),
      );
      async.flushMicrotasks();
      expect(widget.calls, <String>['lastPlayed']);
      widget.calls.clear();
      body(async);
      controller.dispose();
      async.flushTimers();
    }, initialTime: DateTime.utc(2026, 12, 1, 8));
  }

  group('what it shows', () {
    test('a new track, once, with its cover', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();

        expect(widget.calls, <String>['show']);
        expect(widget.shown, playback.state.value.player);
        expect(widget.cover, coverA);
      });
    });

    test('a track whose cover is slow, then the cover', () {
      run((FakeAsync async) {
        playback.imageGate = Completer<void>();
        playback.report(_player());
        async.elapse(HomeWidgetController.coverWait);
        expect(widget.calls, <String>['show']);
        expect(widget.cover, isNull);

        playback.imageGate!.complete();
        async.flushMicrotasks();
        expect(widget.calls, <String>['show', 'show']);
        expect(widget.cover, coverA);
      });
    });

    test('only the newest track when covers are slow', () {
      run((FakeAsync async) {
        playback.imageGate = Completer<void>();
        playback.report(_player());
        async.flushMicrotasks();
        playback.report(_player(uri: 'spotify:track:b'));
        playback.imageGate!.complete();
        async.flushMicrotasks();

        expect(widget.calls, <String>['show']);
        expect(widget.shown!.trackUri, 'spotify:track:b');
        expect(widget.cover, coverB);
      });
    });

    test('a pause, a resume and a seek, but not the position moving on', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        widget.calls.clear();

        async.elapse(const Duration(seconds: 30));
        playback.report(_player(position: const Duration(seconds: 30)));
        async.flushMicrotasks();
        expect(widget.calls, isEmpty);

        playback.report(
          _player(paused: true, position: const Duration(seconds: 30)),
        );
        async.flushMicrotasks();
        expect(widget.calls, <String>['show']);

        playback.report(_player(position: const Duration(seconds: 30)));
        async.flushMicrotasks();
        playback.report(_player(position: const Duration(seconds: 90)));
        async.flushMicrotasks();
        expect(widget.calls, <String>['show', 'show', 'show']);
      });
    });

    test('nothing for a podcast moving on at its own speed', () {
      run((FakeAsync async) {
        playback.report(_player(speed: 2));
        async.flushMicrotasks();
        widget.calls.clear();

        async.elapse(const Duration(seconds: 30));
        playback.report(
          _player(speed: 2, position: const Duration(seconds: 60)),
        );
        async.flushMicrotasks();
        expect(widget.calls, isEmpty);
      });
    });

    test('a track whose cover never comes, without it', () {
      run((FakeAsync async) {
        playback.imageGate = Completer<void>();
        playback.report(_player());
        async.elapse(const Duration(minutes: 1));
        expect(widget.calls, <String>['show']);
        expect(widget.cover, isNull);

        playback.report(
          _player(paused: true, position: const Duration(minutes: 1)),
        );
        async.elapse(HomeWidgetController.coverWait);
        expect(widget.calls, <String>['show', 'show']);
        expect(widget.shown!.isPaused, isTrue);
      });
    });

    test('nothing while no widget is added, not even loading covers', () {
      run((FakeAsync async) {
        widget.added = false;
        playback.report(_player());
        async.elapse(const Duration(seconds: 5));
        expect(widget.calls, isEmpty);
        expect(playback.imageRequests, isEmpty);
      });
    });

    test('what plays once a widget is added', () {
      run((FakeAsync async) {
        widget.added = false;
        playback.report(_player());
        async.flushMicrotasks();

        widget
          ..added = true
          ..draw();
        async.flushMicrotasks();
        expect(widget.calls, <String>['show']);
        expect(widget.cover, coverA);
      });
    });

    test('what plays on a widget just added that iOS doesn\'t list yet', () {
      run((FakeAsync async) {
        widget.added = false;
        playback.report(_player());
        async.flushMicrotasks();
        widget.draw();
        async.flushMicrotasks();
        playback.report(_player(uri: 'spotify:track:b'));
        async.flushMicrotasks();
        expect(widget.calls, <String>['show', 'show']);
      });
    });

    test('nothing when a widget is drawn empty with nothing loaded', () {
      run((FakeAsync async) {
        playback.report(_player(uri: ''));
        async.flushMicrotasks();
        widget.calls.clear();
        for (int i = 0; i < 100; i++) {
          widget.draw();
          async.elapse(const Duration(seconds: 5));
        }
        expect(widget.calls, isEmpty);
      });
    });

    test('a track once for a widget that keeps being drawn empty', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        widget.calls.clear();
        // Right after a save, and for as long as it can't read the track.
        for (int i = 0; i < 100; i++) {
          widget.draw();
          async.elapse(const Duration(seconds: 1));
        }
        expect(widget.calls, <String>['show']);

        // Another track is shown anyway, and answered once more at most.
        playback.report(_player(uri: 'spotify:track:b'));
        async.flushMicrotasks();
        widget.calls.clear();
        for (int i = 0; i < 100; i++) {
          widget.draw();
          async.elapse(const Duration(seconds: 1));
        }
        expect(widget.calls, <String>['show']);
      });
    });

    test('at most one answer a minute, whatever plays', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        widget.draw();
        async.flushMicrotasks();
        playback.report(_player(uri: 'spotify:track:b'));
        async.flushMicrotasks();
        widget.calls.clear();

        widget.draw();
        async.flushMicrotasks();
        expect(widget.calls, isEmpty);

        async.elapse(HomeWidgetController.emptyInterval);
        widget.draw();
        async.flushMicrotasks();
        expect(widget.calls, <String>['show']);
      });
    });

    test('nothing more once the widget is removed, and no track is kept', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        widget
          ..calls.clear()
          ..added = false;
        playback.report(_player(uri: 'spotify:track:b'));
        async.flushMicrotasks();
        playback.report(_player());
        async.flushMicrotasks();
        expect(widget.calls, <String>['clear']);
      });
    });

    test('no track once Spotify has none loaded', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        playback.report(_player(uri: ''));
        async.flushMicrotasks();
        expect(widget.calls, <String>['show', 'clear']);
      });
    });
  });

  group('what it knows', () {
    test('the track is the last one played once the connection goes', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        playback.setConnection(PlaybackConnection.disconnected);
        async.elapse(HomeWidgetController.confirmEvery);
        expect(widget.calls, <String>['show', 'lastPlayed']);
      });
    });

    test('a connection says nothing until it reports a state', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.elapse(const Duration(seconds: 1));
        playback.setConnection(PlaybackConnection.disconnected);
        async.elapse(const Duration(seconds: 1));
        widget.calls.clear();

        playback.setConnection(PlaybackConnection.connected);
        async.flushMicrotasks();
        expect(widget.calls, isEmpty);

        playback.report(_player());
        async.flushMicrotasks();
        expect(widget.calls, <String>['show']);
      });
    });

    test('a long track plays on only while the player says so', () {
      run((FakeAsync async) {
        const PlayerState long = PlayerState(
          trackUri: 'spotify:episode:a',
          trackName: 'Episode',
          artistName: 'Show',
          albumName: '',
          position: Duration.zero,
          duration: Duration(hours: 2),
          isPaused: false,
        );
        PlayerState after(Duration time) => PlayerState(
          trackUri: long.trackUri,
          trackName: long.trackName,
          artistName: long.artistName,
          albumName: long.albumName,
          position: time,
          duration: long.duration,
          isPaused: false,
        );
        final DateTime start = clock.now();
        refresh = () async =>
            playback.report(after(clock.now().difference(start)));
        playback.report(long);
        async.flushMicrotasks();
        widget.calls.clear();

        async.elapse(HomeWidgetController.confirmEvery * 2);
        expect(widget.calls, <String>['show', 'show']);
        expect(
          widget.shown!.reportedAt,
          start.add(HomeWidgetController.confirmEvery * 2),
        );

        // Still connected, but the player says nothing more.
        refresh = () async {};
        widget.calls.clear();
        async.elapse(HomeWidgetController.confirmEvery * 3);
        expect(widget.calls, isEmpty);
      });
    });

    test('logging out removes the track, also while its cover loads', () {
      run((FakeAsync async) {
        playback.imageGate = Completer<void>();
        playback.report(_player());
        async.flushMicrotasks();
        loggedIn.value = false;
        playback.imageGate!.complete();
        async.flushMicrotasks();
        playback.report(_player(uri: 'spotify:track:b'));
        async.flushMicrotasks();
        expect(widget.calls, <String>['clear']);
      });
    });
  });

  group('the buttons', () {
    test('go through the playback', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        final List<bool> answers = <bool>[];
        for (final HomeWidgetCommand command in HomeWidgetCommand.values) {
          unawaited(widget.press(command).then(answers.add));
        }
        async.elapse(HomeWidgetController.resultWait);
        expect(playback.commands, <Object>['playPause', 'next', 'previous']);
        expect(answers, <bool>[true, true, true]);
      });
    });

    test('do nothing while not connected or logged out', () {
      run((FakeAsync async) {
        final List<bool> answers = <bool>[];
        unawaited(widget.press(HomeWidgetCommand.playPause).then(answers.add));
        async.flushMicrotasks();
        playback.report(_player());
        loggedIn.value = false;
        unawaited(widget.press(HomeWidgetCommand.next).then(answers.add));
        async.flushMicrotasks();
        expect(playback.commands, isEmpty);
        expect(answers, <bool>[false, false]);
      });
    });

    test('answer only once their result is saved', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        widget.saveGate = Completer<void>();
        final List<bool> answers = <bool>[];
        unawaited(
          widget.press(HomeWidgetCommand.playPause).then((bool answer) {
            expect(widget.shown!.isPaused, isTrue);
            answers.add(answer);
          }),
        );
        async.elapse(const Duration(milliseconds: 100));
        expect(playback.commands, <Object>['playPause']);
        playback.report(_player(paused: true));
        async.elapse(const Duration(milliseconds: 100));
        expect(answers, isEmpty);

        widget.saveGate!.complete();
        async.flushMicrotasks();
        expect(answers, <bool>[true]);
      });
    });

    test('don\'t wait for a slow cover', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        playback.imageGate = Completer<void>();
        final List<bool> answers = <bool>[];
        unawaited(widget.press(HomeWidgetCommand.next).then(answers.add));
        async.flushMicrotasks();
        playback.report(_player(uri: 'spotify:track:b'));
        async.elapse(const Duration(milliseconds: 1));
        expect(answers, <bool>[true]);
        expect(widget.shown!.trackUri, 'spotify:track:b');
        expect(widget.cover, isNull);

        playback.imageGate!.complete();
        async.flushMicrotasks();
        expect(widget.cover, coverB);
      });
    });

    test('don\'t take a change from before for their result', () {
      run((FakeAsync async) {
        widget.saveGate = Completer<void>();
        playback.report(_player());
        async.elapse(const Duration(milliseconds: 100));
        final List<bool> answers = <bool>[];
        unawaited(widget.press(HomeWidgetCommand.next).then(answers.add));
        widget.saveGate!.complete();
        async.elapse(const Duration(milliseconds: 100));
        expect(widget.calls, <String>['show']);
        expect(answers, isEmpty);

        playback.report(_player(uri: 'spotify:track:b'));
        async.flushMicrotasks();
        expect(answers, <bool>[true]);
      });
    });

    test('pressed quickly end on the last one\'s result', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        final List<String> answers = <String>[];
        void press() => unawaited(
          widget
              .press(HomeWidgetCommand.next)
              .then((_) => answers.add(widget.shown!.trackUri)),
        );
        press();
        async.elapse(const Duration(milliseconds: 100));
        press();
        async.elapse(const Duration(milliseconds: 100));
        playback.report(_player(uri: 'spotify:track:b'));
        async.elapse(const Duration(milliseconds: 100));
        expect(answers, isEmpty);

        playback.report(_player(uri: 'spotify:track:c'));
        async.flushMicrotasks();
        expect(answers, <String>['spotify:track:c', 'spotify:track:c']);
      });
    });

    test('that undo each other answer without a save', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        widget.saveGate = Completer<void>();
        final List<bool> answers = <bool>[];
        for (int i = 0; i < 2; i++) {
          unawaited(
            widget.press(HomeWidgetCommand.playPause).then(answers.add),
          );
        }
        async.flushMicrotasks();
        playback
          ..report(_player(paused: true))
          ..report(_player());
        widget.saveGate!.complete();
        async.elapse(const Duration(milliseconds: 1));
        expect(widget.shown!.isPaused, isFalse);
        expect(answers, <bool>[true, true]);
      });
    });

    test('answer at the change when there is no widget to save it for', () {
      run((FakeAsync async) {
        widget.added = false;
        playback.report(_player());
        async.flushMicrotasks();
        final List<bool> answers = <bool>[];
        unawaited(widget.press(HomeWidgetCommand.next).then(answers.add));
        async.flushMicrotasks();
        expect(answers, isEmpty);

        playback.report(_player(uri: 'spotify:track:b'));
        async.flushMicrotasks();
        expect(answers, <bool>[true]);
        expect(widget.calls, isEmpty);
      });
    });

    test('answer after a while when nothing changes', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        final List<bool> answers = <bool>[];
        unawaited(widget.press(HomeWidgetCommand.previous).then(answers.add));
        async.elapse(HomeWidgetController.resultWait);
        expect(answers, <bool>[true]);
      });
    });

    test('fail when the connection turns out to be gone', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        final List<bool> answers = <bool>[];
        unawaited(widget.press(HomeWidgetCommand.next).then(answers.add));
        playback.setConnection(PlaybackConnection.disconnected);
        async.flushMicrotasks();
        expect(answers, <bool>[false]);
        expect(widget.calls.last, 'lastPlayed');
      });
    });
  });

  group('the channel', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const MethodChannel channel = MethodChannel('rotor/home_widget');
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    Future<Object?> fromSwift(String method, [Object? arguments]) async {
      final ByteData? answer = await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall(method, arguments)),
        null,
      );
      return channel.codec.decodeEnvelope(answer!);
    }

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('passes the track, and nothing about the login', () async {
      final List<MethodCall> calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        calls.add(call);
        return null;
      });
      final MethodChannelHomeWidget widget = MethodChannelHomeWidget();
      final DateTime at = DateTime.utc(2026, 12, 1, 8);
      await withClock(
        Clock.fixed(at),
        () => widget.show(
          _player(position: const Duration(seconds: 5), speed: 0),
          cover: coverA,
        ),
      );
      await widget.showLastPlayed();
      await widget.clear();

      expect(calls.map((MethodCall call) => call.method), <String>[
        'takeTap',
        'show',
        'showLastPlayed',
        'clear',
      ]);
      expect(calls[1].arguments, <String, Object?>{
        'title': 'Song',
        'artist': 'Artist',
        'album': 'Album',
        'durationMs': 180000,
        'positionMs': 5000,
        'positionAtMs': at.millisecondsSinceEpoch,
        'speed': 1.0,
        'isPaused': false,
        'trackUri': 'spotify:track:a',
        'imageId': 'image:spotify:track:a',
        'cover': coverA,
      });
    });

    test('keeps the tap that launched Rotor until someone listens', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (MethodCall call) async => call.method == 'takeTap' ? true : null,
      );
      final MethodChannelHomeWidget widget = MethodChannelHomeWidget();
      await pumpEventQueue();
      int taps = 0;
      widget.taps.listen((_) => taps++);
      await pumpEventQueue();
      expect(taps, 1);

      expect(await fromSwift('tapped'), isTrue);
      await pumpEventQueue();
      expect(taps, 2);
    });

    test('runs the buttons, and answers whether they could', () async {
      final MethodChannelHomeWidget widget = MethodChannelHomeWidget();
      expect(await fromSwift('command', 'next'), isFalse);

      final List<HomeWidgetCommand> commands = <HomeWidgetCommand>[];
      widget.onCommand = (HomeWidgetCommand command) async {
        commands.add(command);
        return true;
      };
      for (final HomeWidgetCommand command in HomeWidgetCommand.values) {
        expect(await fromSwift('command', command.name), isTrue);
      }
      expect(commands, HomeWidgetCommand.values);
      expect(await fromSwift('command', 'unknown'), isFalse);
    });

    test('says when a widget without a track was drawn', () async {
      final MethodChannelHomeWidget widget = MethodChannelHomeWidget();
      await fromSwift('empty');
      int drawn = 0;
      widget.onEmpty = () => drawn++;
      await fromSwift('empty');
      expect(drawn, 1);
    });

    test('does nothing without a bridge', () async {
      final MethodChannelHomeWidget widget = MethodChannelHomeWidget();
      expect(await widget.isAdded(), isFalse);
      await widget.show(_player());
      await widget.showLastPlayed();
      await widget.clear();
    });
  });
}
