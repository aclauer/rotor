import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart' hide test;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/playback/playback.dart';

import '../support/fake_time.dart';

const SongFacts _song = SongFacts(
  title: 'Midnight Drive',
  artist: 'The Placeholders',
  album: 'Night Routes',
  duration: Duration(minutes: 3, seconds: 21, milliseconds: 600),
);

/// A record as LRCLIB sends it, with made-up lyrics.
Map<String, Object?> _record({
  String title = 'Midnight Drive',
  String artist = 'The Placeholders',
  num duration = 202,
  bool instrumental = false,
  String? plain = 'made\nup',
  String? synced = '[00:01.00]made\n[00:02.00]up',
}) => <String, Object?>{
  'id': 1,
  'trackName': title,
  'artistName': artist,
  'albumName': 'Night Routes',
  'duration': duration,
  'instrumental': instrumental,
  'plainLyrics': plain,
  'syncedLyrics': synced,
};

http.Response _json(Object? json, {int status = 200}) =>
    http.Response.bytes(utf8.encode(jsonEncode(json)), status);

final http.Response _notFound = _json(<String, Object?>{
  'name': 'TrackNotFound',
}, status: 404);

void main() {
  late List<http.Request> requests;

  /// A source whose requests get [answers], in order.
  LrclibSource source(List<FutureOr<http.Response> Function()> answers) {
    requests = <http.Request>[];
    return LrclibSource(
      MockClient((http.Request request) async {
        requests.add(request);
        return answers[requests.length - 1]();
      }),
    );
  }

  /// The kind found when every request is answered with [record].
  Future<LyricsKind> kindFor(
    Map<String, Object?> record, {
    SongFacts song = _song,
  }) async => (await source(<FutureOr<http.Response> Function()>[
    () => _json(record),
    () => _json(record),
  ]).find(song)).kind;

  group('the request', () {
    test('sends the four song facts, and who asks, and nothing else', () async {
      final LyricsText found = await source(
        <FutureOr<http.Response> Function()>[() => _json(_record())],
      ).find(_song);

      expect(found.kind, LyricsKind.synced);
      final http.Request request = requests.single;
      expect(request.method, 'GET');
      expect(request.url.origin, 'https://lrclib.net');
      expect(request.url.path, '/api/get');
      expect(request.url.queryParameters, <String, String>{
        'track_name': 'Midnight Drive',
        'artist_name': 'The Placeholders',
        'album_name': 'Night Routes',
        'duration': '202',
      });
      expect(request.headers, <String, String>{
        'User-Agent': 'MusicPlayer/1.0',
      });
      expect(request.body, isEmpty);
    });

    test('asks once more without the album and the additions', () async {
      final LrclibSource lrclib = source(<FutureOr<http.Response> Function()>[
        () => _notFound,
        () => _json(_record()),
      ]);
      final DateTime start = clock.now();

      final LyricsText found = await lrclib.find(
        const SongFacts(
          title: 'Midnight Drive - 2011 Remaster',
          artist: 'The Placeholders',
          album: 'Night Routes (Deluxe)',
          duration: Duration(seconds: 202),
        ),
      );

      expect(found.kind, LyricsKind.synced);
      expect(clock.now().difference(start), LrclibSource.requestGap);
      expect(requests, hasLength(2));
      expect(requests.last.url.queryParameters, <String, String>{
        'track_name': 'Midnight Drive',
        'artist_name': 'The Placeholders',
        'duration': '202',
      });
    });

    test('two misses mean no lyrics', () async {
      final LyricsText found = await source(
        <FutureOr<http.Response> Function()>[() => _notFound, () => _notFound],
      ).find(_song);
      expect(found.kind, LyricsKind.none);
      expect(requests, hasLength(2));
    });
  });

  group('a match without times', () {
    final Map<String, Object?> words = _record(synced: null);

    Future<LyricsKind> then(FutureOr<http.Response> Function() second) async {
      final LyricsText found = await source(
        <FutureOr<http.Response> Function()>[() => _json(words), second],
      ).find(_song);
      expect(requests, hasLength(2));
      expect(requests.last.url.queryParameters, isNot(contains('album_name')));
      return found.kind;
    }

    test('gives way to one with times', () async {
      expect(await then(() => _json(_record())), LyricsKind.synced);
    });

    test('is kept when there is nothing better', () async {
      expect(await then(() => _notFound), LyricsKind.plain);
      expect(await then(() => _json(words)), LyricsKind.plain);
      expect(
        await then(() => _json(_record(artist: 'Somebody Else'))),
        LyricsKind.plain,
      );
    });

    test('is kept when the second request fails', () async {
      expect(await then(() => http.Response('', 500)), LyricsKind.plain);
      expect(await then(() => http.Response('', 429)), LyricsKind.plain);
      expect(
        await then(() => throw http.ClientException('offline')),
        LyricsKind.plain,
      );
    });
  });

  group('matching', () {
    test('ignores case, accents, punctuation, guests and remasters', () async {
      for (final String title in <String>[
        'MIDNIGHT DRIVE',
        'Mídnight Drivé!',
        'Midnight Drive (feat. Nobody)',
        'Midnight Drive - Remastered 2011',
        'Midnight Drive [2011 Remaster]',
      ]) {
        expect(
          await kindFor(_record(title: title)),
          LyricsKind.synced,
          reason: title,
        );
      }
    });

    test('rejects another title, artist or version', () async {
      for (final Map<String, Object?> record in <Map<String, Object?>>[
        _record(title: 'Midnight Drive - Live'),
        _record(title: 'Midnight Drive (Remix)'),
        _record(title: 'Midnight'),
        _record(artist: 'Somebody Else'),
        _record()..remove('duration'),
        _record()..remove('trackName'),
      ]) {
        expect(await kindFor(record), LyricsKind.none, reason: '$record');
      }
    });

    test('names of other alphabets and of symbols are compared', () async {
      SongFacts song(String title) => SongFacts(
        title: title,
        artist: 'The Placeholders',
        album: '',
        duration: const Duration(seconds: 202),
      );
      expect(
        await kindFor(_record(title: '真夜中'), song: song('真夜中')),
        LyricsKind.synced,
      );
      expect(
        await kindFor(_record(title: '真昼'), song: song('真夜中')),
        LyricsKind.none,
      );
      expect(
        await kindFor(_record(title: '???'), song: song('!!!')),
        LyricsKind.none,
      );
    });

    test('the length may differ less without the album', () {
      bool matches(num duration, Duration tolerance) =>
          LrclibSource.matches(_record(duration: duration), _song, tolerance);
      expect(matches(204, LrclibSource.albumTolerance), isTrue);
      expect(matches(204.2, LrclibSource.albumTolerance), isFalse);
      expect(matches(203, LrclibSource.otherTolerance), isTrue);
      expect(matches(204, LrclibSource.otherTolerance), isFalse);
      expect(matches(199, LrclibSource.otherTolerance), isFalse);
    });
  });

  test('takes times if usable, else the words, else none', () async {
    expect(await kindFor(_record(synced: 'no times')), LyricsKind.plain);
    expect(await kindFor(_record(synced: null)), LyricsKind.plain);
    expect(
      await kindFor(_record(plain: null, synced: 'no times')),
      LyricsKind.plain,
    );
    expect(await kindFor(_record(plain: null, synced: null)), LyricsKind.none);
    expect(
      await kindFor(_record(plain: null, synced: null, instrumental: true)),
      LyricsKind.instrumental,
    );
  });

  group('failures', () {
    Future<void> fails(
      FutureOr<http.Response> Function() answer,
      LyricsFailure failure,
    ) async {
      await expectLater(
        source(<FutureOr<http.Response> Function()>[answer]).find(_song),
        throwsA(failure),
      );
      expect(requests, hasLength(1));
    }

    test('no answer', () async {
      await fails(
        () => throw http.ClientException('offline'),
        LyricsFailure.unreachable,
      );
      await fails(
        () => throw const SocketException('offline'),
        LyricsFailure.unreachable,
      );
      await fails(
        () => Completer<http.Response>().future,
        LyricsFailure.unreachable,
      );
    });

    test('an answer that makes no sense', () async {
      await fails(() => http.Response('<html>', 200), LyricsFailure.failed);
      await fails(() => _json(<Object?>[]), LyricsFailure.failed);
      await fails(() => http.Response('', 500), LyricsFailure.failed);
      await fails(
        () => http.Response('x' * (LrclibSource.maxBytes + 1), 200),
        LyricsFailure.failed,
      );
    });

    /// Finds a song from an answer whose body never ends, a chunk of
    /// [size] bytes every second, and returns how many chunks were sent.
    Future<int> endless(int size, LyricsFailure failure) async {
      int chunks = 0;
      Stream<List<int>> body() async* {
        while (true) {
          await Future<void>.delayed(const Duration(seconds: 1));
          chunks++;
          yield List<int>.filled(size, 0x20);
        }
      }

      final LrclibSource lrclib = LrclibSource(
        MockClient.streaming(
          (http.BaseRequest request, http.ByteStream _) async =>
              http.StreamedResponse(body(), 200),
        ),
      );
      await expectLater(lrclib.find(_song), throwsA(failure));
      await Future<void>.delayed(const Duration(minutes: 1));
      return chunks;
    }

    test('stops reading an answer that is too large', () async {
      expect(
        await endless(LrclibSource.maxBytes ~/ 2, LyricsFailure.failed),
        3,
      );
    });

    test('stops reading at the timeout', () async {
      expect(
        await endless(1, LyricsFailure.unreachable),
        lessThanOrEqualTo(11),
      );
    });

    test('sends nothing until the wait asked for is over', () async {
      final LrclibSource lrclib = source(<FutureOr<http.Response> Function()>[
        () => http.Response(
          '',
          429,
          headers: <String, String>{'retry-after': '20'},
        ),
        () => _json(_record()),
      ]);
      await expectLater(lrclib.find(_song), throwsA(LyricsFailure.busy));

      await Future<void>.delayed(const Duration(seconds: 19));
      await expectLater(lrclib.find(_song), throwsA(LyricsFailure.busy));
      expect(requests, hasLength(1));

      // Up to 30% more than asked.
      await Future<void>.delayed(const Duration(seconds: 7));
      expect((await lrclib.find(_song)).kind, LyricsKind.synced);
    });
  });

  test('only songs from Spotify with a usable length are looked up', () {
    SongFacts? facts({
      String uri = 'spotify:track:drive',
      String title = 'Midnight Drive',
      Duration duration = const Duration(minutes: 3),
      bool isEpisode = false,
    }) => SongFacts.of(
      PlayerState(
        trackUri: uri,
        trackName: title,
        artistName: 'The Placeholders',
        albumName: 'Night Routes',
        position: Duration.zero,
        duration: duration,
        isPaused: true,
        isEpisode: isEpisode,
      ),
    );
    expect(facts(), isNotNull);
    expect(facts(isEpisode: true), isNull);
    expect(facts(uri: 'spotify:local:a:b:c:1'), isNull);
    expect(facts(uri: 'spotify:ad:1'), isNull);
    expect(facts(title: ' '), isNull);
    expect(facts(duration: Duration.zero), isNull);
    expect(facts(duration: const Duration(hours: 2)), isNull);
  });
}
