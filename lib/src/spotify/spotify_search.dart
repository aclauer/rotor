import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

/// The first page of each kind of result for one search.
class SpotifySearchResults {
  const SpotifySearchResults({
    required this.tracks,
    required this.albums,
    required this.artists,
    required this.playlists,
  });

  final SpotifyPage<SpotifyTrack> tracks;
  final SpotifyPage<SpotifyAlbum> albums;
  final SpotifyPage<SpotifyArtist> artists;
  final SpotifyPage<SpotifyPlaylist> playlists;
}

/// Searches the Spotify catalog for songs, albums, artists and playlists.
///
/// The real implementation is [SpotifyWebSearch]; tests use a fake. Throws
/// `SpotifyApiException`s and `SpotifyAuthException`s.
abstract interface class SpotifySearch {
  /// The first page of each kind of result for [query]. Later pages of a
  /// kind load through its [SpotifyPage.next].
  Future<SpotifySearchResults> search(String query);
}

/// [SpotifySearch] backed by `GET /search`.
///
/// The first request asks for all four kinds at once. Each kind's later
/// pages ask for that kind only, by offset.
class SpotifyWebSearch implements SpotifySearch {
  const SpotifyWebSearch(this.api, {this.pageSize = maxPageSize});

  /// The largest page Spotify returns for a search (since 2026).
  static const int maxPageSize = 10;

  /// The largest offset plus limit Spotify accepts for a search.
  static const int maxOffset = 1000;

  final SpotifyWebApi api;

  /// Results per kind per request, at most [maxPageSize].
  final int pageSize;

  static const String _track = 'track';
  static const String _album = 'album';
  static const String _artist = 'artist';
  static const String _playlist = 'playlist';

  @override
  Future<SpotifySearchResults> search(String query) async {
    final Map<String, Object?> body = await _get(
      query,
      '$_track,$_album,$_artist,$_playlist',
      0,
    );
    return SpotifySearchResults(
      tracks: _page(query, _track, body, 0, SpotifyTrack.tryParse),
      albums: _page(query, _album, body, 0, SpotifyAlbum.tryParse),
      artists: _page(query, _artist, body, 0, SpotifyArtist.tryParse),
      playlists: _page(query, _playlist, body, 0, SpotifyPlaylist.tryParse),
    );
  }

  Future<Map<String, Object?>> _get(String query, String types, int offset) =>
      api.getJson(
        api.endpoint('search', <String, String>{
          'q': query,
          'type': types,
          // The user's country. Spotify only says which tracks can't play
          // (`is_playable`), and swaps in playable copies, when a market is
          // given, as for the library's track lists.
          'market': 'from_token',
          'limit': '$pageSize',
          if (offset > 0) 'offset': '$offset',
        }),
      );

  /// The page of [type] results in [body], which was asked for from
  /// [offset]. Its next page is asked for by offset, for [type] only,
  /// rather than from Spotify's `next` link.
  SpotifyPage<T> _page<T>(
    String query,
    String type,
    Map<String, Object?> body,
    int offset,
    T? Function(Object? json) parse,
  ) {
    final Object? paging = body['${type}s'];
    if (paging is! Map<String, Object?>) {
      throw const SpotifyUnexpectedResponse();
    }
    final Object? entries = paging['items'];
    final Object? total = paging['total'];
    if (entries is! List<Object?> || total is! int) {
      throw const SpotifyUnexpectedResponse();
    }
    final List<T> items = <T>[];
    final Map<SpotifySkipReason, int> skipped = <SpotifySkipReason, int>{};
    for (final Object? entry in entries) {
      final T? item = parse(entry);
      if (item == null) {
        final SpotifySkipReason reason = entry == null
            ? SpotifySkipReason.nullItem
            : type == _track
            ? SpotifyTrack.skipReason(entry) ?? SpotifySkipReason.missingId
            : SpotifySkipReason.missingId;
        skipped[reason] = (skipped[reason] ?? 0) + 1;
      } else {
        items.add(item);
      }
    }
    final int nextOffset = _nextOffset(paging, offset, entries.length);
    // Spotify's `next` and `total` can end a kind too early: for some
    // queries, such as ones with field filters, a page says it's the last
    // while later offsets still have results. So a kind ends only on an
    // empty page, or where the next page would pass the largest offset
    // Spotify accepts. Entries Rotor skips still count, so a page whose
    // entries were all skipped isn't the end.
    final bool hasNext =
        entries.isNotEmpty && nextOffset + pageSize <= maxOffset;
    return SpotifyPage<T>(
      items: items,
      total: total,
      skippedByReason: skipped,
      next: hasNext
          ? () async => _page(
              query,
              type,
              await _get(query, type, nextOffset),
              nextOffset,
              parse,
            )
          : null,
    );
  }

  /// The offset of the page after the one in [paging], which was asked for
  /// from [offset] and has [count] entries. Spotify pages by its own
  /// offsets, which a page with fewer entries than its limit still moves
  /// past, so it's the offset in Spotify's `next` link, else the page's
  /// limit past [offset], and never less than the entries it sent.
  int _nextOffset(Map<String, Object?> paging, int offset, int count) {
    final Object? next = paging['next'];
    final int? linked = next is String
        ? int.tryParse(Uri.tryParse(next)?.queryParameters['offset'] ?? '')
        : null;
    final Object? limit = paging['limit'];
    final int past = offset + count;
    final int candidate =
        linked ??
        (limit is int && offset + limit > past ? offset + limit : past);
    return candidate > past ? candidate : past;
  }
}
