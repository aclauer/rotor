import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart' hide test;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/art/art_cache.dart';
import 'package:rotor/src/playback/connect_playback.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import '../spotify/fakes.dart';
import '../support/fake_time.dart';

const Map<String, Object?> _song = <String, Object?>{
  'type': 'track',
  'uri': 'spotify:track:a',
  'name': 'Song',
  'duration_ms': 200000,
  'artists': <Object?>[
    <String, Object?>{'name': 'Ann'},
    <String, Object?>{'name': 'Bob'},
  ],
  'album': <String, Object?>{
    'name': 'Album',
    'images': <Object?>[
      <String, Object?>{'url': 'https://img.test/s', 'width': 64},
      <String, Object?>{'url': 'https://img.test/l', 'width': 640},
      <String, Object?>{'url': 'https://img.test/m', 'width': 300},
    ],
  },
};

/// A speaker that plays, as the Web API tells it.
class _Speaker {
  String? id = 'speaker-1';
  bool playing = true;
  Object? shuffle;
  int progress = 10000;
  Map<String, Object?>? item = _song;

  /// Whether no device is active: 204.
  bool gone = false;

  /// The status of the next requests, or null for the usual one.
  int? status;
  Map<String, String> headers = const <String, String>{};
  String body = '';

  /// When set, the next request waits for it before answering.
  Completer<void>? hangNext;

  final List<String> calls = <String>[];

  int get reads =>
      calls.where((String call) => call.startsWith('GET /v1/')).length;

  Future<http.Response> handle(http.Request request) async {
    final Uri url = request.url;
    if (url.host == 'img.test') {
      calls.add('image ${request.headers.containsKey('Authorization')}');
      return http.Response.bytes(<int>[1, 2], status ?? 200);
    }
    final bool isRead = request.method == 'GET';
    calls.add(
      isRead || url.query.isEmpty
          ? '${request.method} ${url.path}'
          : '${request.method} ${url.path}?${url.query}',
    );
    // What it says is as of when the request arrived.
    final http.Response answer = _answer(isRead);
    final Completer<void>? hang = hangNext;
    hangNext = null;
    await hang?.future;
    return answer;
  }

  http.Response _answer(bool isRead) {
    if (status != null) {
      return http.Response(body, status!, headers: headers);
    }
    if (!isRead || gone) {
      return http.Response('', 204);
    }
    return http.Response(
      jsonEncode(<String, Object?>{
        'device': <String, Object?>{
          'id': id,
          'name': 'Kitchen',
          'type': 'Speaker',
          'is_active': true,
        },
        'is_playing': playing,
        'shuffle_state': ?shuffle,
        'progress_ms': progress,
        'context': <String, Object?>{'uri': 'spotify:album:x'},
        'item': item,
      }),
      200,
    );
  }
}

