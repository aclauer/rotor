import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_search.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import 'fakes.dart';
import 'spotify_library_test.dart' show fixture;

void main() {
  late List<Uri> requested;

  SpotifyWebSearch search(
    Map<String, http.Response Function()> routes, {
    int pageSize = 2,
  }) => SpotifyWebSearch(
    SpotifyWebApi(
      auth: FakeSpotifyAuth(loggedIn: true),
      httpClient: MockClient((http.Request request) async {
        requested.add(request.url);
        final String key = request.url.toString().replaceFirst(
          'https://api.spotify.com/v1/',
          '',
        );
        final http.Response Function()? respond = routes[key];
        if (respond == null) {
          fail('Unexpected request: $key');
        }
        return respond();
      }),
      delay: (_) async {},
    ),
    pageSize: pageSize,
  );

  setUp(() => requested = <Uri>[]);

  test('asks for every kind at once, with the market and the page size', () async {
    final SpotifySearchResults
    results = await search(<String, http.Response Function()>{
      'search?q=mock+song&type=track%2Calbum%2Cartist%2Cplaylist&market=from_token&limit=2':
          () => fixture('search'),
    }).search('mock song');

    expect(requested, hasLength(1));
    expect(
      requested.single.queryParameters['type'],
      'track,album,artist,playlist',
    );
    expect(requested.single.queryParameters['q'], 'mock song');

    expect(results.tracks.items.map((SpotifyTrack t) => t.name), <String>[
      'Mock Song',
    ]);
    expect(results.tracks.skippedByReason, <SpotifySkipReason, int>{
      SpotifySkipReason.notPlayable: 1,
    });
    expect(results.tracks.total, 3);
    expect(results.tracks.hasNext, isTrue);

    expect(results.albums.items.single.name, 'Mock Album');
    expect(results.albums.items.single.artists.single.name, 'The Mockers');
    expect(results.albums.hasNext, isFalse);

    expect(results.artists.items, isEmpty);
    expect(results.artists.hasNext, isFalse);

    // Spotify sends null entries in playlist results.
    expect(results.playlists.items.single.name, 'Mock Mix');
    expect(results.playlists.items.single.totalItems, 20);
    expect(results.playlists.skippedByReason, <SpotifySkipReason, int>{
      SpotifySkipReason.nullItem: 1,
    });
  });

  test('loads the next page of one kind by offset', () async {
    final SpotifySearch searcher = search(<String, http.Response Function()>{
      'search?q=mock&type=track%2Calbum%2Cartist%2Cplaylist&market=from_token&limit=2':
          () => fixture('search'),
      'search?q=mock&type=track&market=from_token&limit=2&offset=2': () =>
          fixture('search_tracks_page2'),
    });

    final SpotifySearchResults results = await searcher.search('mock');
    final SpotifyPage<SpotifyTrack> second = await results.tracks.next();

    expect(requested, hasLength(2));
    // The offset counts the skipped entry too.
    expect(requested.last.queryParameters['offset'], '2');
    expect(second.items.single.name, 'Last Mock');
    expect(second.hasNext, isFalse);
  });

  test('a page of skipped entries goes on while Spotify counts more', () async {
    const String empty = '{"items": [], "total": 0, "next": null}';
    const String unplayable =
        '{"id": "x", "uri": "spotify:track:x", "name": "X",'
        ' "duration_ms": 1, "is_playable": false, "artists": []}';
    final SpotifySearch searcher = search(<String, http.Response Function()>{
      'search?q=x&type=track%2Calbum%2Cartist%2Cplaylist&market=from_token&limit=2':
          () => http.Response(
            // No next link, but a total past this page; and one entry
            // short of the limit.
            '{"tracks": {"items": [$unplayable], "limit": 2, "offset": 0,'
            ' "total": 9, "next": null},'
            ' "albums": $empty, "artists": $empty, "playlists": $empty}',
            200,
          ),
      'search?q=x&type=track&market=from_token&limit=2&offset=2': () =>
          http.Response(
            '{"tracks": {"items": [$unplayable, $unplayable], "limit": 2,'
            ' "offset": 2, "total": 9,'
            ' "next": "https://api.spotify.com/v1/search?offset=4&limit=2"}}',
            200,
          ),
    });

    final SpotifySearchResults results = await searcher.search('x');
    expect(results.tracks.items, isEmpty);
    expect(results.tracks.hasNext, isTrue);

    // Spotify's offsets move by the limit, even past a short page.
    final SpotifyPage<SpotifyTrack> second = await results.tracks.next();
    expect(requested.last.queryParameters['offset'], '2');
    expect(second.items, isEmpty);
    expect(second.hasNext, isTrue);
  });

  test('stops on an empty page or at the total', () async {
    const String empty = '{"items": [], "total": 0, "next": null}';
    final SpotifySearch searcher = search(<String, http.Response Function()>{
      'search?q=x&type=track%2Calbum%2Cartist%2Cplaylist&market=from_token&limit=2':
          () => http.Response(
            '{"tracks": {"items": [null, null], "limit": 2, "total": 2,'
            ' "next": null},'
            ' "albums": {"items": [], "total": 5, "next": "more"},'
            ' "artists": $empty, "playlists": $empty}',
            200,
          ),
    });

    final SpotifySearchResults results = await searcher.search('x');
    expect(results.tracks.hasNext, isFalse);
    expect(results.albums.hasNext, isFalse);
  });

  test('stops at the largest offset Spotify accepts', () async {
    final String nulls = List<String>.filled(1001, 'null').join(',');
    const String empty = '{"items": [], "total": 0, "next": null}';
    final SpotifySearch searcher = search(<String, http.Response Function()>{
      'search?q=x&type=track%2Calbum%2Cartist%2Cplaylist&market=from_token&limit=2':
          () => http.Response(
            '{"tracks": {"items": [$nulls], "total": 5000, "next": "more"},'
            ' "albums": $empty, "artists": $empty, "playlists": $empty}',
            200,
          ),
    });
    final SpotifySearchResults results = await searcher.search('x');
    expect(results.tracks.hasNext, isFalse);
  });

  test('fails on a response without a kind it asked for', () async {
    final SpotifySearch searcher = search(<String, http.Response Function()>{
      'search?q=x&type=track%2Calbum%2Cartist%2Cplaylist&market=from_token&limit=2':
          () => http.Response('{"tracks": {"items": [], "total": 0}}', 200),
    });
    await expectLater(
      searcher.search('x'),
      throwsA(isA<SpotifyUnexpectedResponse>()),
    );
  });

  test('passes Spotify errors on', () async {
    final SpotifySearch searcher = search(<String, http.Response Function()>{
      'search?q=x&type=track%2Calbum%2Cartist%2Cplaylist&market=from_token&limit=2':
          () => http.Response('', 500),
    });
    await expectLater(searcher.search('x'), throwsA(isA<SpotifyApiFailed>()));
  });
}
