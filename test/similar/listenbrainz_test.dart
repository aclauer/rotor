import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart' hide test;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/similar/listenbrainz.dart';
import 'package:rotor/src/similar/similar_songs.dart';
import 'package:rotor/src/similar/song_name.dart';

import '../support/fake_time.dart';
import 'fake_listenbrainz.dart';

void main() {
  const SongName song = SongName(
    title: 'Night Drive - 2011 Remaster',
    artists: <String>['The Placeholders', 'Guest', 'Another'],
  );
  late FakeListenBrainz service;
  late ListenBrainzSource source;

  setUpInFakeTime(() {
    service = FakeListenBrainz();
    source = ListenBrainzSource(MockClient(service.answer));
  });

  test('finds songs in three requests', () async {
    final List<SimilarSong> found = await source.find(
      song,
      cancelled: Cancellation(),
    );

    expect(service.paths, <String>[
      '/acr-lookup/json',
      '/similar-recordings/json',
      '/spotify-id-from-mbid/json',
    ]);
    expect(found, hasLength(10));
    expect(
      found.first,
      SimilarSong(
        uri: 'spotify:track:${FakeListenBrainz.spotifyId(0)}',
        title: 'Similar 0',
        artist: 'Artist 0',
      ),
    );
  });

  test('sends only the title, the artists and a generic client name', () async {
    await source.find(song, cancelled: Cancellation());

    for (final http.Request request in service.requests) {
      expect(request.url.scheme, 'https');
      expect(request.url.host, ListenBrainzSource.host);
      expect(request.url.query, isEmpty);
      expect(request.headers['User-Agent'], 'MusicPlayer/1.0');
      expect(
        request.headers.keys.map((String name) => name.toLowerCase()).toSet(),
        <String>{'user-agent', 'content-type'},
      );
    }
    expect(jsonDecode(service.requests.first.body), <Object>[
      <String, Object>{
        'artist_credit_name': 'The Placeholders, Guest & Another',
        'recording_name': 'Night Drive',
      },
      <String, Object>{
        'artist_credit_name': 'The Placeholders',
        'recording_name': 'Night Drive',
      },
    ]);
    // The rest asks only about IDs the service gave.
    for (final http.Request request in service.requests.skip(1)) {
      expect(request.body, isNot(contains('Night Drive')));
      expect(request.body, isNot(contains('Placeholders')));
    }
  });

  test(
    'takes the match for all artists before the one for the first',
    () async {
      service.matches = <int>[1, 0];
      await source.find(song, cancelled: Cancellation());

      expect(service.requests[1].body, contains('match-0'));
    },
  );

  test('leaves out the song itself, repeats, and a third song by an '
      'artist', () async {
    service.similar = <(String, String)>[
      ('Night Drive (Live)', 'The Placeholders'),
      ('Night Drive', 'Cover Band'),
      ('One', 'Same'),
      ('One - Remastered 2009', 'Same'),
      ('Two', 'Same feat. Someone'),
      ('Three', 'Same & Other'),
      ('Four', 'Different'),
    ];
    final List<SimilarSong> found = await source.find(
      song,
      cancelled: Cancellation(),
    );

    expect(found.map((SimilarSong song) => song.title), <String>[
      'One',
      'Two',
      'Four',
    ]);
  });

  test('leaves out songs without a Spotify ID that makes sense', () async {
    service.ids[0] = <Object?>[];
    service.ids[1] = <Object?>['not an id', 3, FakeListenBrainz.spotifyId(1)];
    service.ids[2] = null;
    final List<SimilarSong> found = await source.find(
      song,
      cancelled: Cancellation(),
    );

    expect(found, hasLength(8));
    expect(found.first.title, 'Similar 1');
  });

  test('knows nothing like a song it has no match for', () async {
    service.matches = <int>[];

    expect(await source.find(song, cancelled: Cancellation()), isEmpty);
    expect(service.paths, hasLength(1));
  });

  test('asks about a song once, but again after a failure', () async {
    service.status = 500;
    await expectLater(
      source.find(song, cancelled: Cancellation()),
      throwsA(isA<SimilarSongsUnavailable>()),
    );
    service.status = 200;
    await source.find(song, cancelled: Cancellation());
    expect(service.paths, hasLength(4));

    expect(await source.find(song, cancelled: Cancellation()), hasLength(10));
    expect(service.paths, hasLength(4));
  });

  test('waits as long as it is asked to', () async {
    service
      ..status = 429
      ..retryAfter = '30';
    await expectLater(
      source.find(song, cancelled: Cancellation()),
      throwsA(isA<SimilarSongsUnavailable>()),
    );
    service.status = 200;
    await Future<void>.delayed(const Duration(seconds: 29));
    await expectLater(
      source.find(song, cancelled: Cancellation()),
      throwsA(isA<SimilarSongsUnavailable>()),
    );
    expect(service.paths, hasLength(1));

    await Future<void>.delayed(const Duration(seconds: 2));
    expect(await source.find(song, cancelled: Cancellation()), hasLength(10));
  });

  test('gives up on a slow, unreachable or broken service', () async {
    for (final Future<http.Response> Function(http.Request) answer
        in <Future<http.Response> Function(http.Request)>[
          (_) => Completer<http.Response>().future,
          (_) async => throw http.ClientException('offline'),
          (_) async => http.Response('<html>', 200),
          (_) async => http.Response('{"error": "no"}', 200),
          (_) async =>
              http.Response('[${' ' * ListenBrainzSource.maxBytes}]', 200),
        ]) {
      await expectLater(
        ListenBrainzSource(MockClient(answer))
            .find(song, cancelled: Cancellation()),
        throwsA(isA<SimilarSongsUnavailable>()),
      );
    }
  });

  test('asks nothing more once cancelled', () async {
    final Cancellation cancelled = Cancellation();
    service.delay = const Duration(seconds: 1);
    final Future<List<SimilarSong>> finding = source.find(
      song,
      cancelled: cancelled,
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    cancelled.cancel();

    await expectLater(finding, throwsA(isA<SimilarSongsUnavailable>()));
    expect(service.paths, hasLength(1));
  });
}
