import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// The orders of the library lists the user can sort in Settings → Sorting.
///
/// Every comparison:
/// - ignores case and accents ("É" sorts as "e");
/// - ignores a leading article ("The ", "A " or "An ") in titles and
///   names, as the iPod does;
/// - puts names that don't start with a letter, and missing names, last,
///   after Z, where their letter is "#", as the iPod does;
/// - puts items without another value it sorts by, such as a release
///   date, last;
/// - breaks ties by title, then by artist (or publisher).
///
/// [LibrarySort.dateAdded] has no comparison: Spotify sends saved items
/// most recently saved first, so the lists keep Spotify's order and show
/// rows as pages load.
abstract final class LibrarySorting {
  /// How Songs sort in [sort] order, or null for Spotify's order.
  static LibraryOrder<SpotifyTrack>? songs(LibrarySort sort) => switch (sort) {
    LibrarySort.title => songTitles,
    LibrarySort.releaseDate => songReleaseDates,
    LibrarySort.artist => songArtists,
    LibrarySort.dateAdded || LibrarySort.publisher => null,
  };

  /// How Albums sort in [sort] order, or null for Spotify's order.
  static LibraryOrder<SpotifyAlbum>? albums(LibrarySort sort) => switch (sort) {
    LibrarySort.title => albumTitles,
    LibrarySort.releaseDate => albumReleaseDates,
    LibrarySort.artist => albumArtists,
    LibrarySort.dateAdded || LibrarySort.publisher => null,
  };

  /// How Podcasts sort in [sort] order, or null for Spotify's order.
  static LibraryOrder<SpotifyShow>? podcasts(LibrarySort sort) =>
      switch (sort) {
        LibrarySort.title => podcastTitles,
        LibrarySort.publisher => podcastPublishers,
        LibrarySort.dateAdded ||
        LibrarySort.releaseDate ||
        LibrarySort.artist => null,
      };

  /// Songs by title, then artist.
  static const LibraryOrder<SpotifyTrack> songTitles =
      LibraryOrder<SpotifyTrack>(_songTitleKey, nameOf: _songTitle);

  /// Songs by album release date, newest first.
  static const LibraryOrder<SpotifyTrack> songReleaseDates =
      LibraryOrder<SpotifyTrack>(_songReleaseDateKey);

  /// Songs by their first artist, then album by album in album order: by
  /// album title, disc and track number. Songs without album or track
  /// numbers fall back to their title.
  static const LibraryOrder<SpotifyTrack> songArtists =
      LibraryOrder<SpotifyTrack>(_songArtistKey, nameOf: _songArtist);

  /// Albums by title, then artist.
  static const LibraryOrder<SpotifyAlbum> albumTitles =
      LibraryOrder<SpotifyAlbum>(_albumTitleKey, nameOf: _albumTitle);

  /// Albums by release date, newest first.
  static const LibraryOrder<SpotifyAlbum> albumReleaseDates =
      LibraryOrder<SpotifyAlbum>(_albumReleaseDateKey);

  /// Albums by their first artist, then each artist's albums by release
  /// date, oldest first.
  static const LibraryOrder<SpotifyAlbum> albumArtists =
      LibraryOrder<SpotifyAlbum>(_albumArtistKey, nameOf: _albumArtist);

  /// Podcasts by title, then publisher.
  static const LibraryOrder<SpotifyShow> podcastTitles =
      LibraryOrder<SpotifyShow>(_podcastTitleKey, nameOf: _podcastTitle);

  /// Podcasts by publisher, then title.
  static const LibraryOrder<SpotifyShow> podcastPublishers =
      LibraryOrder<SpotifyShow>(_podcastPublisherKey, nameOf: _publisher);

  /// Artists by name.
  static const LibraryOrder<SpotifyArtist> artistNames =
      LibraryOrder<SpotifyArtist>(_artistKey, nameOf: _artistName);

  /// [name] as it sorts: lowercase, without one leading [articles] word,
  /// and without accents on Latin letters. The article is matched before
  /// accents fold, so an accented word such as "À" stays, and is dropped
  /// only when a letter follows it, so names such as "A & W" or "A 1"
  /// stay under A.
  static String sortKey(String name) {
    final String lower = name.trim().toLowerCase();
    for (final String article in articles) {
      if (lower.startsWith(article)) {
        final String rest = _foldAccents(
          lower.substring(article.length).trimLeft(),
        );
        if (rest.isNotEmpty && _isLetter(rest)) {
          return rest;
        }
      }
    }
    return _foldAccents(lower);
  }

  /// Whether [text] starts with a letter: a character with a case.
  static bool _isLetter(String text) {
    final String first = String.fromCharCode(text.runes.first);
    return first.toUpperCase() != first.toLowerCase();
  }

