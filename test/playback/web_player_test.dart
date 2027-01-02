import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide test;

import 'package:rotor/src/playback/web_player.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';

import '../support/fake_time.dart';
import 'fake_web_player.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('test/web_player');
  const StandardMethodCodec codec = StandardMethodCodec();
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> calls;
  late List<WebPlayerEvent> events;
  late WebViewWebPlayer player;

  /// Whether each token asked for was to be a new one.
  late List<bool> tokenRequests;
  late Future<String> Function() token;

  Future<String> accessToken({bool forceRefresh = false}) {
    tokenRequests.add(forceRefresh);
    return token();
  }

  void answer(Object? Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      return handler(call);
    });
  }

  int page() =>
      (calls.lastWhere((MethodCall call) => call.method == 'load').arguments
              as Map<Object?, Object?>)['page']!
          as int;

  /// Sends an event of the page numbered [from], by default the loaded one.
  Future<void> send(
    String type, [
    Map<String, Object?> data = const <String, Object?>{},
    int? from,
  ]) async {
    unawaited(
      messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(
          MethodCall('event', <String, Object?>{
            'page': from ?? page(),
            'type': type,
            'data': data,
          }),
        ),
        (_) {},
      ),
    );
    await Future<void>.delayed(Duration.zero);
  }

  Map<String, Object?> song({
    int positionMs = 0,
    bool paused = false,
    bool loading = false,
    String uri = 'spotify:track:a',
    String kind = 'track',
    String? contextUri,
    String? originalUri,
    String? nextUri,
    String? previousUri,
  }) => <String, Object?>{
    'state': <String, Object?>{
      'uri': uri,
      'originalUri': originalUri,
      'contextUri': contextUri,
      'nextUri': nextUri,
      'previousUri': previousUri,
      'name': 'Song',
      'artists': <String>['One', 'Two'],
      'album': 'Album',
      'coverUrl': 'https://example.com/cover',
      'kind': kind,
      'positionMs': positionMs,
      'durationMs': 180000.4,
      'paused': paused,
      'loading': loading,
    },
  };

  List<WebPlayerState?> states() => <WebPlayerState?>[
    for (final WebPlayerEvent event in events)
      if (event is WebPlayerStateChanged) event.state,
  ];

  List<Object?> sentTokens() => <Object?>[
    for (final MethodCall call in calls)
      if (call.method == 'token')
        (call.arguments as Map<Object?, Object?>)['token'],
  ];

  setUpInFakeTime(() {
    calls = <MethodCall>[];
    events = <WebPlayerEvent>[];
    tokenRequests = <bool>[];
    token = () async => 'token';
    player = WebViewWebPlayer(channel: channel);
    player.events.listen(events.add);
    answer((MethodCall call) => true);
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('does nothing until it is loaded', () async {
    expect(await player.pause(), WebPlayerCommandResult.notReady);
    await player.unload();
    expect(calls, isEmpty);
  });

  test('without a bridge, nothing loads and no command is sent', () async {
    answer((MethodCall call) => throw MissingPluginException());
    expect(await player.load(accessToken), isFalse);
    expect(await player.resume(), WebPlayerCommandResult.notReady);
    await player.unload();
    await Future<void>.delayed(WebViewWebPlayer.readyTimeout * 2);
    expect(events, isEmpty);
  });

  test('the page it loads is in the app', () async {
    expect(await player.load(accessToken), isTrue);
    expect(calls.single.arguments, <String, Object?>{
      'page': 1,
      'asset': WebViewWebPlayer.asset,
      'frameScript': WebViewWebPlayer.frameScript,
    });
    expect(
      await rootBundle.loadString(WebViewWebPlayer.frameScript),
      contains('setPositionState'),
    );
    expect(
      await rootBundle.loadString(WebViewWebPlayer.asset),
      contains('https://sdk.scdn.co/spotify-player.js'),
    );
  });

  group('commands', () {
    setUpInFakeTime(() => unawaited(player.load(accessToken)));

    test('are sent with their arguments', () async {
      await send('ready', <String, Object?>{'deviceId': 'd'});
      calls.clear();
      await player.pause();
      await player.resume();
      await player.seek(const Duration(seconds: 5));
      await player.seek(const Duration(seconds: -5));
      await player.next();
      await player.previous();
      expect(
        <Object?>[
          for (final MethodCall call in calls)
            (call.arguments as Map<Object?, Object?>).values.toList(),
        ],
        <Object?>[
          <Object?>['pause', null],
          <Object?>['resume', null],
          <Object?>['seek', 5000],
          <Object?>['seek', 0],
          <Object?>['nextTrack', null],
          <Object?>['previousTrack', null],
        ],
      );
    });

    test("answer the bridge's result", () async {
      await send('ready', <String, Object?>{'deviceId': 'd'});
      for (final WebPlayerCommandResult result
          in WebPlayerCommandResult.values) {
        answer((MethodCall call) => result.name);
        expect(await player.pause(), result);
      }
      answer((MethodCall call) => throw PlatformException(code: 'error'));
      expect(await player.pause(), WebPlayerCommandResult.failed);
    });

    test('fail when the page does not answer in time', () async {
      await send('ready', <String, Object?>{'deviceId': 'd'});
      messenger.setMockMethodCallHandler(
        channel,
        (MethodCall call) => Completer<Object?>().future,
      );
      expect(await player.pause(), WebPlayerCommandResult.failed);
      await player.unload();
      expect(player.deviceId, isNull);
    });

    test('never reach a page that has not been ready', () async {
      calls.clear();
      expect(await player.resume(), WebPlayerCommandResult.notReady);
      expect(calls, isEmpty);
    });

    test('still reach a page that went offline', () async {
      await send('ready', <String, Object?>{'deviceId': 'd'});
      await send('not_ready', <String, Object?>{'deviceId': 'd'});
      answer((MethodCall call) => 'sent');
      expect(await player.pause(), WebPlayerCommandResult.sent);
    });
  });

  test('asks whether something else uses the sound', () async {
    for (final Object? answered in <Object?>['call', 'other', 'none', null]) {
      answer((MethodCall call) => answered);
      expect(await player.isSoundInUse(), answered != 'none');
    }
    expect(calls.last.method, 'soundInUse');
  });

  group('ready', () {
    test('gives the device ID, and goes away and comes back', () async {
      await player.load(accessToken);
      expect(player.deviceId, isNull);
      await send('ready', <String, Object?>{'deviceId': 'd'});
      expect(player.deviceId, 'd');
      await send('ready', <String, Object?>{'deviceId': 'd'});
      await send('not_ready', <String, Object?>{'deviceId': 'd'});
      expect(player.deviceId, isNull);
      await send('not_ready', <String, Object?>{'deviceId': 'd'});
      await send('ready', <String, Object?>{'deviceId': 'd'});
      expect(player.deviceId, 'd');
      expect(events, <Object>[
        const WebPlayerReady('d'),
        isA<WebPlayerNotReady>(),
        const WebPlayerReady('d'),
      ]);
      expect(calls.map((MethodCall call) => call.method), <String>['load']);
    });

    test('in time, nothing fails later', () async {
      await player.load(accessToken);
      await send('ready', <String, Object?>{'deviceId': 'd'});
      await Future<void>.delayed(WebViewWebPlayer.readyTimeout * 2);
      expect(events, const <WebPlayerEvent>[WebPlayerReady('d')]);
    });

    test('fails to start when it takes too long, and may still come', () async {
      await player.load(accessToken);
      await Future<void>.delayed(WebViewWebPlayer.readyTimeout * 2);
      expect((events.single as WebPlayerFailed).error, WebPlayerError.start);
      await send('ready', <String, Object?>{'deviceId': 'd'});
      expect(player.deviceId, 'd');
    });
  });

  group('state', () {
    setUpInFakeTime(() => unawaited(player.load(accessToken)));

    test('has what the player plays', () async {
      await send('state', song(positionMs: 1500, kind: 'episode'));
      expect(
        states().single,
        WebPlayerState(
          uri: 'spotify:track:a',
          name: 'Song',
          artists: const <String>['One', 'Two'],
          albumName: 'Album',
          coverUrl: Uri.parse('https://example.com/cover'),
          position: const Duration(milliseconds: 1500),
          duration: const Duration(minutes: 3),
          isPaused: false,
          type: WebPlayerItemType.episode,
        ),
      );
    });

    test('reads a state with only a URI', () {
      final WebPlayerState state = WebPlayerState.tryParse(<String, Object?>{
        'uri': 'spotify:track:a',
        'positionMs': -3,
        'durationMs': double.nan,
      })!;
      expect(state.name, isEmpty);
      expect(state.artists, isEmpty);
      expect(state.coverUrl, isNull);
      expect(state.contextUri, isNull);
      expect(state.originalUri, isNull);
      expect(state.position, Duration.zero);
      expect(state.duration, Duration.zero);
      expect(state.type, WebPlayerItemType.song);
      expect(state.canSeek, isTrue);
      expect(state.canSkipNext, isTrue);
      expect(state.canSkipPrevious, isTrue);
      expect(state.isShuffling, isNull);
    });

    test('tells when only shuffle changed', () async {
      for (final Object? shuffling in <Object?>[false, true, 'odd']) {
        await send('state', <String, Object?>{
          'state': <String, Object?>{
            'uri': 'spotify:track:a',
            'paused': true,
            'shuffling': shuffling,
          },
        });
      }
      expect(
        states().map((WebPlayerState? state) => state!.isShuffling),
        <bool?>[false, true, null],
      );
    });

    test('reads what Spotify disallows, and an ad', () {
      final WebPlayerState state = WebPlayerState.tryParse(<String, Object?>{
        'uri': 'spotify:ad:a',
        'kind': 'ad',
        'coverUrl': '',
        'canSeek': false,
        'canSkipNext': false,
        'canSkipPrevious': false,
      })!;
      expect(state.type, WebPlayerItemType.ad);
      expect(state.canSeek, isFalse);
      expect(state.canSkipNext, isFalse);
      expect(state.canSkipPrevious, isFalse);
      expect(state.coverUrl, isNull);
    });

    test('that names no track is not taken for nothing loaded', () async {
      await send('state', song());
      await send('state', <String, Object?>{'state': <String, Object?>{}});
      await send('state', <String, Object?>{
        'state': <String, Object?>{'uri': ''},
      });
      expect(states(), hasLength(1));
    });

    test('names the context and the track asked for, if there are', () async {
      await send('state', song());
      await send('state', song(contextUri: 'spotify:album:x'));
      await send(
        'state',
        song(contextUri: 'spotify:album:x', originalUri: 'spotify:track:b'),
      );
      expect(states().map((WebPlayerState? s) => s!.contextUri), <String?>[
        null,
        'spotify:album:x',
        'spotify:album:x',
      ]);
      expect(states().map((WebPlayerState? s) => s!.originalUri), <String?>[
        null,
        null,
        'spotify:track:b',
      ]);
    });

    test('names the tracks around it', () async {
      await send(
        'state',
        song(nextUri: 'spotify:track:n', previousUri: 'spotify:track:p'),
      );
      expect(states().single!.nextUri, 'spotify:track:n');
      expect(states().single!.previousUri, 'spotify:track:p');
    });

    test('is null once nothing is loaded, and only once', () async {
      await send('state', <String, Object?>{'state': null});
      expect(events, isEmpty);
      await send('state', song());
      await send('state', <String, Object?>{'state': null});
      await send('state', <String, Object?>{'state': null});
      expect(states(), <Object?>[isA<WebPlayerState>(), null]);
    });

    test('drops states that only tell how playback moves on', () async {
      await send('state', song());
      for (int i = 0; i < 5; i++) {
        await send('state', song(positionMs: 300));
      }
      await Future<void>.delayed(const Duration(seconds: 20));
      await send('state', song(positionMs: 19500));
      expect(states(), hasLength(1));
    });

    test('passes on a jump, and a position that stood still', () async {
      await send('state', song());
      await send('state', song(positionMs: 60000));
      await Future<void>.delayed(const Duration(seconds: 5));
      await send('state', song(positionMs: 60000));
      expect(states().map((WebPlayerState? s) => s!.position.inSeconds), <int>[
        0,
        60,
        60,
      ]);
    });

    test('while paused or loading, the position is expected to stay', () async {
      for (final Map<String, Object?> state in <Map<String, Object?>>[
        song(paused: true),
        song(loading: true),
      ]) {
        events.clear();
        await send('state', state);
        await Future<void>.delayed(const Duration(minutes: 1));
        await send('state', state);
        expect(states(), hasLength(1));
      }
    });

    test('passes on a new track, a pause and a loading change', () async {
      await send('state', song());
      await send('state', song(uri: 'spotify:track:b'));
      await send('state', song(uri: 'spotify:track:b', paused: true));
      await send(
        'state',
        song(uri: 'spotify:track:b', paused: true, loading: true),
      );
      expect(states(), hasLength(4));
    });
  });

  group('token', () {
    setUpInFakeTime(() => unawaited(player.load(accessToken)));

    test('answers the request, with a new one from the second on', () async {
      await send('token_request', <String, Object?>{'id': 1});
      await send('token_request', <String, Object?>{'id': 2});
      expect(tokenRequests, <bool>[false, true]);
      expect(calls.last.arguments, <String, Object?>{
        'page': 1,
        'request': 2,
        'token': 'token',
      });
      expect(events, isEmpty);

      // A new page has no token yet.
      await player.load(accessToken);
      await send('token_request', <String, Object?>{'id': 1});
      expect(tokenRequests.last, isFalse);
    });

    test('tries again until it has one', () async {
      token = () async => throw const SpotifyAuthFailed('No network');
      await send('token_request', <String, Object?>{'id': 1});
      await Future<void>.delayed(const Duration(minutes: 5));
      expect(tokenRequests, hasLength(greaterThan(5)));
      expect(tokenRequests, isNot(contains(true)));
      expect(sentTokens(), isEmpty);

      token = () async => 'token';
      await Future<void>.delayed(WebViewWebPlayer.maxTokenRetryDelay);
      expect(sentTokens(), <String>['token']);
    });

    test('without a login, answers with none and reports it', () async {
      for (final SpotifyAuthException error in const <SpotifyAuthException>[
        SpotifyNotLoggedIn(),
        SpotifySessionExpired(),
        SpotifyConfigMissing(),
      ]) {
        await player.load(accessToken);
        events.clear();
        calls.removeWhere((MethodCall call) => call.method == 'token');
        token = () async => throw error;
        for (int id = 1; id <= 4; id++) {
          await send('token_request', <String, Object?>{'id': id});
        }
        await send('authentication_error');
        expect(sentTokens(), <String>['', '', '', '']);
        expect(events, <WebPlayerEvent>[
          WebPlayerFailed(WebPlayerError.login, error.message),
        ]);
      }
    });

    test(
      'a login that fails after the player was ready is reported again',
      () async {
        await send('authentication_error');
        await send('authentication_error');
        await send('ready', <String, Object?>{'deviceId': 'd'});
        await send('authentication_error');
        await send('authentication_error');
        expect(events, const <WebPlayerEvent>[
          WebPlayerFailed(WebPlayerError.login),
          WebPlayerReady('d'),
          WebPlayerFailed(WebPlayerError.login),
        ]);
      },
    );

    test('is not sent, or tried for, once the page is gone', () async {
      final Completer<String> late = Completer<String>();
      token = () => late.future;
      await send('token_request', <String, Object?>{'id': 1});
      await player.unload();
      late.complete('token');
      await Future<void>.delayed(Duration.zero);
      expect(sentTokens(), isEmpty);

      await player.load(accessToken);
      token = () async => throw const SpotifyAuthFailed('No network');
      await send('token_request', <String, Object?>{'id': 1});
      await player.unload();
      final int asked = tokenRequests.length;
      await Future<void>.delayed(const Duration(minutes: 5));
      expect(tokenRequests, hasLength(asked));
      expect(sentTokens(), isEmpty);
    });
  });

  group('failures', () {
    setUpInFakeTime(() => unawaited(player.load(accessToken)));

    test('have a kind and the message Spotify gave', () async {
      const Map<String, WebPlayerError> kinds = <String, WebPlayerError>{
        'authentication_error': WebPlayerError.login,
        'account_error': WebPlayerError.account,
        'initialization_error': WebPlayerError.start,
        'page_failed': WebPlayerError.start,
        'playback_error': WebPlayerError.playback,
        'autoplay_failed': WebPlayerError.playback,
      };
      for (final MapEntry<String, WebPlayerError> kind in kinds.entries) {
        events.clear();
        await send(kind.key, <String, Object?>{'message': 'Why'});
        expect(events, <WebPlayerEvent>[WebPlayerFailed(kind.value, 'Why')]);
      }
      events.clear();
      await send('script_failed');
      expect((events.single as WebPlayerFailed).error, WebPlayerError.start);
    });

    test('a failed connection is reported only without a cause', () async {
      await send('connect_failed');
      expect((events.single as WebPlayerFailed).error, WebPlayerError.start);
      await player.load(accessToken);
      events.clear();
      await send('authentication_error');
      await send('connect_failed');
      await Future<void>.delayed(WebViewWebPlayer.readyTimeout * 2);
      expect((events.single as WebPlayerFailed).error, WebPlayerError.login);
    });
  });

  group('when the system ends the page', () {
    setUpInFakeTime(() => unawaited(player.load(accessToken)));

    test('the device is gone and no command is sent', () async {
      await send('ready', <String, Object?>{'deviceId': 'd'});
      await send('state', <String, Object?>{'state': null});
      await Future<void>.delayed(const Duration(minutes: 5));
      await send('process_ended');
      expect(events.last, isA<WebPlayerEnded>());
      expect(player.deviceId, isNull);
      calls.clear();
      expect(await player.resume(), WebPlayerCommandResult.notReady);
      expect(calls, isEmpty);
    });

    test('it can load again at once', () async {
      await send('ready', <String, Object?>{'deviceId': 'old'});
      await send('state', song());
      final int old = page();
      player.events
          .where((WebPlayerEvent event) => event is WebPlayerEnded)
          .listen((_) => unawaited(player.load(accessToken)));
      await send('process_ended');
      await Future<void>.delayed(Duration.zero);
      expect(page(), isNot(old));
      expect(player.deviceId, isNull);
      expect(await player.resume(), WebPlayerCommandResult.notReady);

      events.clear();
      await send('process_ended', const <String, Object?>{}, old);
      await send('token_request', <String, Object?>{'id': 1});
      await send('ready', <String, Object?>{'deviceId': 'new'});
      await send('state', song());
      expect(player.deviceId, 'new');
      expect(tokenRequests, <bool>[false]);
      expect(events, <Object>[
        const WebPlayerReady('new'),
        isA<WebPlayerStateChanged>(),
      ]);
      answer((MethodCall call) => 'sent');
      expect(await player.resume(), WebPlayerCommandResult.sent);
    });
  });

  test('unloading removes the page, once', () async {
    await player.load(accessToken);
    await send('ready', <String, Object?>{'deviceId': 'd'});
    calls.clear();
    await player.unload();
    await player.unload();
    expect(calls.map((MethodCall call) => call.method), <String>['unload']);
    expect(player.deviceId, isNull);
  });

  test('the fake acts like the player', () async {
    final FakeWebPlayer fake = FakeWebPlayer();
    fake.events.listen(events.add);
    await fake.load(accessToken);
    expect(fake.deviceId, isNull);
    await Future<void>.delayed(Duration.zero);
    expect(fake.deviceId, 'rotor-device');
    fake
      ..report(const WebPlayerReady('rotor-device'))
      ..report(const WebPlayerStateChanged(null));
    await fake.unload();
    fake.report(const WebPlayerReady('late'));
    await fake.load(accessToken);
    await fake.unload();
    await Future<void>.delayed(Duration.zero);
    expect(events, const <WebPlayerEvent>[WebPlayerReady('rotor-device')]);
  });

  test('drops what an earlier page still sends', () async {
    await player.load(accessToken);
    final int old = page();
    await player.load(accessToken);
    await send('ready', <String, Object?>{'deviceId': 'old'}, old);
    await send('state', song(), old);
    await player.unload();
    await send('ready', <String, Object?>{'deviceId': 'd'});
    expect(events, isEmpty);
    expect(player.deviceId, isNull);
  });
}
