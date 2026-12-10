import 'dart:async';

import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';

/// A [SpotifyStats] in memory. Top lists are split into pages of
/// [pageSize] items, ranked from 1.
class FakeSpotifyStats implements SpotifyStats {
  FakeSpotifyStats({
    this.tracks = const <SpotifyTimeRange, List<SpotifyTrack>>{},
    this.artists = const <SpotifyTimeRange, List<SpotifyArtist>>{},
    this.plays = const <SpotifyPlay>[],
    this.pageSize = 50,
  });

  final Map<SpotifyTimeRange, List<SpotifyTrack>> tracks;
  final Map<SpotifyTimeRange, List<SpotifyArtist>> artists;

  /// The plays [recentlyPlayed] returns, newest first. Tests may replace
  /// them, as new songs play.
  List<SpotifyPlay> plays;
  final int pageSize;

  /// Thrown by every load while set.
  Exception? error;

  /// When set, every load waits for it to complete.
  Completer<void>? gate;

  /// Each load, such as `topTracks short_term 0`: the method, the range and
  /// the offset.
  final List<String> loads = <String>[];

  Future<SpotifyPage<SpotifyRanked<T>>> _page<T>(
    String name,
    List<T> all,
    int from,
  ) async {
    loads.add('$name $from');
    await gate?.future;
    final Exception? error = this.error;
    if (error != null) {
      throw error;
    }
    final int end = from + pageSize < all.length ? from + pageSize : all.length;
    return SpotifyPage<SpotifyRanked<T>>(
      items: <SpotifyRanked<T>>[
        for (int i = from; i < end; i++) SpotifyRanked<T>(i + 1, all[i]),
      ],
      total: all.length,
      next: end < all.length ? () => _page(name, all, end) : null,
    );
  }

  @override
  Future<SpotifyPage<SpotifyRanked<SpotifyTrack>>> topTracks(
    SpotifyTimeRange range,
  ) => _page(
    'topTracks ${range.apiValue}',
    tracks[range] ?? <SpotifyTrack>[],
    0,
  );

  @override
  Future<SpotifyPage<SpotifyRanked<SpotifyArtist>>> topArtists(
    SpotifyTimeRange range,
  ) => _page(
    'topArtists ${range.apiValue}',
    artists[range] ?? <SpotifyArtist>[],
    0,
  );

  @override
  Future<List<SpotifyPlay>> recentlyPlayed({DateTime? after}) async {
    loads.add(
      after == null
          ? 'recentlyPlayed'
          : 'recentlyPlayed after ${after.millisecondsSinceEpoch}',
    );
    await gate?.future;
    final Exception? error = this.error;
    if (error != null) {
      throw error;
    }
    // Like Spotify: newest first, only the plays after the cursor.
    return <SpotifyPlay>[
      for (final SpotifyPlay play in plays)
        if (after == null || play.playedAt.isAfter(after)) play,
    ];
  }
}

/// A made-up artist for widget tests.
SpotifyArtist fakeArtist(String name) =>
    SpotifyArtist(id: name, uri: 'spotify:artist:$name', name: name);
