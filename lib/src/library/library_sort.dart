import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// The orders of the library lists the user can sort in Settings → Sorting.
///
/// Every comparison:
/// - ignores case;
/// - ignores a leading "The " in titles and names, as the iPod does;
/// - puts items without the value it sorts by, such as a release date,
///   last;
/// - breaks ties by title, then by artist (or publisher).
///
/// [LibrarySort.dateAdded] has no comparison: Spotify sends saved items
/// most recently saved first, so the lists keep Spotify's order and show
/// rows as pages load.
abstract final class LibrarySorting {
  /// How Songs compare in [sort] order, or null for Spotify's order.
  static int Function(SpotifyTrack a, SpotifyTrack b)? songs(
    LibrarySort sort,
  ) => switch (sort) {
    LibrarySort.title => compareSongTitles,
    LibrarySort.releaseDate => compareSongReleaseDates,
    LibrarySort.artist => compareSongArtists,
    LibrarySort.dateAdded || LibrarySort.publisher => null,
  };

  /// How Albums compare in [sort] order, or null for Spotify's order.
  static int Function(SpotifyAlbum a, SpotifyAlbum b)? albums(
    LibrarySort sort,
  ) => switch (sort) {
    LibrarySort.title => compareAlbumTitles,
    LibrarySort.releaseDate => compareAlbumReleaseDates,
    LibrarySort.artist => compareAlbumArtists,
    LibrarySort.dateAdded || LibrarySort.publisher => null,
  };

  /// How Podcasts compare in [sort] order, or null for Spotify's order.
  static int Function(SpotifyShow a, SpotifyShow b)? podcasts(
    LibrarySort sort,
  ) => switch (sort) {
    LibrarySort.title => comparePodcastTitles,
    LibrarySort.publisher => comparePodcastPublishers,
    LibrarySort.dateAdded ||
    LibrarySort.releaseDate ||
    LibrarySort.artist => null,
  };

  /// Songs by title, then artist.
  static int compareSongTitles(SpotifyTrack a, SpotifyTrack b) =>
      _songTieBreak(a, b);

  /// Songs by album release date, newest first.
  static int compareSongReleaseDates(SpotifyTrack a, SpotifyTrack b) => _then(
    _newestFirst(a.album?.releaseDate, b.album?.releaseDate),
    () => _songTieBreak(a, b),
  );

  /// Songs by their first artist, then album by album in album order: by
  /// album title, disc and track number. Songs without album or track
  /// numbers fall back to their title.
  static int compareSongArtists(SpotifyTrack a, SpotifyTrack b) => _then(
    _compareNames(_firstArtist(a.artists), _firstArtist(b.artists)),
    () => _then(
      _compareNames(a.album?.name, b.album?.name),
      () => _then(
        // Albums can share a title: keep each one's songs together.
        _compareMissingLast(a.album?.id, b.album?.id, _compareRaw),
        () => _then(
          _compareMissingLast(a.discNumber, b.discNumber, _compareInts),
          () => _then(
            _compareMissingLast(a.trackNumber, b.trackNumber, _compareInts),
            () => _songTieBreak(a, b),
          ),
        ),
      ),
    ),
  );

  /// Albums by title, then artist.
  static int compareAlbumTitles(SpotifyAlbum a, SpotifyAlbum b) =>
      _albumTieBreak(a, b);

  /// Albums by release date, newest first.
  static int compareAlbumReleaseDates(SpotifyAlbum a, SpotifyAlbum b) => _then(
    _newestFirst(a.releaseDate, b.releaseDate),
    () => _albumTieBreak(a, b),
  );

  /// Albums by their first artist, then each artist's albums by release
  /// date, oldest first.
  static int compareAlbumArtists(SpotifyAlbum a, SpotifyAlbum b) => _then(
    _compareNames(_firstArtist(a.artists), _firstArtist(b.artists)),
    () => _then(
      _compareMissingLast(a.releaseDate, b.releaseDate, _compareRaw),
      () => _albumTieBreak(a, b),
    ),
  );

  /// Podcasts by title, then publisher.
  static int comparePodcastTitles(SpotifyShow a, SpotifyShow b) => _then(
    _compareNames(a.name, b.name),
    () => _compareNames(a.publisher, b.publisher),
  );

  /// Podcasts by publisher, then title.
  static int comparePodcastPublishers(SpotifyShow a, SpotifyShow b) => _then(
    _compareNames(a.publisher, b.publisher),
    () => _compareNames(a.name, b.name),
  );

  /// [name] as it sorts: lowercase, without a leading "the ".
  static String sortKey(String name) {
    final String lower = name.trim().toLowerCase();
    const String article = 'the ';
    if (lower.startsWith(article) && lower.length > article.length) {
      return lower.substring(article.length).trimLeft();
    }
    return lower;
  }

  static int _songTieBreak(SpotifyTrack a, SpotifyTrack b) => _then(
    _compareNames(a.name, b.name),
    () => _compareNames(a.artistNames, b.artistNames),
  );

  static int _albumTieBreak(SpotifyAlbum a, SpotifyAlbum b) => _then(
    _compareNames(a.name, b.name),
    () => _compareNames(_artistNames(a), _artistNames(b)),
  );

  static String? _firstArtist(List<SpotifyArtist> artists) =>
      artists.isEmpty ? null : artists.first.name;

  static String _artistNames(SpotifyAlbum album) =>
      album.artists.map((SpotifyArtist artist) => artist.name).join(', ');

  static int _then(int first, int Function() next) =>
      first != 0 ? first : next();

  /// Names by [sortKey], missing or empty ones last.
  static int _compareNames(String? a, String? b) => _compareMissingLast(
    a == null || a.trim().isEmpty ? null : sortKey(a),
    b == null || b.trim().isEmpty ? null : sortKey(b),
    _compareRaw,
  );

  /// Spotify release dates (`2004`, `2004-10` or `2004-10-04`), newest
  /// first, missing ones last. A date sorts as the start of its year or
  /// month.
  static int _newestFirst(String? a, String? b) =>
      _compareMissingLast(a, b, (String a, String b) => _compareRaw(b, a));

  static int _compareMissingLast<T extends Object>(
    T? a,
    T? b,
    int Function(T a, T b) compare,
  ) {
    if (a == null || b == null) {
      return a == null ? (b == null ? 0 : 1) : -1;
    }
    return compare(a, b);
  }

  static int _compareRaw(String a, String b) => a.compareTo(b);

  static int _compareInts(int a, int b) => a.compareTo(b);
}
