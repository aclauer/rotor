import 'dart:collection';

import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_search.dart';

/// The kinds of search results, in the order the search screen lists them.
enum SearchKind {
  songs('All Songs', firstShown: 3),
  albums('All Albums', firstShown: 2),
  artists('All Artists', firstShown: 2),
  playlists('All Playlists', firstShown: 2);

  const SearchKind(this.allTitle, {required this.firstShown});

  /// The title of the row that opens every result of the kind.
  final String allTitle;

  /// How many results of the kind the search screen shows itself, when
  /// there are more. Few enough that the songs and [allTitle] fit above the
  /// keyboard on every phone.
  final int firstShown;
}

/// The results of one search: a [CachedList] per [SearchKind].
///
/// The four lists share one request for their first pages, which Spotify
/// answers with all four kinds at once. After that, each list loads its own
/// pages. A failed first request is forgotten, so a list that tries again
/// sends a new one.
class SearchQueryResults {
  SearchQueryResults(
    this.query,
    SpotifySearch search, {
    void Function(Object error)? onError,
    Duration retryGap = CachedList.defaultRetryGap,
    DateTime Function()? clock,
  }) {
    Future<SpotifySearchResults>? first;
    Future<SpotifySearchResults> load() => first ??= search
        .search(query)
        .then(
          (SpotifySearchResults results) => results,
          onError: (Object error, StackTrace stackTrace) {
            first = null;
            return Future<SpotifySearchResults>.error(error, stackTrace);
          },
        );
    CachedList<T> list<T>(
      Future<SpotifyPage<T>> Function(SpotifySearchResults results) page,
    ) => CachedList<T>(
      () async => page(await load()),
      onError: onError,
      retryGap: retryGap,
      clock: clock,
    );
    songs = list((SpotifySearchResults r) async => r.tracks);
    albums = list((SpotifySearchResults r) async => r.albums);
    artists = list((SpotifySearchResults r) async => r.artists);
    playlists = list((SpotifySearchResults r) async => r.playlists);
  }

  /// What was searched for.
  final String query;

  late final CachedList<SpotifyTrack> songs;
  late final CachedList<SpotifyAlbum> albums;
  late final CachedList<SpotifyArtist> artists;
  late final CachedList<SpotifyPlaylist> playlists;

  /// The list of [kind].
  CachedList<Object?> of(SearchKind kind) => switch (kind) {
    SearchKind.songs => songs,
    SearchKind.albums => albums,
    SearchKind.artists => artists,
    SearchKind.playlists => playlists,
  };

  /// Every list, in [SearchKind] order.
  List<CachedList<Object?>> get all => <CachedList<Object?>>[
    for (final SearchKind kind in SearchKind.values) of(kind),
  ];

  /// How many rows of each kind [request] loads: a full page, topped up
  /// from later pages when Rotor skips some of a page's entries, so a kind
  /// with more results doesn't count fewer than a page.
  static const int firstRows = SpotifyWebSearch.maxPageSize;

  /// How many pages after the first [request] loads at most to top a kind
  /// up to [firstRows], so a kind whose entries are mostly skipped costs a
  /// bounded number of requests. Its own list screen pages on as usual.
  static const int topUpPages = 3;

  /// Asks each list for its first [firstRows] rows, loading at most
  /// [topUpPages] pages after the first for them.
  void request() {
    for (final CachedList<Object?> list in all) {
      final int pagesLeft = 1 + topUpPages - list.pageCount;
      if (pagesLeft > 0) {
        list.request(firstRows, maxPages: pagesLeft);
      }
    }
  }

  /// Whether [list] is loading the pages [request] tops it up with, so its
  /// count isn't settled yet.
  static bool isToppingUp(CachedList<Object?> list) =>
      list.isLoading &&
      !list.isComplete &&
      list.items.length < firstRows &&
      list.pageCount < 1 + topUpPages;

  /// Stops every list for good. See [CachedList.cancel].
  void cancel() {
    for (final CachedList<Object?> list in all) {
      list.cancel();
    }
  }
}

/// The searches made recently, by query, so typing a query again, or going
/// back to the search screen, doesn't search again.
///
/// It keeps only the [capacity] most recently used queries, in memory.
/// [clear] forgets them all, for when the login changes.
class SearchCache {
  SearchCache(
    this._search, {
    this.onError,
    this.capacity = defaultCapacity,
    this.retryGap = CachedList.defaultRetryGap,
    this._clock,
  });

  /// How many queries are kept, by default.
  static const int defaultCapacity = 20;

  final SpotifySearch _search;

  /// Called with each loading error, such as a login that ended.
  final void Function(Object error)? onError;

  /// How many queries are kept.
  final int capacity;

  /// How long each list ignores requests after a failure.
  final Duration retryGap;

  final DateTime Function()? _clock;

  final LinkedHashMap<String, SearchQueryResults> _queries =
      LinkedHashMap<String, SearchQueryResults>();

  /// [query] without spaces at the ends, and with runs of spaces inside as
  /// one: what is searched for.
  static String normalize(String query) =>
      query.trim().replaceAll(RegExp(r'\s+'), ' ');

  /// The key [query] is kept under: searches ignore case and extra spaces.
  static String keyOf(String query) => normalize(query).toLowerCase();

  /// The results for [query], made the first time it's searched for. Using
  /// a query makes it the most recent one.
  SearchQueryResults results(String query) {
    final String key = keyOf(query);
    final SearchQueryResults? cached = _queries.remove(key);
    if (cached != null) {
      _queries[key] = cached;
      return cached;
    }
    final SearchQueryResults results = SearchQueryResults(
      normalize(query),
      _search,
      onError: onError,
      retryGap: retryGap,
      clock: _clock,
    );
    _queries[key] = results;
    while (_queries.length > capacity) {
      // Dropped without cancelling: a screen still showing it keeps it.
      _queries.remove(_queries.keys.first);
    }
    return results;
  }

  /// What the search field held when it last changed, so Search opens
  /// again with it while the app runs. Empty after [clear].
  String lastText = '';

  /// The queries kept, oldest first, for tests.
  List<String> get queries => List<String>.unmodifiable(_queries.keys);

  /// Forgets every search and stops their loading.
  void clear() {
    for (final SearchQueryResults results in _queries.values) {
      results.cancel();
    }
    _queries.clear();
    lastText = '';
  }
}
