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
    // Only an empty page ends a kind, whatever Spotify's total says.
    expect(results.albums.hasNext, isTrue);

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
    expect(second.hasNext, isTrue);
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

  test('goes on past a page Spotify calls the last, until an empty one', () async {
    // The shape Spotify sends for a query with a field filter: songs come
    // half a page at a time, each page counting only itself and linking no
    // next page, and a request that includes songs counts the other kinds
    // only up to the page.
    String ids(String kind, int from, int count) => <String>[
      for (int i = from; i < from + count; i++)
        '{"id": "$kind$i", "uri": "spotify:$kind:$kind$i", "name": "N$i",'
            ' "duration_ms": 1, "artists": [], "images": []}',
    ].join(',');
    String paging(String items, int count, int offset) =>
        '{"items": [$items], "limit": 10, "offset": $offset,'
        ' "total": $count, "next": null}';
    final SpotifySearch searcher = search(<String, http.Response Function()>{
      'search?q=artist%3Ax&type=track%2Calbum%2Cartist%2Cplaylist&market=from_token&limit=10':
          () => http.Response(
            '{"tracks": ${paging(ids('track', 0, 5), 5, 0)},'
            ' "albums": ${paging(ids('album', 0, 10), 10, 0)},'
            ' "artists": ${paging(ids('artist', 0, 10), 10, 0)},'
            ' "playlists": ${paging('', 0, 0)}}',
            200,
          ),
      'search?q=artist%3Ax&type=track&market=from_token&limit=10&offset=10':
          () => http.Response(
            '{"tracks": ${paging(ids('track', 10, 5), 5, 10)}}',
            200,
          ),
      'search?q=artist%3Ax&type=album&market=from_token&limit=10&offset=10':
          () => http.Response('{"albums": ${paging('', 0, 10)}}', 200),
    }, pageSize: 10);

    final SpotifySearchResults results = await searcher.search('artist:x');
    expect(results.tracks.items, hasLength(5));
    expect(results.tracks.hasNext, isTrue);
    expect(results.albums.hasNext, isTrue);
    expect(results.artists.hasNext, isTrue);
    // Field filters don't apply to playlists, so Spotify finds none.
    expect(results.playlists.items, isEmpty);
    expect(results.playlists.hasNext, isFalse);

    final SpotifyPage<SpotifyTrack> songs = await results.tracks.next();
    expect(requested.last.queryParameters['offset'], '10');
    expect(songs.items.map((SpotifyTrack t) => t.id), <String>[
      for (int i = 10; i < 15; i++) 'track$i',
    ]);
    expect(songs.hasNext, isTrue);

    final SpotifyPage<SpotifyAlbum> albums = await results.albums.next();
    expect(albums.items, isEmpty);
    expect(albums.hasNext, isFalse);
  });

  test('stops on an empty page', () async {
    const String empty = '{"items": [], "total": 0, "next": null}';
    final SpotifySearch searcher = search(<String, http.Response Function()>{
      'search?q=x&type=track%2Calbum%2Cartist%2Cplaylist&market=from_token&limit=2':
          () => http.Response(
            '{"tracks": $empty,'
            ' "albums": {"items": [], "total": 5, "next": "more"},'
            ' "artists": $empty, "playlists": $empty}',
            200,
          ),
    });

    final SpotifySearchResults results = await searcher.search('x');
    expect(results.tracks.hasNext, isFalse);
    expect(results.albums.hasNext, isFalse);
  });

  test('stops before the largest offset Spotify accepts', () async {
    // Spotify refuses a request whose offset plus limit passes 1000.
    String page(int count, int offset) =>
        '{"items": [${List<String>.filled(count, 'null').join(',')}],'
        ' "limit": 2, "offset": $offset, "total": 5000, "next": "more"}';
    const String empty = '{"items": [], "total": 0, "next": null}';
    final SpotifySearch searcher = search(<String, http.Response Function()>{
      'search?q=x&type=track%2Calbum%2Cartist%2Cplaylist&market=from_token&limit=2':
          () => http.Response(
            '{"tracks": ${page(996, 0)}, "albums": ${page(998, 0)},'
            ' "artists": $empty, "playlists": $empty}',
            200,
          ),
    });
    final SpotifySearchResults results = await searcher.search('x');
    // The next pages would ask for 996 to 998, and 998 to 1000.
    expect(results.tracks.hasNext, isTrue);
    expect(results.albums.hasNext, isTrue);

    final SpotifySearch past = search(<String, http.Response Function()>{
      'search?q=y&type=track%2Calbum%2Cartist%2Cplaylist&market=from_token&limit=2':
          () => http.Response(
            '{"tracks": ${page(999, 0)}, "albums": $empty,'
            ' "artists": $empty, "playlists": $empty}',
            200,
          ),
    });
    expect((await past.search('y')).tracks.hasNext, isFalse);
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
