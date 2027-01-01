import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/playback/web_player.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';

import 'support/fake_platform.dart';
import 'support/fake_web_sdk.dart';

/// The web player's real bridge and web view, with a made-up SDK in Rotor's
/// page. Part of `rotor_journeys.dart`, before the journeys, which replace
/// the bridge.
void webPlayerPageTests() {
  late WebViewWebPlayer player;
  late List<WebPlayerEvent> events;

  setUp(() async {
    FakeSpotifyHost.checkDevice();
    player = await FakeWebSdk.player();
    events = <WebPlayerEvent>[];
    player.events.listen(events.add);
  });

  tearDown(() => player.unload());

  /// The file that asks `tool/e2e.sh` to end this simulator's web pages,
  /// as iOS does to an app in the background.
  const String endPages = String.fromEnvironment('E2E_END_PAGES');

  Future<String> token({bool forceRefresh = false}) async => 'made-up';

  String? song() =>
      events.whereType<WebPlayerStateChanged>().lastOrNull?.state?.name;

  Future<void> waitUntil(String what, bool Function() isTrue) async {
    final Stopwatch waiting = Stopwatch()..start();
    while (!isTrue()) {
      if (waiting.elapsed > const Duration(seconds: 15)) {
        fail('Waited too long for $what. Events: $events');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<void> load([AccessTokenProvider? accessToken]) async {
    events.clear();
    expect(await player.load(accessToken ?? token), isTrue);
    await waitUntil('a song', () => song() != null);
  }

  Future<void> seek(FakeSeek seek) => player.seek(seek.position);

  testWidgets('loads, plays and takes commands', (WidgetTester tester) async {
    await load();
    expect(events.first, isA<WebPlayerReady>());
    expect(player.deviceId, startsWith('fake-'));
    final WebPlayerState state = events
        .whereType<WebPlayerStateChanged>()
        .first
        .state!;
    expect(state.contextUri, 'fake:list');
    expect(state.originalUri, isNull);
    expect(state.coverUrl, Uri.parse('https://example.com/1'));
    expect(state.canSkipPrevious, isFalse);
    expect(state.canSeek, isTrue);

    expect(await player.pause(), WebPlayerCommandResult.sent);
    await waitUntil(
      'a pause',
      () => (events.last as WebPlayerStateChanged).state?.isPaused ?? false,
    );
    expect(await player.resume(), WebPlayerCommandResult.sent);
    expect(await player.next(), WebPlayerCommandResult.sent);
    await waitUntil('the next song', () => song() == 'next');
    expect(await player.previous(), WebPlayerCommandResult.sent);
    await waitUntil('the previous song', () => song() == 'previous');
    expect(
      await player.seek(const Duration(seconds: 5)),
      WebPlayerCommandResult.sent,
    );
    await waitUntil('the seek', () => song() == 'seek 5000');
  });

  testWidgets('a token reaches the page unchanged', (
    WidgetTester tester,
  ) async {
    const String odd = 'a\'b"c`\${1}\\n</script>\n é';
    await load(({bool forceRefresh = false}) async => odd);
    expect(song(), 'token $odd');
  });

  testWidgets('with nothing loaded, commands say so', (
    WidgetTester tester,
  ) async {
    await load();
    await seek(FakeSeek.takeOver);
    await waitUntil(
      'the takeover',
      () => events.last == const WebPlayerStateChanged(null),
    );
    expect(await player.pause(), WebPlayerCommandResult.nothingLoaded);
  });

  testWidgets('a command that throws fails, and the page goes on', (
    WidgetTester tester,
  ) async {
    await load();
    expect(
      await player.seek(FakeSeek.fail.position),
      WebPlayerCommandResult.failed,
    );
    expect(await player.next(), WebPlayerCommandResult.sent);
    expect(events.whereType<WebPlayerEnded>(), isEmpty);
  });

  testWidgets('messages that make no sense change nothing', (
    WidgetTester tester,
  ) async {
    await load();
    final String? device = player.deviceId;
    events.clear();
    await seek(FakeSeek.sendNonsense);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(events, isEmpty);
    expect(player.deviceId, device);
    expect(await player.next(), WebPlayerCommandResult.sent);
  });

  testWidgets('no other address loads, and the page stays', (
    WidgetTester tester,
  ) async {
    await load();
    for (final FakeSeek way in <FakeSeek>[FakeSeek.leave, FakeSeek.addFrame]) {
      await seek(way);
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(await player.next(), WebPlayerCommandResult.sent);
    }
    expect(events.whereType<WebPlayerFailed>(), isEmpty);
    expect(events.whereType<WebPlayerEnded>(), isEmpty);
  });

  testWidgets('an unloaded or replaced page has time to disconnect', (
    WidgetTester tester,
  ) async {
    for (final bool unloads in <bool>[true, false]) {
      await load();
      final String? before = player.deviceId;
      await seek(FakeSeek.forget);
      if (unloads) {
        await player.unload();
        expect(player.deviceId, isNull);
      }
      await load();
      expect(player.deviceId, isNot(before));
      await Future<void>.delayed(const Duration(seconds: 2));
      await seek(FakeSeek.whatEarlierPageDid);
      await waitUntil('the answer', () => song()?.startsWith('left') ?? false);
      expect(song(), 'left done', reason: 'unloads: $unloads');
    }
  });

  testWidgets('loading twice at once leaves one player that works', (
    WidgetTester tester,
  ) async {
    final Future<bool> first = player.load(token);
    final Future<bool> second = player.load(token);
    expect(await first, isTrue);
    expect(await second, isTrue);
    await waitUntil('a song', () => song() != null);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(events.whereType<WebPlayerReady>(), hasLength(1));
    expect(events.whereType<WebPlayerFailed>(), isEmpty);
    expect(await player.next(), WebPlayerCommandResult.sent);
    await waitUntil('the next song', () => song() == 'next');
  });

  testWidgets('loading right after unloading, without waiting, works', (
    WidgetTester tester,
  ) async {
    await load();
    final String? before = player.deviceId;
    final Future<void> unloaded = player.unload();
    await load();
    await unloaded;
    // The page before is removed for good only now.
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(player.deviceId, isNot(before));
    expect(await player.next(), WebPlayerCommandResult.sent);
    await waitUntil('the next song', () => song() == 'next');
  });

  testWidgets('iOS gets the times in seconds, whatever the SDK gives', (
    WidgetTester tester,
  ) async {
    for (final FakeSeek unit in <FakeSeek>[
      FakeSeek.playInMilliseconds,
      FakeSeek.playInSeconds,
    ]) {
      await load();
      Future<void> expectTimes(String times) async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await seek(FakeSeek.whatTimes);
        await waitUntil(
          'the times',
          () => song()?.startsWith('times') ?? false,
        );
        expect(song(), 'times $times', reason: unit.name);
      }

      await seek(unit);
      await expectTimes('38 of 355');
      // Another song, a pause and playing on.
      await player.next();
      await expectTimes('0 of 180');
      await seek(unit);
      await player.pause();
      await player.resume();
      await expectTimes('38 of 355');
    }
  });

  testWidgets('says whether something else uses the sound', (
    WidgetTester tester,
  ) async {
    await load();
    expect(
      await const MethodChannel(WebViewWebPlayer.channelName)
          .invokeMethod<String>('soundInUse'),
      isIn(<String>['none', 'other']),
    );
    // The simulator shares the computer's network, which the tests need.
    expect(await player.isOffline(), isFalse);
  });

  testWidgets('a page that hangs holds up neither commands nor unloading', (
    WidgetTester tester,
  ) async {
    await load();
    final Stopwatch taken = Stopwatch()..start();
    expect(
      await player.seek(FakeSeek.hang.position),
      WebPlayerCommandResult.failed,
    );
    await player.unload();
    expect(taken.elapsed, lessThan(const Duration(seconds: 8)));
    await load();
    expect(await player.next(), WebPlayerCommandResult.sent);
  });

  testWidgets('a page the system ends is reported once, and loads again', (
    WidgetTester tester,
  ) async {
    await load();
    final String? before = player.deviceId;
    File(endPages).createSync();
    await waitUntil('the end', () => events.last is WebPlayerEnded);
    expect(player.deviceId, isNull);
    expect(await player.pause(), WebPlayerCommandResult.notReady);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(events.whereType<WebPlayerEnded>(), hasLength(1));

    await load();
    expect(player.deviceId, isNot(before));
    expect(await player.next(), WebPlayerCommandResult.sent);
  }, skip: endPages.isEmpty);

  testWidgets('without a login, says so once', (WidgetTester tester) async {
    expect(
      await player.load(
        ({bool forceRefresh = false}) async => throw const SpotifyNotLoggedIn(),
      ),
      isTrue,
    );
    await waitUntil('the failure', () => events.isNotEmpty);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect((events.single as WebPlayerFailed).error, WebPlayerError.login);
  });
}