  /// The leading words a [sortKey] leaves out, lowercase, each with the
  /// space after it.
  static const List<String> articles = <String>['the ', 'a ', 'an '];

  /// The letter [name] is filed under in an alphabetical order: the first
  /// character of its [sortKey], in capitals, or "#" when that isn't a
  /// letter, or [name] is missing or empty.
  static String indexLetter(String? name) {
    final String key = name == null ? '' : sortKey(name);
    if (key.isEmpty) {
      return otherLetter;
    }
    // A letter has a case; digits, symbols and marks don't.
    return _isLetter(key)
        ? String.fromCharCode(key.runes.first).toUpperCase()
        : otherLetter;
  }

  /// The letter of names that don't start with a letter.
  static const String otherLetter = '#';

  /// [lower] with accented Latin letters replaced by their base letters.
  static String _foldAccents(String lower) {
    if (!lower.runes.any((int rune) => rune >= 0xC0)) {
      return lower;
    }
    final StringBuffer folded = StringBuffer();
    for (final int rune in lower.runes) {
      final String char = String.fromCharCode(rune);
      folded.write(_baseLetters[char] ?? char);
    }
    return folded.toString();
  }

  // Lowercase accented Latin letters and their base letters.
  static const Map<String, String> _baseLetters = <String, String>{
    'à': 'a',
    'á': 'a',
    'â': 'a',
    'ã': 'a',
    'ä': 'a',
    'å': 'a',
    'ā': 'a',
    'ă': 'a',
    'ą': 'a',
    'æ': 'ae',
    'ç': 'c',
    'ć': 'c',
    'č': 'c',
    'ď': 'd',
    'đ': 'd',
    'ð': 'd',
    'è': 'e',
    'é': 'e',
    'ê': 'e',
    'ë': 'e',
    'ē': 'e',
    'ė': 'e',
    'ę': 'e',
    'ě': 'e',
    'ğ': 'g',
    'ì': 'i',
    'í': 'i',
    'î': 'i',
    'ï': 'i',
    'ī': 'i',
    'į': 'i',
    'ı': 'i',
    'ł': 'l',
    'ľ': 'l',
    'ñ': 'n',
    'ń': 'n',
    'ň': 'n',
    'ò': 'o',
    'ó': 'o',
    'ô': 'o',
    'õ': 'o',
    'ö': 'o',
    'ø': 'o',
    'ō': 'o',
    'ő': 'o',
    'œ': 'oe',
    'ř': 'r',
    'ś': 's',
    'š': 's',
    'ş': 's',
    'ß': 'ss',
    'ť': 't',
    'ţ': 't',
    'þ': 'th',
    'ù': 'u',
    'ú': 'u',
    'û': 'u',
    'ü': 'u',
    'ū': 'u',
    'ů': 'u',
    'ű': 'u',
    'ý': 'y',
    'ÿ': 'y',
    'ź': 'z',
    'ż': 'z',
    'ž': 'z',
  };

  static String? _songTitle(SpotifyTrack song) => song.name;

  static String? _songArtist(SpotifyTrack song) => _firstArtist(song.artists);

  static String? _albumTitle(SpotifyAlbum album) => album.name;

  static String? _albumArtist(SpotifyAlbum album) =>
      _firstArtist(album.artists);

  static String? _podcastTitle(SpotifyShow show) => show.name;

  static String? _publisher(SpotifyShow show) => show.publisher;

  static String? _artistName(SpotifyArtist artist) => artist.name;

  static List<Comparable<Object?>?> _artistKey(SpotifyArtist artist) =>
      <Comparable<Object?>?>[_name(artist.name)];

  static List<Comparable<Object?>?> _songTitleKey(SpotifyTrack song) =>
      <Comparable<Object?>?>[_name(song.name), _name(song.artistNames)];

  static List<Comparable<Object?>?> _songReleaseDateKey(SpotifyTrack song) =>
      <Comparable<Object?>?>[
        _Descending.of(_date(song.album?.releaseDate)),
        ..._songTitleKey(song),
      ];

  static List<Comparable<Object?>?> _songArtistKey(SpotifyTrack song) =>
      <Comparable<Object?>?>[
        _name(_firstArtist(song.artists)),
        _name(song.album?.name),
        // Albums can share a title: keep each one's songs together.
        _Raw.of(song.album?.id),
        _Raw.of(song.discNumber),
        _Raw.of(song.trackNumber),
        ..._songTitleKey(song),
      ];