void main() {
  late _Speaker speaker;
  late ValueNotifier<bool> foreground;
  late ConnectPlayback playback;
  late List<PlayerState> states;
  late List<PlaybackError> errors;
  late List<(PlayRequest, String)> selections;
  late bool plays;
  late bool Function() wanted;
  Completer<void>? playGate;

  setUpInFakeTime(() {
    speaker = _Speaker();
    foreground = ValueNotifier<bool>(true);
    states = <PlayerState>[];
    errors = <PlaybackError>[];
    selections = <(PlayRequest, String)>[];
    plays = true;
    playGate = null;
    playback = ConnectPlayback(
      api: SpotifyWebApi(
        auth: FakeSpotifyAuth(loggedIn: true),
        httpClient: MockClient(speaker.handle),
        maxRateLimitRetries: 0,
        maxServerErrorRetries: 0,
      ),
      playOn:
          (
            PlayRequest request,
            String deviceId, {
            required bool Function() isWanted,
          }) async {
            selections.add((request, deviceId));
            wanted = isWanted;
            await playGate?.future;
            return plays;
          },
      covers: ArtCache.http(MockClient(speaker.handle)),
      inForeground: foreground,
    );
    playback.playerStates.listen(states.add);
    playback.errors.listen(errors.add);
  });

  tearDown(() => playback.dispose());

  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  /// Starts from a first read, and forgets the requests so far.
  Future<void> follow() async {
    playback.start(await playback.read());
    await pumpEventQueue();
    speaker.calls.clear();
    states.clear();
  }

  test(
    'read tells the device and what it plays, and changes nothing',
    () async {
      final ConnectSnapshot snapshot = (await playback.read())!;

      expect(snapshot.device.id, 'speaker-1');
      expect(snapshot.device.name, 'Kitchen');
      expect(snapshot.isPlaying, isTrue);
      final PlayerState player = snapshot.player!;
      expect(player.trackUri, 'spotify:track:a');
      expect(player.artistName, 'Ann, Bob');
      expect(player.albumName, 'Album');
      expect(player.imageRef, 'https://img.test/l');
      expect(player.position, const Duration(seconds: 10));
      expect(player.duration, const Duration(seconds: 200));
      expect(player.contextUri, 'spotify:album:x');
      expect(player.reportedAt, clock.now());
      expect(playback.device.value, isNull);
      expect(playback.state.value.connection, PlaybackConnection.disconnected);

      speaker.gone = true;
      expect(await playback.read(), isNull);
      speaker.status = 500;
      await expectLater(playback.read(), throwsA(isA<SpotifyApiFailed>()));
      await wait(60000);
      expect(speaker.reads, 3);
    },
  );

  test('reads an episode with its show', () async {
    speaker.item = <String, Object?>{
      'type': 'episode',
      'uri': 'spotify:episode:e',
      'name': 'Episode',
      'duration_ms': 1000,
      'show': <String, Object?>{'name': 'Show'},
    };

    final PlayerState player = (await playback.read())!.player!;

    expect(player.isEpisode, isTrue);
    expect(player.artistName, 'Show');
  });

  test('shows a snapshot at once, and reads right away without one', () async {
    final ConnectSnapshot? snapshot = await playback.read();
    playback.start(snapshot);
    expect(playback.device.value?.id, 'speaker-1');
    expect(playback.state.value.connection, PlaybackConnection.connected);
    expect(playback.state.value.player?.trackName, 'Song');
    expect(speaker.reads, 1);

    playback
      ..stop()
      ..start();
    await wait(1);
    expect(speaker.reads, 2);
  });

  test('reads every few seconds, and tells only what is new', () async {
    await follow();

    speaker.progress = 15000;
    await wait(5000);
    expect(speaker.reads, 1);
    expect(states, isEmpty);

    // A jump, then another track.
    speaker.progress = 90000;
    await wait(5000);
    expect(states.single.position, const Duration(seconds: 90));
    speaker.item = <String, Object?>{..._song, 'uri': 'spotify:track:b'};
    await wait(5000);
    expect(states.last.trackUri, 'spotify:track:b');
  });

  test('tells when shuffle changes elsewhere', () async {
    await follow();
    for (final Object? shuffle in <Object?>[true, false, 'odd', true]) {
      speaker.shuffle = shuffle;
      await wait(5000);
      expect(states.last.isShuffling, shuffle is bool ? shuffle : null);
    }
    expect(states, hasLength(4));
  });

  test('reads less often while paused, and sooner at the end', () async {
    speaker.playing = false;
    await follow();
    await wait(14000);
    expect(speaker.reads, 0);
    await wait(1000);
    expect(speaker.reads, 1);

    speaker
      ..playing = true
      ..progress = 198000;
    await follow();
    await wait(3000);
    expect(speaker.reads, 1);
  });

  test('reads only in the foreground, and on coming back', () async {
    await follow();
    foreground.value = false;
    await wait(60000);
    expect(speaker.reads, 0);

    foreground.value = true;
    await wait(1);
    expect(speaker.reads, 1);
  });

  test('stop ends the reads and drops a late answer', () async {
    await follow();
    final Completer<void> hang = Completer<void>();
    speaker
      ..hangNext = hang
      ..progress = 90000;
    await wait(5000);
    expect(speaker.reads, 1);

    playback.stop();
    hang.complete();
    await wait(60000);

    expect(states, isEmpty);
    expect(speaker.reads, 1);
    expect(playback.device.value, isNull);
    expect(playback.state.value.connection, PlaybackConnection.disconnected);
  });

  test('follows the music to another device, and notices none', () async {
    await follow();
    speaker.id = 'speaker-2';
    await wait(5000);
    expect(playback.device.value?.id, 'speaker-2');

    speaker.gone = true;
    await wait(5000);
    expect(playback.device.value, isNull);
    expect(playback.state.value.player?.isPaused, isTrue);
  });

  test('waits as long as Spotify asks, also after a command', () async {
    await follow();
    speaker
      ..status = 429
      ..headers = const <String, String>{'retry-after': '40'};
    await wait(5000);
    expect(speaker.reads, 1);
    speaker.status = null;

    await playback.skipNext();
    await wait(39000);
    expect(speaker.reads, 1);
    await wait(1000);
    expect(speaker.reads, 2);
  });

  test('waits longer after each failure', () async {
    await follow();
    speaker.status = 500;
    // At 5, 15 and 35 seconds.
    await wait(34000);
    expect(speaker.reads, 2);
    await wait(1000);
    expect(speaker.reads, 3);
  });

  test('the buttons go to the active device, then it reads once', () async {
    await follow();

    await playback.togglePlayPause();
    expect(playback.state.value.player?.isPaused, isTrue);
    await playback.togglePlayPause();
    expect(playback.state.value.player?.isPaused, isFalse);
    await playback.skipNext();
    await playback.seek(const Duration(seconds: 30));
    expect(playback.state.value.player?.position, const Duration(seconds: 30));
    expect(speaker.calls, <String>[
      'PUT /v1/me/player/pause',
      'PUT /v1/me/player/play',
      'POST /v1/me/player/next',
      'PUT /v1/me/player/seek?position_ms=30000',
    ]);

    await wait(1000);
    expect(speaker.reads, 1);
    expect(errors, isEmpty);
  });

  test(
    'Previous starts the track again, or goes back near its start',
    () async {
      await follow();
      await playback.skipPrevious();
      await playback.skipPrevious();

      expect(speaker.calls, <String>[
        'PUT /v1/me/player/seek?position_ms=0',
        'POST /v1/me/player/previous',
      ]);
    },
  );

  test('an answer from before a command is dropped', () async {
    await follow();
    final Completer<void> hang = Completer<void>();
    speaker.hangNext = hang;
    await wait(5000);

    await playback.togglePlayPause();
    hang.complete();
    await pumpEventQueue();

    expect(playback.state.value.player?.isPaused, isTrue);
  });

  test('a selection plays on the followed device', () async {
    await follow();
    const PlayRequest song = PlayRequest.track('spotify:track:z');
    await playback.play(song);
    expect(selections, <(PlayRequest, String)>[(song, 'speaker-1')]);

    plays = false;
    await playback.play(song);
    await pumpEventQueue();
    expect(errors, <PlaybackError>[const PlayRefused()]);
  });

  test('an error arrives before the command ends', () async {
    await follow();
    plays = false;

    await playback.play(const PlayRequest.track('spotify:track:z'));

    expect(errors, <PlaybackError>[const PlayRefused()]);
  });

  test('a selection is refused on a device without an ID', () async {
    speaker.id = null;
    await follow();

    await playback.play(const PlayRequest.track('spotify:track:z'));
    await pumpEventQueue();

    expect(selections, isEmpty);
    expect(errors, <PlaybackError>[const PlayRefused()]);
  });

  test('a selection before the first read asks where to play', () async {
    playback.start();
    await playback.play(const PlayRequest.track('spotify:track:z'));
    expect(selections.single.$2, 'speaker-1');

    speaker.gone = true;
    playback
      ..stop()
      ..start();
    await playback.play(const PlayRequest.track('spotify:track:z'));
    await pumpEventQueue();
    expect(selections, hasLength(1));
    expect(errors, <PlaybackError>[const DeviceUnavailable()]);
  });

  test('Play/Pause before the first read asks whether it plays', () async {
    playback.start();
    await playback.togglePlayPause();
    expect(speaker.calls.last, 'PUT /v1/me/player/pause');
    expect(speaker.calls, isNot(contains('PUT /v1/me/player/play')));

    speaker
      ..gone = true
      ..calls.clear();
    playback
      ..stop()
      ..start();
    await playback.togglePlayPause();
    await pumpEventQueue();
    expect(speaker.calls, isNot(contains(startsWith('PUT'))));
    expect(errors, <PlaybackError>[const DeviceUnavailable()]);
  });

  test('stop during the first read sends no command', () async {
    final Completer<void> hang = Completer<void>();
    speaker.hangNext = hang;
    playback.start();
    final Future<void> pressed = playback.togglePlayPause();
    await pumpEventQueue();

    playback.stop();
    hang.complete();
    await pressed;

    expect(speaker.calls, isNot(contains(startsWith('PUT'))));
    expect(errors, isEmpty);
  });

  test('only the newest of quick selections plays', () async {
    await follow();
    playGate = Completer<void>();
    plays = false;
    PlayRequest song(String id) => PlayRequest.track('spotify:track:$id');

    final Future<void> first = playback.play(song('1'));
    await pumpEventQueue();
    expect(wanted(), isTrue);
    final Future<void> second = playback.play(song('2'));
    final Future<void> third = playback.play(song('3'));
    // The one that runs is no longer wanted, and the next never starts.
    expect(wanted(), isFalse);
    playGate!.complete();
    playGate = null;
    await first;
    plays = true;
    await Future.wait(<Future<void>>[second, third]);
    await pumpEventQueue();

    expect(selections.map(((PlayRequest, String) s) => s.$1), <PlayRequest>[
      song('1'),
      song('3'),
    ]);
    expect(errors, isEmpty);
  });

  test('stop during a selection ends it without an error', () async {
    await follow();
    playGate = Completer<void>();
    plays = false;
    final Future<void> played = playback.play(
      const PlayRequest.track('spotify:track:z'),
    );
    await pumpEventQueue();

    playback.stop();
    expect(wanted(), isFalse);
    playGate!.complete();
    await played;
    await wait(60000);

    expect(errors, isEmpty);
    expect(speaker.reads, 0);
  });

  group('an answer that still says what was before', () {
    test('a pause or a resume is read again, and not shown', () async {
      await follow();
      await playback.togglePlayPause();
      await wait(2010);
      // Still playing, says Spotify.
      expect(speaker.reads, 2);
      expect(playback.state.value.player?.isPaused, isTrue);

      speaker.playing = false;
      await wait(1000);
      expect(speaker.reads, 3);
      await wait(10000);
      expect(speaker.reads, 3);

      speaker.calls.clear();
      await playback.togglePlayPause();
      await wait(1010);
      expect(playback.state.value.player?.isPaused, isFalse);
      speaker.playing = true;
      await wait(1000);
      expect(speaker.reads, 2);
      expect(playback.state.value.player?.isPaused, isFalse);
    });

    test('a skip is read again until the track changes', () async {
      await follow();
      await playback.skipNext();
      speaker.progress = 11000;
      await wait(1000);
      expect(speaker.reads, 1);

      speaker
        ..item = <String, Object?>{..._song, 'uri': 'spotify:track:b'}
        ..progress = 500;
      await wait(1000);
      expect(speaker.reads, 2);
      expect(playback.state.value.player?.trackUri, 'spotify:track:b');
      await wait(4000);
      expect(speaker.reads, 2);
    });

    test('is believed after a few tries', () async {
      await follow();
      await playback.togglePlayPause();

      await wait(4010);

      expect(speaker.reads, 1 + ConnectPlayback.maxRechecks);
      expect(playback.state.value.player?.isPaused, isFalse);
    });
  });

  test('plays on with nothing to describe, such as an ad', () async {
    speaker.item = null;
    await follow();
    expect(playback.state.value.player, isNull);

    // Read as often as a song, and ⏯ pauses it.
    await wait(5000);
    expect(speaker.reads, 1);
    speaker.calls.clear();
    await playback.togglePlayPause();
    expect(speaker.calls, <String>['PUT /v1/me/player/pause']);
  });

  test('without widths, the first cover is the widest', () async {
    speaker.item = <String, Object?>{
      ..._song,
      'album': <String, Object?>{
        'images': <Object?>[
          <String, Object?>{'url': 'https://img.test/1'},
          <String, Object?>{'url': 'https://img.test/2'},
        ],
      },
    };
    expect((await playback.read())!.player!.imageRef, 'https://img.test/1');
  });

  test('nothing is sent while stopped', () async {
    await playback.togglePlayPause();
    await playback.play(const PlayRequest.track('spotify:track:z'));

    expect(speaker.calls, isEmpty);
    expect(selections, isEmpty);
  });

  for (final (int status, String body, Type error) in <(int, String, Type)>[
    (403, '{"error":{"reason":"PREMIUM_REQUIRED"}}', PremiumRequired),
    (
      403,
      '{"error":{"message":"Player command failed: Premium required"}}',
      PremiumRequired,
    ),
    (403, '', CommandRefused),
    (404, '', DeviceUnavailable),
    (500, '', ConnectionFailed),
  ]) {
    test('a $status $body reports $error and goes on following', () async {
      await follow();
      speaker
        ..status = status
        ..body = body;

      await playback.togglePlayPause();
      await pumpEventQueue();

      expect(errors.single.runtimeType, error);
      expect(playback.state.value.player?.isPaused, isFalse);
      expect(playback.device.value, isNotNull);
    });
  }

  test('loads a cover through the app\'s images, without a token', () async {
    final Uint8List? cover = await playback.fetchImage('https://img.test/l');
    await playback.fetchImage('https://img.test/l');

    expect(cover, <int>[1, 2]);
    expect(speaker.calls, <String>['image false']);

    expect(await playback.fetchImage('http://img.test/l'), isNull);
    speaker.status = 404;
    expect(await playback.fetchImage('https://img.test/x'), isNull);
  });
}
