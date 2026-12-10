import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import 'fakes.dart';

/// Hand-written responses with made-up data, in the shape Spotify sends.
http.Response _fixture(String name) => http.Response.bytes(
  File('test/spotify/fixtures/$name.json').readAsBytesSync(),
  200,
  headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
);

void main() {
  late List<Uri> requested;
  late FakeSpotifyAuth auth;

  /// Stats whose server answers each request URL (without the
  /// `https://api.spotify.com/v1/` prefix) from [routes].
  SpotifyWebStats stats(
    Map<String, http.Response Function()> routes, {
    int pageSize = 50,
  }) => SpotifyWebStats(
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

  test('the time ranges map to the Web API values and menu names', () {
    expect(
      SpotifyTimeRange.values.map((SpotifyTimeRange r) => r.apiValue),
      <String>['short_term', 'medium_term', 'long_term'],
    );
    expect(
      SpotifyTimeRange.values.map((SpotifyTimeRange r) => r.label),
      <String>['4 Weeks', '6 Months', '1 Year'],
    );
  });

  group('top tracks', () {
    test('loads ranked pages one at a time and keeps Spotify ranks', () async {
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/top/tracks?time_range=short_term&limit=2': () =>
            _fixture('top_tracks_page1'),
        'me/top/tracks?time_range=short_term&limit=2&offset=2': () =>
            _fixture('top_tracks_page2'),
      }, pageSize: 2);

      final SpotifyPage<SpotifyRanked<SpotifyTrack>> first = await api
          .topTracks(SpotifyTimeRange.shortTerm);
      expect(requested, hasLength(1));
      expect(requested.single.queryParameters['time_range'], 'short_term');
      expect(first.total, 4);
      expect(first.hasNext, isTrue);
      expect(first.items.map((SpotifyRanked<SpotifyTrack> r) => r.rank), <int>[
        1,
        2,
      ]);
      final SpotifyTrack top = first.items.first.item;
      expect(top.name, 'Fixture Anthem');
      expect(top.uri, 'spotify:track:top001');
      expect(top.artistNames, 'The Placeholders, Ñandú');
      expect(top.album?.name, 'Made-Up Hits');

      final SpotifyPage<SpotifyRanked<SpotifyTrack>> second = await first
          .next();
      expect(requested, hasLength(2));
      // The entry without an ID is skipped, but still counts for the rank.
      expect(second.skippedByReason, <SpotifySkipReason, int>{
        SpotifySkipReason.missingId: 1,
      });
      expect(second.items.single.rank, 4);
      expect(second.items.single.item.name, 'Fourth Place');
      expect(second.hasNext, isFalse);
    });

    test('asks for the medium and long term ranges', () async {
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/top/tracks?time_range=medium_term&limit=50': () =>
            _fixture('empty'),
        'me/top/tracks?time_range=long_term&limit=50': () => _fixture('empty'),
      });

      final SpotifyPage<SpotifyRanked<SpotifyTrack>> medium = await api
          .topTracks(SpotifyTimeRange.mediumTerm);
      final SpotifyPage<SpotifyRanked<SpotifyTrack>> long = await api.topTracks(
        SpotifyTimeRange.longTerm,
      );

      expect(medium.items, isEmpty);
      expect(long.hasNext, isFalse);
      expect(requested, hasLength(2));
    });

    test('stops paging when the next link loops back', () async {
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/top/tracks?time_range=short_term&limit=2': () => http.Response(
          '{"items": [{"id": "a", "uri": "spotify:track:a"}], "total": 9, '
          '"next": "https://api.spotify.com/v1/me/top/tracks?'
          'time_range=short_term&limit=2"}',
          200,
        ),
      }, pageSize: 2);

      final SpotifyPage<SpotifyRanked<SpotifyTrack>> page = await api.topTracks(
        SpotifyTimeRange.shortTerm,
      );
      expect(page.hasNext, isFalse);
    });

    test('takes ranks from Spotify\'s offset after a short page', () async {
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/top/tracks?time_range=medium_term&limit=3': () =>
            _fixture('top_tracks_short_page1'),
        'me/top/tracks?time_range=medium_term&limit=3&offset=3': () =>
            _fixture('top_tracks_short_page2'),
      }, pageSize: 3);

      final SpotifyPage<SpotifyRanked<SpotifyTrack>> first = await api
          .topTracks(SpotifyTimeRange.mediumTerm);
      expect(first.items.map((SpotifyRanked<SpotifyTrack> r) => r.rank), <int>[
        1,
        2,
      ]);
      // The first page held 2 of 3, but the second starts at offset 3.
      final SpotifyPage<SpotifyRanked<SpotifyTrack>> second = await first
          .next();
      expect(
        second.items.map(
          (SpotifyRanked<SpotifyTrack> r) => '${r.rank} ${r.item.name}',
        ),
        <String>['4 Fourth By Offset', '5 Fifth By Offset'],
      );
    });

    test('stops paging once the pages reach the total', () async {
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/top/tracks?time_range=short_term&limit=2': () => http.Response(
          '{"items": [{"id": "a", "uri": "spotify:track:a"}, '
          '{"id": "b", "uri": "spotify:track:b"}], "total": 2, "offset": 0, '
          '"next": "https://api.spotify.com/v1/me/top/tracks?'
          'time_range=short_term&limit=2&offset=2"}',
          200,
        ),
      }, pageSize: 2);

      final SpotifyPage<SpotifyRanked<SpotifyTrack>> page = await api.topTracks(
        SpotifyTimeRange.shortTerm,
      );
      expect(page.items, hasLength(2));
      expect(page.hasNext, isFalse);
    });

    test('stops paging at an empty page, even with a next link', () async {
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/top/tracks?time_range=short_term&limit=2': () => http.Response(
          '{"items": [], "total": 9, "offset": 0, '
          '"next": "https://api.spotify.com/v1/me/top/tracks?'
          'time_range=short_term&limit=2&offset=2"}',
          200,
        ),
      }, pageSize: 2);

      final SpotifyPage<SpotifyRanked<SpotifyTrack>> page = await api.topTracks(
        SpotifyTimeRange.shortTerm,
      );
      expect(page.items, isEmpty);
      expect(page.hasNext, isFalse);
    });

    test('a response without items is unexpected', () async {
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/top/tracks?time_range=short_term&limit=50': () =>
            http.Response('{"total": 3}', 200),
      });

      await expectLater(
        api.topTracks(SpotifyTimeRange.shortTerm),
        throwsA(isA<SpotifyUnexpectedResponse>()),
      );
    });
  });

  group('top artists', () {
    test('loads ranked artists with their images', () async {
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/top/artists?time_range=long_term&limit=50': () =>
            _fixture('top_artists'),
      });

      final SpotifyPage<SpotifyRanked<SpotifyArtist>> page = await api
          .topArtists(SpotifyTimeRange.longTerm);

      expect(
        page.items.map(
          (SpotifyRanked<SpotifyArtist> r) => '${r.rank} ${r.item.name}',
        ),
        <String>['1 The Placeholders', '2 Mock Orchestra'],
      );
      expect(page.items.first.item.images, hasLength(2));
      expect(page.hasNext, isFalse);
    });

    test('counts skipped artists by reason and keeps the ranks', () async {
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/top/artists?time_range=short_term&limit=50': () => http.Response(
          '{"items": [null, {"name": "No ID"}, '
          '{"id": "c", "uri": "spotify:artist:c", "name": "Third"}], '
          '"total": 3, "offset": 0, "next": null}',
          200,
        ),
      });

      final SpotifyPage<SpotifyRanked<SpotifyArtist>> page = await api
          .topArtists(SpotifyTimeRange.shortTerm);
      expect(page.skippedByReason, <SpotifySkipReason, int>{
        SpotifySkipReason.nullItem: 1,
        SpotifySkipReason.missingId: 1,
      });
      expect(page.items.single.rank, 3);
    });
  });

  group('recently played', () {
    test('loads the last 50 plays newest first in one request', () async {
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/player/recently-played?limit=50': () => _fixture('recently_played'),
      });

      final List<SpotifyPlay> plays = await api.recentlyPlayed();

      expect(requested, hasLength(1));
      // The null track and the play without a valid time are skipped.
      expect(plays.map((SpotifyPlay p) => p.track.name), <String>[
        'Second Favorite',
        'Fixture Anthem',
      ]);
      expect(plays.first.playedAt, DateTime.utc(2026, 11, 29, 10, 0, 0, 123));
      expect(plays.first.playedAt.isUtc, isTrue);
      expect(plays.last.track.artistNames, 'The Placeholders');
    });

    test('reads the context the song played from, if any', () async {
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/player/recently-played?limit=50': () => _fixture('recently_played'),
      });

      final List<SpotifyPlay> plays = await api.recentlyPlayed();

      expect(plays.first.contextUri, 'spotify:playlist:pl001');
      expect(plays.last.contextUri, isNull);
    });

    test('with a cursor, asks only for the plays after it', () async {
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/player/recently-played?limit=50&after=1795939200000': () =>
            _fixture('recently_played'),
      });

      await api.recentlyPlayed(
        after: DateTime.fromMillisecondsSinceEpoch(1795939200000, isUtc: true),
      );

      expect(requested.single.queryParameters, <String, String>{
        'limit': '50',
        'after': '1795939200000',
      });
    });

    test('a response without items is unexpected', () async {
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/player/recently-played?limit=50': () =>
            http.Response('{"cursors": null}', 200),
      });

      await expectLater(
        api.recentlyPlayed(),
        throwsA(isA<SpotifyUnexpectedResponse>()),
      );
    });
  });

  group('shares the Web API client', () {
    test('refreshes the token once after a 401', () async {
      int calls = 0;
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/player/recently-played?limit=50': () =>
            calls++ == 0 ? http.Response('', 401) : _fixture('recently_played'),
      });

      final List<SpotifyPlay> plays = await api.recentlyPlayed();

      expect(plays, hasLength(2));
      expect(auth.forceRefreshCalls, 1);
      expect(
        requested.map((Uri u) => u.path),
        everyElement('/v1/me/player/recently-played'),
      );
    });

    test('retries after a short 429, then gives up', () async {
      final SpotifyStats api = stats(<String, http.Response Function()>{
        'me/top/artists?time_range=short_term&limit=50': () => http.Response(
          '',
          429,
          headers: <String, String>{'retry-after': '1'},
        ),
      });

      await expectLater(
        api.topArtists(SpotifyTimeRange.shortTerm),
        throwsA(isA<SpotifyRateLimited>()),
      );
      // The first try and two retries.
      expect(requested, hasLength(3));
    });

    test('lets a lost login through', () async {
      auth.loggedIn = false;
      final SpotifyStats api = stats(<String, http.Response Function()>{});

      await expectLater(
        api.topTracks(SpotifyTimeRange.shortTerm),
        throwsA(isA<SpotifyNotLoggedIn>()),
      );
      expect(requested, isEmpty);
    });
  });
}
