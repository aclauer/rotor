import 'package:flutter_test/flutter_test.dart';
import 'package:rotor/src/search/search_cache.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import 'fake_search.dart';

void main() {
  final FakeSpotifySearch catalog = FakeSpotifySearch(
    tracks: <SpotifyTrack>[for (int i = 1; i <= 12; i++) fakeTrack('Mock $i')],
    artists: <SpotifyArtist>[
      SpotifyArtist(id: 'a1', uri: 'spotify:artist:a1', name: 'The Mockers'),
    ],
  );

  test('the four lists share one request for their first pages', () async {
    final FakeSpotifySearch search = FakeSpotifySearch(
      tracks: catalog.tracks,
      artists: catalog.artists,
    );
    final SearchQueryResults results = SearchCache(search).results('mock');

    results.request();
    await pumpEventQueue();

    expect(search.queries, <String>['mock']);
    expect(results.songs.items, hasLength(10));
    expect(results.songs.isComplete, isFalse);
    expect(results.artists.items.single.name, 'The Mockers');
    expect(results.albums.items, isEmpty);
    expect(results.albums.isComplete, isTrue);

    // Later pages load for one kind only.
    results.songs.request(20);
    await pumpEventQueue();
    expect(search.queries, hasLength(1));
    expect(search.laterPages, <String, int>{'track': 1});
    expect(results.songs.items, hasLength(12));
  });

  test('a page of mostly skipped results is topped up to a page', () async {
    // Only every fourth song can be shown.
    final FakeSpotifySearch search = FakeSpotifySearch(
      tracks: <SpotifyTrack>[
        for (int i = 1; i <= 60; i++) fakeTrack('Mock $i'),
      ],
      skips: (Object? item) =>
          int.parse((item! as SpotifyTrack).name.split(' ').last) % 4 != 0,
    );
    final SearchQueryResults results = SearchCache(search).results('mock');
    // A list loads past its first page only while something shows it.
    results.songs.addListener(() {});

    results.request();
    await pumpEventQueue();

    // The first page had 2 songs to show; the next 3 pages topped it up.
    expect(results.songs.items, hasLength(SearchQueryResults.firstRows));
    expect(search.laterPages, <String, int>{'track': 3});
    expect(results.songs.isComplete, isFalse);
  });

  test('a kind whose pages are all skipped stops at the end', () async {
    final FakeSpotifySearch search = FakeSpotifySearch(
      tracks: <SpotifyTrack>[
        for (int i = 1; i <= 25; i++) fakeTrack('Mock $i'),
      ],
      skips: (Object? item) => item is SpotifyTrack,
    );
    final SearchQueryResults results = SearchCache(search).results('mock');
    results.songs.addListener(() {});

    results.request();
    await pumpEventQueue();

    expect(results.songs.items, isEmpty);
    expect(results.songs.isComplete, isTrue);
    expect(search.laterPages, <String, int>{'track': 2});
  });

  test(
    'topping up loads at most a few pages, then the list pages on',
    () async {
      // No song can be shown, out of many pages.
      final FakeSpotifySearch search = FakeSpotifySearch(
        tracks: <SpotifyTrack>[
          for (int i = 1; i <= 200; i++) fakeTrack('Mock $i'),
        ],
        skips: (Object? item) => item is SpotifyTrack,
      );
      final SearchQueryResults results = SearchCache(search).results('mock');
      results.songs.addListener(() {});

      results.request();
      await pumpEventQueue();

      expect(search.laterPages, <String, int>{
        'track': SearchQueryResults.topUpPages,
      });
      expect(results.songs.items, isEmpty);
      expect(results.songs.isComplete, isFalse);
      expect(results.songs.isLoading, isFalse);

      // Asking again, as the search screen does, sends no more requests.
      results.request();
      await pumpEventQueue();
      expect(search.laterPages, <String, int>{
        'track': SearchQueryResults.topUpPages,
      });

      // The kind's own list pages on as usual.
      results.songs.request(1);
      await pumpEventQueue();
      expect(results.songs.isComplete, isTrue);
      expect(search.laterPages, <String, int>{'track': 19});
    },
  );

  test('a failed search is asked again once the retry gap passed', () async {
    DateTime now = DateTime(2026);
    final FakeSpotifySearch search = FakeSpotifySearch(tracks: catalog.tracks)
      ..error = const SpotifyApiUnreachable('Could not reach Spotify.');
    final List<Object> errors = <Object>[];
    final SearchQueryResults results = SearchCache(
      search,
      onError: errors.add,
      clock: () => now,
    ).results('mock');

    results.request();
    await pumpEventQueue();
    expect(search.queries, hasLength(1));
    expect(results.songs.error, isA<SpotifyApiUnreachable>());
    expect(results.playlists.error, isA<SpotifyApiUnreachable>());

    // Too soon: ignored.
    results.request();
    await pumpEventQueue();
    expect(search.queries, hasLength(1));

    search.error = null;
    now = now.add(const Duration(seconds: 3));
    results.request();
    await pumpEventQueue();
    // One new request for all four.
    expect(search.queries, hasLength(2));
    expect(results.songs.items, hasLength(10));
    expect(results.songs.error, isNull);
    expect(errors, isNotEmpty);
  });

  test('queries are kept by their text, ignoring case and spaces', () {
    final SearchCache cache = SearchCache(catalog);
    final SearchQueryResults first = cache.results('Mock  Song');

    expect(cache.results(' mock song '), same(first));
    expect(first.query, 'Mock Song');
    expect(SearchCache.keyOf('  A  b '), 'a b');
  });

  test('only the most recent queries are kept', () {
    final SearchCache cache = SearchCache(catalog, capacity: 2);
    final SearchQueryResults ab = cache.results('ab');
    cache
      ..results('cd')
      // Using a query makes it the newest.
      ..results('ab')
      ..results('ef');

    expect(cache.queries, <String>['ab', 'ef']);
    expect(cache.results('ab'), same(ab));
    // Dropped results aren't cancelled: a screen may still show them.
    expect(ab.songs.isCancelled, isFalse);
  });

  test('clear forgets and cancels every search', () async {
    final SearchCache cache = SearchCache(catalog);
    final SearchQueryResults results = cache.results('mock')..request();

    cache.clear();
    await pumpEventQueue();

    expect(cache.queries, isEmpty);
    expect(results.songs.isCancelled, isTrue);
    expect(results.songs.items, isEmpty);
    expect(results.songs.error, isA<SpotifyNotLoggedIn>());
    expect(cache.results('mock'), isNot(same(results)));
  });
}
