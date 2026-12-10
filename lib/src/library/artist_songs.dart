import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// One song of an artist's All Songs, with the album it's played in.
class ArtistSong {
  const ArtistSong(this.album, this.track);

  /// The album or single the song is on.
  final SpotifyAlbum album;

  /// The song, with its position in [album].
  final SpotifyTrack track;
}

/// Every song of an artist's albums and singles as one list of pages:
/// album by album, newest first, each album's songs in track order.
///
/// Nothing loads ahead: each page is the next page of the current album's
/// songs, or the first page of the next album, whose list of albums loads
/// a page at a time too. A failed request is tried again by asking for the
/// same page again, and nothing is skipped.
abstract final class ArtistSongs {
  /// The first page of [artist]'s songs. Later pages load through
  /// [SpotifyPage.next].
  static Future<SpotifyPage<ArtistSong>> firstPage(
    SpotifyLibrary library,
    SpotifyArtist artist,
  ) => _Discography(library, artist).nextPage();

  /// Whether [a] came out after [b], comparing Spotify's release dates
  /// (`2004`, `2004-10` or `2004-10-04`) as text. A release without a date
  /// counts as the oldest.
  static bool isNewer(SpotifyAlbum a, SpotifyAlbum b) =>
      (a.releaseDate ?? '').compareTo(b.releaseDate ?? '') > 0;
}

/// Walks one artist's albums and singles, merged newest first.
class _Discography {
  _Discography(SpotifyLibrary library, SpotifyArtist artist)
    : _library = library,
      _albums = _Releases(() => library.artistAlbums(artist, .album)),
      _singles = _Releases(() => library.artistAlbums(artist, .single));

  final SpotifyLibrary _library;
  final _Releases _albums;
  final _Releases _singles;

  // The album whose songs are being listed, and its last page loaded.
  SpotifyAlbum? _album;
  SpotifyPage<SpotifyTrack>? _tracks;

  // How many songs are listed so far.
  int _count = 0;

  Future<SpotifyPage<ArtistSong>> nextPage() async {
    final SpotifyAlbum? album = _album;
    final SpotifyPage<SpotifyTrack>? tracks = _tracks;
    if (album != null && tracks != null && tracks.hasNext) {
      return _pageOf(album, await tracks.next());
    }
    final _Releases? from = await _newer();
    final SpotifyAlbum? next = from?.current;
    if (from == null || next == null) {
      return SpotifyPage<ArtistSong>(items: <ArtistSong>[], total: _count);
    }
    final SpotifyPage<SpotifyTrack> first = await _library.albumTracks(next);
    // Moves on only once the album's songs are in, so a failed request
    // asks for the same album again.
    from.advance();
    _album = next;
    return _pageOf(next, first);
  }

  SpotifyPage<ArtistSong> _pageOf(
    SpotifyAlbum album,
    SpotifyPage<SpotifyTrack> tracks,
  ) {
    _tracks = tracks;
    _count += tracks.items.length;
    final bool done =
        !tracks.hasNext && _albums.isExhausted && _singles.isExhausted;
    return SpotifyPage<ArtistSong>(
      items: <ArtistSong>[
        for (final SpotifyTrack track in tracks.items) ArtistSong(album, track),
      ],
      // Unknown until the last album: as many songs as listed so far.
      total: _count,
      next: done ? null : nextPage,
    );
  }

  /// The releases whose next album is the newer one, or null when both
  /// are done. On a tie, albums come before singles.
  Future<_Releases?> _newer() async {
    final SpotifyAlbum? album = await _albums.peek();
    final SpotifyAlbum? single = await _singles.peek();
    if (album == null) {
      return single == null ? null : _singles;
    }
    if (single != null && ArtistSongs.isNewer(single, album)) {
      return _singles;
    }
    return _albums;
  }
}

/// One group of an artist's releases, read one album at a time.
class _Releases {
  _Releases(this._loadFirst);

  final Future<SpotifyPage<SpotifyAlbum>> Function() _loadFirst;
  SpotifyPage<SpotifyAlbum>? _page;
  int _index = 0;

  /// The album [peek] found last, or null.
  SpotifyAlbum? get current {
    final SpotifyPage<SpotifyAlbum>? page = _page;
    return page != null && _index < page.items.length
        ? page.items[_index]
        : null;
  }

  /// Whether every album has been passed, as far as is known without a
  /// request.
  bool get isExhausted {
    final SpotifyPage<SpotifyAlbum>? page = _page;
    return page != null && _index >= page.items.length && !page.hasNext;
  }

  /// The next album, loading pages of albums as needed, or null when
  /// there are no more.
  Future<SpotifyAlbum?> peek() async {
    SpotifyPage<SpotifyAlbum> page = _page ??= await _loadFirst();
    while (_index >= page.items.length && page.hasNext) {
      page = await page.next();
      _page = page;
      _index = 0;
    }
    return current;
  }

  /// Moves past the [current] album.
  void advance() => _index++;
}
