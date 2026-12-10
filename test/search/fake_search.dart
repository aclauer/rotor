import 'dart:async';

import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_search.dart';

/// A [SpotifySearch] over a small catalog in memory. A query matches the
/// items whose name contains it, ignoring case. Results come in pages of
/// [pageSize], like Spotify's 10.
class FakeSpotifySearch implements SpotifySearch {
  FakeSpotifySearch({
    this.tracks = const <SpotifyTrack>[],
    this.albums = const <SpotifyAlbum>[],
    this.artists = const <SpotifyArtist>[],
    this.playlists = const <SpotifyPlaylist>[],
    this.pageSize = 10,
    this.skips,
  });

  final List<SpotifyTrack> tracks;
  final List<SpotifyAlbum> albums;
  final List<SpotifyArtist> artists;
  final List<SpotifyPlaylist> playlists;
  final int pageSize;

  /// Whether a match is left out of its page, as Rotor skips entries it
  /// can't show, such as unplayable songs. A skipped match still takes its
  /// place on the page and in the total.
  final bool Function(Object? item)? skips;

  /// Thrown by the next searches while set.
  Exception? error;

  /// When set, every search and page waits for it to complete.
  Completer<void>? gate;

  /// When set, every page after a search's first waits for it to complete.
  Completer<void>? laterGate;

  /// Every query searched for, in order, including failed ones.
  final List<String> queries = <String>[];

  /// How many later pages were loaded, by kind: `track`, `album`, `artist`
  /// or `playlist`.
  final Map<String, int> laterPages = <String, int>{};

  @override
  Future<SpotifySearchResults> search(String query) async {
    queries.add(query);
    await gate?.future;
    final Exception? error = this.error;
    if (error != null) {
      throw error;
    }
    final String q = query.toLowerCase();
    return SpotifySearchResults(
      tracks: _page('track', _match(tracks, (SpotifyTrack t) => t.name, q)),
      albums: _page('album', _match(albums, (SpotifyAlbum a) => a.name, q)),
      artists: _page('artist', _match(artists, (SpotifyArtist a) => a.name, q)),
      playlists: _page(
        'playlist',
        _match(playlists, (SpotifyPlaylist p) => p.name, q),
      ),
    );
  }

  static List<T> _match<T>(List<T> all, String Function(T) name, String q) =>
      all.where((T item) => name(item).toLowerCase().contains(q)).toList();

  SpotifyPage<T> _page<T>(String kind, List<T> all, [int from = 0]) {
    final int end = from + pageSize < all.length ? from + pageSize : all.length;
    return SpotifyPage<T>(
      items: <T>[
        for (final T item in all.sublist(from, end))
          if (!(skips?.call(item) ?? false)) item,
      ],
      total: all.length,
      next: end < all.length
          ? () async {
              await gate?.future;
              await laterGate?.future;
              final Exception? error = this.error;
              if (error != null) {
                throw error;
              }
              laterPages[kind] = (laterPages[kind] ?? 0) + 1;
              return _page(kind, all, end);
            }
          : null,
    );
  }
}