  static List<Comparable<Object?>?> _albumTitleKey(
    SpotifyAlbum album,
  ) => <Comparable<Object?>?>[
    _name(album.name),
    _name(album.artists.map((SpotifyArtist artist) => artist.name).join(', ')),
  ];

  static List<Comparable<Object?>?> _albumReleaseDateKey(SpotifyAlbum album) =>
      <Comparable<Object?>?>[
        _Descending.of(_date(album.releaseDate)),
        ..._albumTitleKey(album),
      ];

  static List<Comparable<Object?>?> _albumArtistKey(SpotifyAlbum album) =>
      <Comparable<Object?>?>[
        _name(_firstArtist(album.artists)),
        _Raw.of(_date(album.releaseDate)),
        ..._albumTitleKey(album),
      ];

  static List<Comparable<Object?>?> _podcastTitleKey(SpotifyShow show) =>
      <Comparable<Object?>?>[_name(show.name), _name(show.publisher)];

  static List<Comparable<Object?>?> _podcastPublisherKey(SpotifyShow show) =>
      <Comparable<Object?>?>[_name(show.publisher), _name(show.name)];

  static String? _firstArtist(List<SpotifyArtist> artists) =>
      artists.isEmpty ? null : artists.first.name;

  /// A name's part of a key: its [sortKey]. Names filed under "#" (missing,
  /// empty, or not starting with a letter) sort after every letter, so "#"
  /// is only ever at the end of a list.
  static _Raw _name(String? name) {
    final String key = name == null ? '' : sortKey(name);
    return indexLetter(name) == otherLetter ? _Raw('\uFFFF$key') : _Raw(key);
  }

  /// A Spotify release date (`2004`, `2004-10` or `2004-10-04`), or null
  /// when it's missing or a placeholder year of zero. A date sorts as the
  /// start of its year or month.
  static String? _date(String? date) =>
      date == null || date.isEmpty || date.startsWith('0000') ? null : date;
}

/// One order of a library list. Each item's sort key is made once, then
/// the keys are compared part by part. A missing (null) part sorts after
/// any value, whatever the direction.
class LibraryOrder<T> {
  const LibraryOrder(this.keyOf, {this.nameOf});

  /// The parts of [T]'s sort key, most significant first.
  final List<Comparable<Object?>?> Function(T item) keyOf;

  /// The name an item is filed under, for an alphabetical order: the name
  /// its key starts with. Null for other orders, such as by date.
  final String? Function(T item)? nameOf;

  /// The letter each item is filed under in an alphabetical order, or null
  /// for other orders. See [LibrarySorting.indexLetter].
  String Function(T item)? get letterOf {
    final String? Function(T item)? name = nameOf;
    return name == null
        ? null
        : (T item) => LibrarySorting.indexLetter(name(item));
  }

  /// How [a] and [b] compare in this order.
  int compare(T a, T b) => _compareKeys(keyOf(a), keyOf(b));

  /// The indexes of [items] in this order. Items that compare equal keep
  /// their order in [items].
  List<int> sortedIndexes(List<T> items) {
    final List<List<Comparable<Object?>?>> keys = <List<Comparable<Object?>?>>[
      for (final T item in items) keyOf(item),
    ];
    return List<int>.generate(items.length, (int i) => i)..sort((int a, int b) {
      final int byKey = _compareKeys(keys[a], keys[b]);
      return byKey != 0 ? byKey : a.compareTo(b);
    });
  }

  static int _compareKeys(
    List<Comparable<Object?>?> a,
    List<Comparable<Object?>?> b,
  ) {
    for (int i = 0; i < a.length && i < b.length; i++) {
      final Comparable<Object?>? x = a[i];
      final Comparable<Object?>? y = b[i];
      if (x == null || y == null) {
        if (x != y) {
          return x == null ? 1 : -1;
        }
        continue;
      }
      final int byPart = x.compareTo(y);
      if (byPart != 0) {
        return byPart;
      }
    }
    return a.length.compareTo(b.length);
  }
}

/// A key part that compares as its value does.
final class _Raw implements Comparable<Object?> {
  const _Raw(this.value);

  /// [value] as a key part, or null when it's missing.
  static _Raw? of(Comparable<Object?>? value) =>
      value == null ? null : _Raw(value);

  final Comparable<Object?> value;

  @override
  int compareTo(Object? other) => value.compareTo((other! as _Raw).value);
}

/// A key part that sorts the other way.
final class _Descending implements Comparable<Object?> {
  const _Descending(this.value);

  /// [value] as a descending key part, or null when it's missing.
  static _Descending? of(Comparable<Object?>? value) =>
      value == null ? null : _Descending(value);

  final Comparable<Object?> value;

  @override
  int compareTo(Object? other) =>
      (other! as _Descending).value.compareTo(value);
}
