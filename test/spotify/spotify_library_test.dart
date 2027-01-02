import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import 'fakes.dart';

/// Hand-written responses with made-up data, in the shape Spotify sends.
http.Response fixture(String name) => http.Response.bytes(
  File('test/spotify/fixtures/$name.json').readAsBytesSync(),
  200,
  headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
);

void main() {
  late List<Uri> requested;
  late FakeSpotifyAuth auth;

  /// A library whose server answers each request URL (without the
  /// `https://api.spotify.com/v1/` prefix) from [routes].
  SpotifyWebLibrary library(
    Map<String, http.Response Function()> routes, {
    int pageSize = 50,
  }) => SpotifyWebLibrary(
    SpotifyWebApi(
      auth: auth,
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

  setUp(() {
    requested = <Uri>[];
    auth = FakeSpotifyAuth(loggedIn: true);
  });

  group('saved tracks', () {
    test('loads one page at a time, skipping what cannot play', () async {
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        'me/tracks?market=from_token&limit=3': () =>
            fixture('saved_tracks_page1'),
        'me/tracks?offset=3&limit=3&market=from_token': () =>
            fixture('saved_tracks_page2'),
      }, pageSize: 3);

      final SpotifyPage<SpotifyTrack> first = await lib.savedTracks();
      expect(requested, hasLength(1));
      expect(first.total, 6);
      expect(first.skipped, 1);
      expect(first.skippedByReason, <SpotifySkipReason, int>{
        SpotifySkipReason.notPlayable: 1,
      });
      expect(first.items.map((SpotifyTrack t) => t.name), <String>[
        'Café Morning',
        'Second Song',
      ]);
      expect(first.hasNext, isTrue);

      final SpotifyTrack track = first.items.first;
      expect(track.id, 'trk001');
      expect(track.uri, 'spotify:track:trk001');
      expect(track.duration, const Duration(milliseconds: 201000));
      expect(track.artistNames, 'The Test Pattern, Ñandú');
      expect(track.album?.name, 'Fixture Sessions');
      expect(track.album?.releaseDate, '2021-05');
      expect(track.album?.totalTracks, 10);
      expect(track.discNumber, 2);
      expect(track.trackNumber, 4);
      expect(track.images, hasLength(3));
      expect(track.isEpisode, isFalse);
      expect(track.explicit, isTrue);
      expect(first.items[1].explicit, isFalse);
      // When each song was saved, in UTC.
      expect(track.addedAt, DateTime.utc(2026, 1, 2, 3, 4, 5));
      expect(track.atPosition(9).addedAt, track.addedAt);
      // Kept when the track gets its position in the list.
      expect(track.atPosition(7).trackNumber, 4);
      expect(track.atPosition(7).discNumber, 2);
      expect(first.items[1].trackNumber, isNull);
      // When each song was liked, kept with its position.
      expect(first.items.map((SpotifyTrack t) => t.addedAt), <DateTime>[
        DateTime.utc(2026, 1, 2, 3, 4, 5),
        DateTime.utc(2026),
      ]);
      expect(track.addedAt!.isUtc, isTrue);

      final SpotifyPage<SpotifyTrack> second = await first.next();
      expect(requested, hasLength(2));
      expect(second.items.single.name, 'Last Real Song');
      // Positions count the skipped entries, as Spotify does.
      expect(first.items.map((SpotifyTrack t) => t.position), <int>[0, 1]);
      expect(second.items.single.position, 3);
      expect(second.items.single.addedAt, DateTime.utc(2025, 12, 30));
      expect(second.items.single.images.single.width, isNull);
      expect(second.skipped, 2);
      expect(second.skippedByReason, <SpotifySkipReason, int>{
        SpotifySkipReason.nullItem: 1,
        SpotifySkipReason.localFile: 1,
      });
      expect(second.hasNext, isFalse);
      await expectLater(second.next(), throwsStateError);
    });

    test('andFollowing streams every page lazily', () async {
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        'me/tracks?market=from_token&limit=3': () =>
            fixture('saved_tracks_page1'),
        'me/tracks?offset=3&limit=3&market=from_token': () =>
            fixture('saved_tracks_page2'),
      }, pageSize: 3);
      final SpotifyPage<SpotifyTrack> first = await lib.savedTracks();
      final List<SpotifyPage<SpotifyTrack>> pages = await first
          .andFollowing()
          .toList();
      expect(pages, hasLength(2));
      expect(pages.expand((SpotifyPage<SpotifyTrack> p) => p.items).length, 3);
    });

    test('loads the page at an offset', () async {
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        'me/tracks?market=from_token&offset=3&limit=3': () =>
            fixture('saved_tracks_page2'),
      }, pageSize: 3);

      final SpotifyPage<SpotifyTrack> page = await lib.savedTracksFrom(3);

      expect(page.total, 6);
      expect(page.items, isNotEmpty);
      expect(page.items.first.position, greaterThanOrEqualTo(3));
    });

    test('loads one song, also one that can\'t play here', () async {
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        'tracks/t1': () => http.Response(
          jsonEncode(<String, Object?>{
            'type': 'track',
            'id': 't1',
            'uri': 'spotify:track:t1',
            'name': 'Song',
            'artists': <Object?>[
              <String, Object?>{
                'id': 'a1',
                'uri': 'spotify:artist:a1',
                'name': 'One',
              },
            ],
            'album': <String, Object?>{
              'id': 'b1',
              'uri': 'spotify:album:b1',
              'name': 'Album',
            },
          }),
          200,
        ),
      });

      final SpotifyTrack track = await lib.track('t1');

      expect(track.album?.uri, 'spotify:album:b1');
      expect(track.artists.single.uri, 'spotify:artist:a1');
    });

    test('an empty library has one empty page', () async {
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        'me/tracks?market=from_token&limit=50': () => fixture('empty'),
      });
      final SpotifyPage<SpotifyTrack> page = await lib.savedTracks();
      expect(page.items, isEmpty);
      expect(page.total, 0);
      expect(page.hasNext, isFalse);
    });

    test('stops when a page is empty but links to another', () async {
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        'me/tracks?market=from_token&limit=50': () => http.Response(
          jsonEncode(<String, Object?>{
            'total': 10,
            'items': <Object?>[],
            'next': 'https://api.spotify.com/v1/me/tracks?offset=50&limit=50',
          }),
          200,
        ),
      });
      expect((await lib.savedTracks()).hasNext, isFalse);
    });

    http.Response linkingTo(String next) => http.Response(
      jsonEncode(<String, Object?>{
        'total': 100,
        'items': <Object?>[null],
        'next': 'https://api.spotify.com/v1/$next',
      }),
      200,
    );

    test('stops at a link back to the same page', () async {
      const String self = 'me/tracks?market=from_token&limit=50';
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        self: () => linkingTo(self),
      });
      expect((await lib.savedTracks()).hasNext, isFalse);
    });

    test('stops when pages link in a cycle', () async {
      const String a = 'me/tracks?market=from_token&limit=50';
      const String b = 'me/tracks?offset=50&limit=50&market=from_token';
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        a: () => linkingTo(b),
        b: () => linkingTo(a),
      });
      final List<SpotifyPage<SpotifyTrack>> pages =
          await (await lib.savedTracks()).andFollowing().toList();
      expect(pages, hasLength(2));
      expect(requested, hasLength(2));
    });

    test('stops after more pages than the total allows', () async {
      int calls = 0;
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        'me/tracks?market=from_token&limit=50': () => http.Response(
          jsonEncode(<String, Object?>{
            'total': 3,
            'items': <Object?>[null],
            'next': 'https://api.spotify.com/v1/me/tracks?offset=${++calls}',
          }),
          200,
        ),
        for (int i = 1; i <= 10; i++)
          'me/tracks?offset=$i': () => http.Response(
            jsonEncode(<String, Object?>{
              'total': 3,
              'items': <Object?>[null],
              'next': 'https://api.spotify.com/v1/me/tracks?offset=${i + 1}',
            }),
            200,
          ),
      });
      final List<SpotifyPage<SpotifyTrack>> pages =
          await (await lib.savedTracks()).andFollowing().toList();
      expect(pages, hasLength(3));
    });

    test('next shares one request and can retry after a failure', () async {
      int secondPageCalls = 0;
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        'me/tracks?market=from_token&limit=3': () =>
            fixture('saved_tracks_page1'),
        'me/tracks?offset=3&limit=3&market=from_token': () =>
            // A server error that outlasts the API's one retry.
            ++secondPageCalls <= 2
            ? http.Response('', 500)
            : fixture('saved_tracks_page2'),
      }, pageSize: 3);
      final SpotifyPage<SpotifyTrack> first = await lib.savedTracks();
      final Future<SpotifyPage<SpotifyTrack>> a = first.next();
      final Future<SpotifyPage<SpotifyTrack>> b = first.next();
      expect(identical(a, b), isTrue);
      await expectLater(a, throwsA(isA<SpotifyApiFailed>()));
      expect(secondPageCalls, 2);

      final SpotifyPage<SpotifyTrack> second = await first.next();
      expect(second.items.single.name, 'Last Real Song');
      expect(await first.next(), same(second));
      expect(secondPageCalls, 3);
    });

    test('a next link off the API root is never followed', () async {
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        'me/tracks?market=from_token&limit=50': () => http.Response(
          jsonEncode(<String, Object?>{
            'total': 2,
            'items': <Object?>[null],
            'next': 'https://evil.example.test/steal',
          }),
          200,
        ),
      });
      final SpotifyPage<SpotifyTrack> page = await lib.savedTracks();
      await expectLater(page.next(), throwsA(isA<SpotifyUnexpectedResponse>()));
      expect(requested, hasLength(1));
    });

    test('a malformed paging object throws', () async {
      for (final Object body in <Object>[
        <String, Object>{'items': <Object>[]},
        <String, Object>{'total': 1, 'items': 'nope'},
      ]) {
        final SpotifyLibrary lib = library(<String, http.Response Function()>{
          'me/tracks?market=from_token&limit=50': () =>
              http.Response(jsonEncode(body), 200),
        });
        await expectLater(
          lib.savedTracks(),
          throwsA(isA<SpotifyUnexpectedResponse>()),
        );
      }
    });

    test('a 401 on a later page refreshes the token', () async {
      int secondPageCalls = 0;
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        'me/tracks?market=from_token&limit=3': () =>
            fixture('saved_tracks_page1'),
        'me/tracks?offset=3&limit=3&market=from_token': () =>
            ++secondPageCalls == 1
            ? http.Response('', 401)
            : fixture('saved_tracks_page2'),
      }, pageSize: 3);
      final SpotifyPage<SpotifyTrack> first = await lib.savedTracks();
      final SpotifyPage<SpotifyTrack> second = await first.next();
      expect(second.items, hasLength(1));
      expect(auth.forceRefreshCalls, 1);
    });

    test('a 429 is retried', () async {
      int calls = 0;
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        'me/tracks?market=from_token&limit=50': () => ++calls == 1
            ? http.Response(
                '',
                429,
                headers: <String, String>{'retry-after': '2'},
              )
            : fixture('empty'),
      });
      expect((await lib.savedTracks()).total, 0);
      expect(calls, 2);
    });
  });

  test('playlists read both the new and the old item count', () async {
    final SpotifyLibrary lib = library(<String, http.Response Function()>{
      'me/playlists?limit=50': () => fixture('playlists'),
    });
    final SpotifyPage<SpotifyPlaylist> page = await lib.playlists();
    expect(page.total, 3);
    expect(page.skippedByReason, <SpotifySkipReason, int>{
      SpotifySkipReason.nullItem: 1,
    });
    final [SpotifyPlaylist own, SpotifyPlaylist other] = page.items;
    expect(own.name, 'Road Trip Mix');
    expect(own.uri, 'spotify:playlist:pl001');
    expect(own.ownerId, 'testuser');
    expect(own.ownerName, 'Test User');
    expect(own.totalItems, 42);
    expect(own.images.single.url, 'https://i.example.test/pl001');
    expect(other.totalItems, 7);
    expect(other.ownerName, isNull);
    expect(other.images, isEmpty);
    expect(other.collaborative, isTrue);
  });

  test('playlist items include episodes and skip local files', () async {
    final SpotifyLibrary lib = library(<String, http.Response Function()>{
      'playlists/pl001/items?additional_types=track%2Cepisode&market=from_token&limit=50':
          () => fixture('playlist_items'),
    });
    final SpotifyPage<SpotifyTrack> page = await lib.playlistTracks('pl001');
    expect(page.items.map((SpotifyTrack t) => t.name), <String>[
      'Highway Fixture',
      'Episode 1: Testing',
      'Legacy Field',
    ]);
    expect(page.skippedByReason, <SpotifySkipReason, int>{
      SpotifySkipReason.localFile: 1,
    });
    // The local file still takes position 2.
    expect(page.items.map((SpotifyTrack t) => t.position), <int>[0, 1, 3]);
    final SpotifyTrack episode = page.items[1];
    expect(episode.isEpisode, isTrue);
    expect(episode.album, isNull);
    expect(episode.artistNames, 'The Fixture Hour');
    expect(episode.images.single.url, 'https://i.example.test/ep001');
    // Without the playback-position scope, Spotify sends no resume point.
    expect(episode.resumePoint, isNull);
    expect(page.items.last.album, isNull);
    expect(page.items.last.images, isEmpty);
  });

  group('403', () {
    const String pl002 =
        'playlists/pl002/items?additional_types=track%2Cepisode'
        '&market=from_token&limit=50';
    http.Response forbidden() =>
        http.Response('{"error":{"status":403,"message":"Forbidden"}}', 403);

    test('on playlist items means the playlist is not readable', () async {
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        pl002: forbidden,
      });
      await expectLater(
        lib.playlistTracks('pl002'),
        throwsA(isA<SpotifyPlaylistNotReadable>()),
      );
    });

    test('on a later page of playlist items too', () async {
      const String page2 =
          'playlists/pl002/items?offset=1&limit=1&market=from_token';
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        'playlists/pl002/items?additional_types=track%2Cepisode'
            '&market=from_token&limit=1': () => http.Response(
          jsonEncode(<String, Object?>{
            'total': 2,
            'items': <Object?>[null],
            'next': 'https://api.spotify.com/v1/$page2',
          }),
          200,
        ),
        page2: forbidden,
      }, pageSize: 1);
      final SpotifyPage<SpotifyTrack> first = await lib.playlistTracks('pl002');
      await expectLater(
        first.next(),
        throwsA(isA<SpotifyPlaylistNotReadable>()),
      );
    });

    test('elsewhere stays a generic Forbidden', () async {
      final SpotifyLibrary lib = library(<String, http.Response Function()>{
        'me/playlists?limit=50': forbidden,
      });
      await expectLater(
        lib.playlists(),
        throwsA(
          isA<SpotifyApiForbidden>().having(
            (SpotifyApiForbidden e) => e.message,
            'message',
            contains('may not be allowed'),
          ),
        ),
      );
    });
  });

  test('itemsReadableBy: owner or collaborative', () {
    SpotifyPlaylist playlist({String? owner, bool collaborative = false}) =>
        SpotifyPlaylist(
          id: 'p',
          uri: 'spotify:playlist:p',
          name: 'P',
          ownerId: owner,
          collaborative: collaborative,
        );
    expect(playlist(owner: 'me').itemsReadableBy('me'), isTrue);
    expect(playlist(owner: 'other').itemsReadableBy('me'), isFalse);
    expect(
      playlist(owner: 'other', collaborative: true).itemsReadableBy('me'),
      isTrue,
    );
    expect(playlist().itemsReadableBy('me'), isFalse);
  });

  test('saved albums and an album\'s tracks', () async {
    final SpotifyLibrary lib = library(<String, http.Response Function()>{
      'me/albums?market=from_token&limit=50': () => fixture('saved_albums'),
      'albums/alb020/tracks?market=from_token&limit=50': () =>
          fixture('album_tracks'),
    });
    final SpotifyPage<SpotifyAlbum> albums = await lib.savedAlbums();
    final SpotifyAlbum album = albums.items.single;
    expect(album.name, 'Unit Tests Vol. 2');
    expect(album.artists.single.name, 'Example Duo');
    expect(album.totalTracks, 2);
    expect(album.releaseDate, '2019');
    // When it was saved comes from the entry around the album.
    expect(album.addedAt, DateTime.utc(2026, 3));
    expect(album.addedAt!.isUtc, isTrue);

    final SpotifyPage<SpotifyTrack> tracks = await lib.albumTracks(album);
    expect(tracks.items.map((SpotifyTrack t) => t.name), <String>[
      'Opening Assertion',
      'Closing Teardown',
    ]);
    expect(tracks.items.first.album, same(album));
    expect(tracks.items.map((SpotifyTrack t) => t.position), <int>[0, 1]);
    expect(
      tracks.items.first.images.single.url,
      'https://i.example.test/alb020',
    );
  });

  test('saved albums keep the tracks Spotify sent with them', () async {
    final SpotifyLibrary lib = library(<String, http.Response Function()>{
      'me/albums?market=from_token&limit=50': () =>
          fixture('saved_albums_with_tracks'),
      'albums/alb040/tracks?offset=3&limit=3&market=from_token': () =>
          fixture('album_tracks_page2'),
      'albums/alb041/tracks?market=from_token&limit=50': () => fixture('empty'),
    });
    final SpotifyPage<SpotifyAlbum> albums = await lib.savedAlbums();
    expect(requested, hasLength(1));

    final SpotifyAlbum long = albums.items.first;
    expect(long, isA<SpotifySavedAlbum>());
    expect(long.name, 'Long Fixture');
    expect(long.totalTracks, 4);
    expect(long.addedAt, DateTime.utc(2026, 4));
    expect(long.images.single.url, 'https://i.example.test/alb040');
    final SpotifyPage<SpotifyTrack> first =
        (long as SpotifySavedAlbum).firstTracks;
    expect(first.items.map((SpotifyTrack t) => t.name), <String>[
      'First Embedded',
      'Third Embedded',
    ]);
    expect(first.items.map((SpotifyTrack t) => t.position), <int>[0, 2]);
    expect(first.skippedByReason, <SpotifySkipReason, int>{
      SpotifySkipReason.notPlayable: 1,
    });
    expect(first.total, 4);
    expect(first.items.first.album?.uri, 'spotify:album:alb040');
    expect(
      first.items.first.images.single.url,
      'https://i.example.test/alb040',
    );
    expect(requested, hasLength(1));

    // The next page asks for the market the link left out.
    expect(first.hasNext, isTrue);
    final SpotifyPage<SpotifyTrack> second = await first.next();
    expect(requested, hasLength(2));
    expect(second.items.single.name, 'Fourth Requested');
    expect(second.items.single.position, 3);
    expect(second.items.single.album?.id, 'alb040');
    expect(second.hasNext, isFalse);

    // An album sent without tracks loads them as any other album.
    final SpotifyAlbum single = albums.items.last;
    expect(single, isNot(isA<SpotifySavedAlbum>()));
    expect((await lib.albumTracks(single)).items, isEmpty);
    expect(requested, hasLength(3));
  });

  test('embedded tracks that may not say if they can play are '
      'requested instead', () async {
    // Spotify doesn't relink tracks in GET /me/albums for certain, so a
    // track without `is_playable` or `restrictions` can't be trusted.
    final SpotifyLibrary lib = library(<String, http.Response Function()>{
      'me/albums?market=from_token&limit=50': () =>
          fixture('saved_albums_not_relinked'),
      'albums/alb050/tracks?market=from_token&limit=50': () => fixture('empty'),
    });
    final SpotifyPage<SpotifyAlbum> albums = await lib.savedAlbums();
    final SpotifyAlbum album = albums.items.single;
    expect(album, isNot(isA<SpotifySavedAlbum>()));
    expect(album.name, 'Unrelinked Fixture');
    await lib.albumTracks(album);
    expect(requested.last.queryParameters['market'], 'from_token');
    expect(requested, hasLength(2));
  });

  test('saved albums with no tracks sent load them on request', () async {
    // The fixture's album sends an empty track list.
    final SpotifyLibrary lib = library(<String, http.Response Function()>{
      'me/albums?market=from_token&limit=50': () => fixture('saved_albums'),
    });
    final SpotifyPage<SpotifyAlbum> albums = await lib.savedAlbums();
    expect(albums.items.single, isNot(isA<SpotifySavedAlbum>()));
  });

  test('followed artists page by cursor', () async {
    final SpotifyLibrary lib = library(<String, http.Response Function()>{
      'me/following?type=artist&limit=1': () =>
          fixture('followed_artists_page1'),
      'me/following?type=artist&after=art030&limit=1': () =>
          fixture('followed_artists_page2'),
    }, pageSize: 1);
    final SpotifyPage<SpotifyArtist> first = await lib.followedArtists();
    expect(first.total, 2);
    expect(first.items.single.name, 'First Follow');
    expect(SpotifyImage.pick(first.items.single.images, size: 100)?.width, 160);
    final SpotifyPage<SpotifyArtist> second = await first.next();
    expect(second.items.single.name, 'Second Follow');
    expect(second.hasNext, isFalse);
  });

  test('saved shows', () async {
    final SpotifyLibrary lib = library(<String, http.Response Function()>{
      'me/shows?limit=50': () => fixture('saved_shows'),
    });
    final SpotifyShow show = (await lib.savedShows()).items.single;
    expect(show.name, 'The Fixture Hour');
    expect(show.uri, 'spotify:show:show001');
    expect(show.totalEpisodes, 120);
    expect(show.publisher, 'Fixture Media');
  });

  test('an artist\'s albums, at most 10 per page', () async {
    final SpotifyLibrary lib = library(<String, http.Response Function()>{
      'artists/art030/albums?include_groups=album'
          '&market=from_token&limit=10': () =>
          fixture('artist_albums'),
    });
    final SpotifyArtist artist = SpotifyArtist(
      id: 'art030',
      uri: 'spotify:artist:art030',
      name: 'First Follow',
    );
    final SpotifyPage<SpotifyAlbum> albums = await lib.artistAlbums(
      artist,
      SpotifyAlbumGroup.album,
    );
    expect(albums.items.map((SpotifyAlbum a) => a.name), <String>[
      'Mocked Long Player',
      'Stubbed Single',
    ]);
    expect(albums.items.first.releaseDate, '2021-04-02');
    expect(albums.hasNext, isFalse);
  });

  test('an artist\'s singles and the releases they appear on', () async {
    final SpotifyLibrary lib = library(<String, http.Response Function()>{
      'artists/art030/albums?include_groups=single'
          '&market=from_token&limit=10': () =>
          fixture('artist_albums'),
      'artists/art030/albums?include_groups=appears_on'
          '&market=from_token&limit=10': () =>
          fixture('empty'),
    });
    final SpotifyArtist artist = SpotifyArtist(
      id: 'art030',
      uri: 'spotify:artist:art030',
      name: 'First Follow',
    );
    expect(
      (await lib.artistAlbums(artist, SpotifyAlbumGroup.single)).items,
      hasLength(2),
    );
    expect(
      (await lib.artistAlbums(artist, SpotifyAlbumGroup.appearsOn)).items,
      isEmpty,
    );
  });

  test('a show\'s episodes carry the show', () async {
    final SpotifyLibrary lib = library(<String, http.Response Function()>{
      'shows/show001/episodes?market=from_token&limit=50': () =>
          fixture('show_episodes'),
    });
    final SpotifyShow show = SpotifyShow(
      id: 'show001',
      uri: 'spotify:show:show001',
      name: 'The Fixture Hour',
      images: <SpotifyImage>[
        const SpotifyImage(url: 'https://i.example.test/show001'),
      ],
    );
    final SpotifyPage<SpotifyTrack> episodes = await lib.showEpisodes(show);
    expect(episodes.items, hasLength(2));
    final SpotifyTrack first = episodes.items.first;
    expect(first.name, 'Episode 120: Flaky Tests');
    expect(first.isEpisode, isTrue);
    expect(first.artistNames, 'The Fixture Hour');
    expect(first.duration, const Duration(minutes: 45, seconds: 30));
    expect(first.images.single.url, 'https://i.example.test/ep101');
    expect(first.resumePoint?.fullyPlayed, isFalse);
    expect(
      first.resumePoint?.position,
      const Duration(minutes: 25, seconds: 30),
    );
    expect(
      first.resumePoint?.resumeAt,
      const Duration(minutes: 25, seconds: 30),
    );
    // Played to the end: it starts over.
    final SpotifyTrack played = episodes.items.last;
    expect(played.resumePoint?.fullyPlayed, isTrue);
    expect(played.resumePoint?.resumeAt, isNull);
    // An episode with no image of its own shows the show's.
    expect(played.images.single.url, 'https://i.example.test/show001');
    expect(episodes.skippedByReason, <SpotifySkipReason, int>{
      SpotifySkipReason.nullItem: 1,
      SpotifySkipReason.notPlayable: 1,
    });
  });

  test('models are immutable', () async {
    final SpotifyLibrary lib = library(<String, http.Response Function()>{
      'me/albums?market=from_token&limit=50': () => fixture('saved_albums'),
    });
    final SpotifyPage<SpotifyAlbum> page = await lib.savedAlbums();
    expect(page.items.clear, throwsUnsupportedError);
    expect(() => page.items.single.artists.clear(), throwsUnsupportedError);
    expect(() => page.items.single.images.clear(), throwsUnsupportedError);
  });

  test('skipReason names why a track is hidden', () {
    Map<String, Object?> track([Map<String, Object?> extra = const {}]) =>
        <String, Object?>{'id': 't', 'uri': 'spotify:track:t', ...extra};
    expect(SpotifyTrack.skipReason(null), SpotifySkipReason.nullItem);
    expect(
      SpotifyTrack.skipReason(track(<String, Object?>{'is_local': true})),
      SpotifySkipReason.localFile,
    );
    expect(
      SpotifyTrack.skipReason(track(<String, Object?>{'is_playable': false})),
      SpotifySkipReason.notPlayable,
    );
    expect(
      SpotifyTrack.skipReason(
        track(<String, Object?>{
          'restrictions': <String, String>{'reason': 'explicit'},
        }),
      ),
      SpotifySkipReason.restricted,
    );
    expect(
      SpotifyTrack.skipReason(<String, Object?>{'id': 't'}),
      SpotifySkipReason.missingId,
    );
    expect(
      SpotifyTrack.skipReason(track(<String, Object?>{'is_playable': true})),
      isNull,
    );
  });

  test('page skip counts add up across reasons', () async {
    final SpotifyLibrary lib = library(<String, http.Response Function()>{
      'me/tracks?market=from_token&limit=50': () => http.Response(
        jsonEncode(<String, Object?>{
          'total': 4,
          'items': <Object?>[
            null,
            <String, Object?>{'track': null},
            <String, Object?>{
              'track': <String, Object?>{
                'id': 't',
                'uri': 'spotify:track:t',
                'restrictions': <String, String>{'reason': 'market'},
              },
            },
            <String, Object?>{
              'track': <String, Object?>{'name': 'No ID'},
            },
          ],
          'next': null,
        }),
        200,
      ),
    });
    final SpotifyPage<SpotifyTrack> page = await lib.savedTracks();
    expect(page.items, isEmpty);
    expect(page.skipped, 4);
    expect(page.skippedByReason, <SpotifySkipReason, int>{
      SpotifySkipReason.nullItem: 2,
      SpotifySkipReason.restricted: 1,
      SpotifySkipReason.missingId: 1,
    });
  });

  group('SpotifyImage.pick', () {
    const SpotifyImage large = SpotifyImage(url: 'l', width: 640);
    const SpotifyImage medium = SpotifyImage(url: 'm', width: 300);
    const SpotifyImage small = SpotifyImage(url: 's', width: 64);
    const List<SpotifyImage> images = <SpotifyImage>[large, medium, small];

    test('picks the smallest image that is large enough', () {
      expect(SpotifyImage.pick(images, size: 64), same(small));
      expect(SpotifyImage.pick(images, size: 65), same(medium));
      expect(SpotifyImage.pick(images, size: 300), same(medium));
      expect(SpotifyImage.pick(images, size: 400), same(large));
    });

    test('falls back to the largest, or null', () {
      expect(SpotifyImage.pick(images, size: 1000), same(large));
      expect(SpotifyImage.pick(const <SpotifyImage>[], size: 10), isNull);
    });
  });

  group('the library', () {
    late List<http.Request> sent;

    /// A library whose server answers every request with [respond].
    SpotifyWebLibrary libraryAnswering(http.Response Function() respond) =>
        SpotifyWebLibrary(
          SpotifyWebApi(
            auth: auth,
            httpClient: MockClient((http.Request request) async {
              sent.add(request);
              return respond();
            }),
            delay: (_) async {},
          ),
        );

    setUp(() => sent = <http.Request>[]);

    const String track = 'spotify:track:t001';
    const String album = 'spotify:album:al001';

    test(
      'checks whether an item is saved with GET me/library/contains',
      () async {
        final SpotifyWebLibrary saved = libraryAnswering(
          () => http.Response('[true]', 200),
        );
        expect(await saved.isInLibrary(track), isTrue);
        final SpotifyWebLibrary notSaved = libraryAnswering(
          () => http.Response('[false]', 200),
        );
        expect(await notSaved.isInLibrary(album), isFalse);

        expect(sent.map((http.Request r) => r.method), <String>['GET', 'GET']);
        expect(
          sent.first.url.toString(),
          'https://api.spotify.com/v1/me/library/contains?uris=spotify%3Atrack%3At001',
        );
        expect(sent.last.url.queryParameters['uris'], album);
        expect(sent.first.headers['Authorization'], 'Bearer fake-access-token');
      },
    );

    test('an unexpected check response throws', () async {
      for (final String body in <String>[
        '{}',
        '[]',
        '[true, false]',
        '["x"]',
      ]) {
        final SpotifyWebLibrary lib = libraryAnswering(
          () => http.Response(body, 200),
        );
        await expectLater(
          lib.isInLibrary(track),
          throwsA(isA<SpotifyUnexpectedResponse>()),
          reason: body,
        );
      }
    });

    test('adds an item with PUT me/library', () async {
      final SpotifyWebLibrary lib = libraryAnswering(
        () => http.Response('', 200),
      );
      await lib.addToLibrary(album);

      final http.Request request = sent.single;
      expect(request.method, 'PUT');
      expect(
        request.url.toString(),
        'https://api.spotify.com/v1/me/library?uris=spotify%3Aalbum%3Aal001',
      );
      expect(request.body, isEmpty);
      expect(request.headers['Authorization'], 'Bearer fake-access-token');
    });

    test('removes an item with DELETE me/library', () async {
      final SpotifyWebLibrary lib = libraryAnswering(
        () => http.Response('', 200),
      );
      await lib.removeFromLibrary(track);

      final http.Request request = sent.single;
      expect(request.method, 'DELETE');
      expect(
        request.url.toString(),
        'https://api.spotify.com/v1/me/library?uris=spotify%3Atrack%3At001',
      );
    });

    test('any 2xx counts as done for a change', () async {
      final SpotifyWebLibrary lib = libraryAnswering(
        () => http.Response('', 204),
      );
      await lib.addToLibrary(track);
      await lib.removeFromLibrary(track);
      expect(sent, hasLength(2));
    });

    test(
      'a 403 about a missing scope means the login lacks the permission',
      () async {
        final SpotifyWebLibrary lib = libraryAnswering(
          () => http.Response(
            '{"error":{"status":403,"message":"Insufficient client scope"}}',
            403,
          ),
        );
        for (final Future<Object?> Function() call
            in <Future<Object?> Function()>[
              () => lib.isInLibrary(track),
              () => lib.addToLibrary(track),
              () => lib.removeFromLibrary(album),
            ]) {
          await expectLater(
            call(),
            throwsA(
              isA<SpotifyPermissionMissing>().having(
                (SpotifyPermissionMissing e) => e.message,
                'message',
                contains('log in again'),
              ),
            ),
          );
        }
      },
    );

    test('any other 403 stays a refusal, not a missing permission', () async {
      for (final String body in <String>[
        '{"error":{"status":403,"message":"Forbidden"}}',
        '{"error":{"status":403,"message":"Player command failed",'
            '"reason":"PREMIUM_REQUIRED"}}',
        '',
      ]) {
        final SpotifyWebLibrary lib = libraryAnswering(
          () => http.Response(body, 403),
        );
        await expectLater(
          lib.addToLibrary(track),
          throwsA(isA<SpotifyApiForbidden>()),
        );
      }
    });

    test('a 403 is a missing permission when the stored grant lacks the '
        'library scope, whatever Spotify says', () async {
      final SpotifyWebLibrary lib = libraryAnswering(
        () => http.Response(
          '{"error":{"status":403,"message":"Forbidden"}}',
          403,
        ),
      );
      auth.scopes = <String>{'user-library-read', 'user-top-read'};
      await expectLater(
        lib.addToLibrary(track),
        throwsA(isA<SpotifyPermissionMissing>()),
      );
      // Reading needs only the read scope, which was granted.
      await expectLater(
        lib.isInLibrary(track),
        throwsA(isA<SpotifyApiForbidden>()),
      );

      auth.scopes = <String>{'user-library-read', 'user-library-modify'};
      await expectLater(
        lib.addToLibrary(track),
        throwsA(isA<SpotifyApiForbidden>()),
      );
      auth.scopes = null;
    });

    test(
      'an artist takes the same requests, with the follow permissions',
      () async {
        const String artist = 'spotify:artist:ar001';
        final SpotifyWebLibrary lib = libraryAnswering(
          () => http.Response('[true]', 200),
        );
        expect(await lib.isInLibrary(artist), isTrue);
        await lib.addToLibrary(artist);
        await lib.removeFromLibrary(artist);
        expect(sent.map((http.Request r) => r.method), <String>[
          'GET',
          'PUT',
          'DELETE',
        ]);
        expect(
          sent.map((http.Request r) => r.url.queryParameters['uris']).toSet(),
          <String>{artist},
        );

        final SpotifyWebLibrary refused = libraryAnswering(
          () => http.Response(
            '{"error":{"status":403,"message":"Forbidden"}}',
            403,
          ),
        );
        // The library permission doesn't cover artists.
        auth.scopes = <String>{'user-library-modify', 'user-follow-read'};
        await expectLater(
          refused.addToLibrary(artist),
          throwsA(isA<SpotifyPermissionMissing>()),
        );
        await expectLater(
          refused.isInLibrary(artist),
          throwsA(isA<SpotifyApiForbidden>()),
        );
        auth.scopes = <String>{SpotifyLibrary.followModifyScope};
        await expectLater(
          refused.removeFromLibrary(artist),
          throwsA(isA<SpotifyApiForbidden>()),
        );
        auth.scopes = null;
      },
    );

    test('a 401 refreshes the token and retries the change', () async {
      int calls = 0;
      final SpotifyWebLibrary lib = libraryAnswering(
        () => ++calls == 1 ? http.Response('', 401) : http.Response('', 200),
      );
      await lib.addToLibrary(track);

      expect(sent.map((http.Request r) => r.method), <String>['PUT', 'PUT']);
      expect(sent.last.headers['Authorization'], 'Bearer fake-access-token-1');
    });

    test('other errors pass through', () async {
      final SpotifyWebLibrary lib = libraryAnswering(
        () => http.Response('', 500),
      );
      await expectLater(
        lib.addToLibrary(track),
        throwsA(isA<SpotifyApiFailed>()),
      );
    });
  });
}
