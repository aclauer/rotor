import 'package:rotor/src/library/library_cache.dart';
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
/// It reads the same cached lists the album screens show: the artist's
/// albums, their singles, and each album's songs. So a page one of them
/// already loaded isn't asked for again, and what All Songs loads is there
/// when one of them opens.
///
/// Nothing loads ahead: each page is the next page of the current album's
/// songs, or the first page of the next album, whose list of albums loads
/// a page at a time too. A failed request is tried again by asking for the
/// same page again, and nothing is skipped, except an album Spotify can't
/// find.
abstract final class ArtistSongs {
  /// The first page of the songs of the [albums] and [singles] lists, both
  /// newest first. [tracks] gives an album's list of songs.
  static Future<SpotifyPage<ArtistSong>> firstPage({
    required CachedList<SpotifyAlbum> albums,
    required CachedList<SpotifyAlbum> singles,
    required CachedList<SpotifyTrack> Function(SpotifyAlbum album) tracks,
  }) => _Discography(albums, singles, tracks).nextPage();

  /// Whether [a] came out after [b], comparing Spotify's release dates
  /// (`2004`, `2004-10` or `2004-10-04`) as text. A release without a date
  /// counts as the oldest.
  static bool isNewer(SpotifyAlbum a, SpotifyAlbum b) =>
      (a.releaseDate ?? '').compareTo(b.releaseDate ?? '') > 0;
}

/// Walks one artist's albums and singles, merged newest first.
class _Discography {
  _Discography(
    CachedList<SpotifyAlbum> albums,
    CachedList<SpotifyAlbum> singles,
    this._tracksOf,
  ) : _albums = _Releases(albums),
      _singles = _Releases(singles);

  final _Releases _albums;
  final _Releases _singles;
  final CachedList<SpotifyTrack> Function(SpotifyAlbum album) _tracksOf;

  // The album whose songs are being listed, and how many of them are.
  SpotifyAlbum? _album;
  int _listed = 0;

  // How many songs are listed so far.
  int _count = 0;

  Future<SpotifyPage<ArtistSong>> nextPage() async {
    while (true) {
      final SpotifyAlbum? album = _album;
      if (album != null) {
        final CachedList<SpotifyTrack> tracks = _tracksOf(album);
        try {
          await tracks.loadAtLeast(_listed + 1);
        } on Object catch (error) {
          if (!CachedList.isPermanent(error)) {
            rethrow;
          }
          // Spotify can't find the album: go on with the next one.
          _album = null;
          continue;
        }
        if (tracks.items.length > _listed) {
          return _pageOf(album, tracks);
        }
        _album = null;
      }
      final _Releases? from = await _newer();
      final SpotifyAlbum? next = from?.current;
      if (from == null || next == null) {
        return SpotifyPage<ArtistSong>(items: <ArtistSong>[], total: _count);
      }
      from.advance();
      _album = next;
      _listed = 0;
    }
  }

  SpotifyPage<ArtistSong> _pageOf(
    SpotifyAlbum album,
    CachedList<SpotifyTrack> tracks,
  ) {
    final List<SpotifyTrack> songs = tracks.items.sublist(_listed);
    _listed += songs.length;
    _count += songs.length;
    final bool done =
        tracks.isComplete && _albums.isExhausted && _singles.isExhausted;
    return SpotifyPage<ArtistSong>(
      items: <ArtistSong>[
        for (final SpotifyTrack track in songs) ArtistSong(album, track),
      ],
      // Unknown until the last album: as many songs as listed so far.
      total: _count,
      next: done ? null : nextPage,
    );
  }

  /// The releases whose next album is the newer one, or null when both
  /// are done. On a tie, albums come before singles.
  Future<_Releases?> _newer() async {
    final [SpotifyAlbum? album, SpotifyAlbum? single] = await Future.wait(
      <Future<SpotifyAlbum?>>[_albums.peek(), _singles.peek()],
    );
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
  _Releases(this._list);

  final CachedList<SpotifyAlbum> _list;
  int _index = 0;

  /// The album [peek] found last, or null.
  SpotifyAlbum? get current =>
      _index < _list.items.length ? _list.items[_index] : null;

  /// Whether every album has been passed, as far as is known without a
  /// request.
  bool get isExhausted => _list.isComplete && _index >= _list.items.length;

  /// The next album, loading the list's next page if needed, or null when
  /// there are no more.
  Future<SpotifyAlbum?> peek() async {
    await _list.loadAtLeast(_index + 1);
    return current;
  }

  /// Moves past the [current] album.
  void advance() => _index++;
}
