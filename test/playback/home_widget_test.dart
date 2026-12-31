import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/playback/home_widget.dart';
import 'package:rotor/src/playback/playback.dart';

import '../support/fake_playback.dart';

/// Records what the widget was told. [press] is a tap on one of its buttons.
class FakeHomeWidget implements HomeWidget {
  final List<String> calls = <String>[];
  PlayerState? shown;
  Uint8List? cover;
  Future<bool> Function(HomeWidgetCommand command)? _handler;

  @override
  Future<void> show(PlayerState player, {Uint8List? cover}) async {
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

  /// Runs [body] in fake time with a fresh controller, after its first
  /// calls.
  void run(void Function(FakeAsync async) body) {
    fakeAsync((FakeAsync async) {
      playback = FakePlayback()
        ..images['image:spotify:track:a'] = coverA
        ..images['image:spotify:track:b'] = coverB;
      widget = FakeHomeWidget();
      loggedIn = ValueNotifier<bool>(true);
      final HomeWidgetController controller = HomeWidgetController(
        playback: playback,
        widget: widget,
        loggedIn: loggedIn,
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

    test('a long track again and again, until it pauses', () {
      run((FakeAsync async) {
        playback.report(_player());
        async.flushMicrotasks();
        widget.calls.clear();

        async.elapse(HomeWidgetController.confirmEvery * 2);
        expect(widget.calls, <String>['show', 'show']);

        playback.report(_player(paused: true));
        async.flushMicrotasks();
        widget.calls.clear();
        async.elapse(HomeWidgetController.confirmEvery * 2);
        expect(widget.calls, isEmpty);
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
        async.flushMicrotasks();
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

    test('does nothing without a bridge', () async {
      final MethodChannelHomeWidget widget = MethodChannelHomeWidget();
      await widget.show(_player());
      await widget.showLastPlayed();
      await widget.clear();
    });
  });
}
