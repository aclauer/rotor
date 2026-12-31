import 'package:flutter/foundation.dart';

import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/search/search_cache.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// The rows of the search screen while logged in, for the current [query]:
/// the first few results of each [SearchKind], in its order, and after them
/// a row that opens all of the kind when there are more, with how many on
/// the right.
///
/// A result's row is the one its full list has, so it plays or opens the
/// same, but anything other than a song says on the right what it is.
///
/// An empty [query] has no rows. A new query shows its results, from the
/// [SearchCache] when it was searched for recently, and asks for them at
/// once. Rows are only ever added at the end while the results of a query
/// arrive, so the highlight stays on its row: a kind whose first rows
/// aren't settled yet holds back the kinds after it, and a settled kind
/// keeps its rows and its place.
class SearchResultsSource extends ChangeNotifier implements ListSource {
  SearchResultsSource({required this.spotify, required this.query}) {
    query.addListener(_queryChanged);
    // The playlist rows depend on the user's ID, which may load later.
    spotify.account.addListener(_changed);
    _queryChanged();
  }

  final RotorSpotify spotify;

  /// What to search for, already debounced, or empty for nothing.
  final ValueListenable<String> query;

  SearchQueryResults? _results;
  late ListRows _value;

  // The kinds whose rows no longer change: how many results they show, and
  // whether a row for all of them follows.
  final Map<SearchKind, ({int shown, bool all})> _settled =
      <SearchKind, ({int shown, bool all})>{};

  // The kinds with rows, in the order they first showed.
  final Set<SearchKind> _shown = <SearchKind>{};

  /// The results shown, for tests.
  SearchQueryResults? get results => _results;

  @override
  ListRows get value => _value;

  @override
  void request(int count) {
    final SearchQueryResults? results = _results;
    if (results == null) {
      return;
    }
    results.request();
    if (_value.error != null && !_anyLoading(results)) {
      // The lists ignored the retry, as they failed moments ago. As in
      // [CachedListSource], a new value lets a later turn try again.
      _value = _rows();
      notifyListeners();
    }
  }

  void _queryChanged() {
    final SearchQueryResults? old = _results;
    if (old != null) {
      for (final CachedList<Object?> list in old.all) {
        list.removeListener(_changed);
      }
    }
    final String text = query.value;
    final SearchQueryResults? results = text.isEmpty
        ? null
        : spotify.searches?.results(text);
    _results = results;
    _settled.clear();
    _shown.clear();
    if (results != null) {
      for (final CachedList<Object?> list in results.all) {
        list.addListener(_changed);
      }
      // Each list notifies as it starts loading, so set the value first.
      _value = _rows();
      results.request();
    }
    _changed();
  }

  void _changed() {
    _value = _rows();
    notifyListeners();
  }

  // Loading the first page or topping a kind up to a page: later pages
  // load only on the kind's own list.
  static bool _anyLoading(SearchQueryResults results) => results.all.any(
    (CachedList<Object?> list) =>
        SearchQueryResults.isToppingUp(list) ||
        (list.items.isEmpty &&
            !list.isComplete &&
            (list.isLoading || (!list.isStarted && list.error == null))),
  );

  ListRows _rows() {
    final SearchQueryResults? results = _results;
    if (results == null) {
      return const ListRows();
    }
    final List<ListItem> items = <ListItem>[];
    // The kinds shown keep their places. One that failed and loads later
    // comes after them, out of the usual order.
    for (final SearchKind kind in <SearchKind>{
      ..._shown,
      ...SearchKind.values,
    }) {
      final CachedList<Object?> list = results.of(kind);
      if (list.items.isNotEmpty) {
        _shown.add(kind);
      }
      final ({int shown, bool all})? settled = _settle(kind, list);
      items.addAll(
        _firstRows(kind, results, settled?.shown ?? kind.firstShown),
      );
      if (settled == null) {
        // More of its rows may come, before those of the next kinds.
        break;
      }
      if (settled.all) {
        items.add(_allRow(kind, results));
      }
    }
    if (_anyLoading(results)) {
      return ListRows(items: items, isLoading: true);
    }
    // The first page failed. They share one request, so they fail together.
    for (final CachedList<Object?> list in results.all) {
      final Object? error = list.error;
      if (error != null && list.items.isEmpty) {
        return ListRows(
          items: items,
          error: error,
          errorMessage: libraryErrorMessage(error),
        );
      }
    }
    return ListRows(items: items);
  }

  /// The rows [kind] shows for good, or null while that isn't known yet.
  ({int shown, bool all})? _settle(SearchKind kind, CachedList<Object?> list) {
    final ({int shown, bool all})? known = _settled[kind];
    if (known != null) {
      return known;
    }
    final int count = list.items.length;
    if (count > kind.firstShown + 1) {
      return _settled[kind] = (shown: kind.firstShown, all: true);
    }
    if (!list.isStarted || SearchQueryResults.isToppingUp(list)) {
      return null;
    }
    if (count == 0) {
      // Not for good: a list that failed may still load.
      return (shown: 0, all: false);
    }
    // A row for all of them would take the place of the last one.
    return _settled[kind] = list.isComplete
        ? (shown: count, all: false)
        : (shown: count < kind.firstShown ? count : kind.firstShown, all: true);
  }

  /// The rows of the first [count] results of [kind].
  Iterable<ListItem> _firstRows(
    SearchKind kind,
    SearchQueryResults results,
    int count,
  ) => switch (kind) {
    SearchKind.songs => results.songs.items.take(count).map(_songRow(results)),
    SearchKind.albums =>
      results.albums.items
          .take(count)
          .map(SpotifyMenus.albumRow(spotify))
          .map((ListItem row) => _named(albumDetail, row)),
    SearchKind.artists =>
      results.artists.items
          .take(count)
          .map(SpotifyMenus.artistRow(spotify))
          .map((ListItem row) => _named(artistDetail, row)),
    SearchKind.playlists =>
      results.playlists.items
          .take(count)
          .map(SpotifyMenus.playlistRow(spotify))
          .map((ListItem row) => row.copyWith(detail: playlistDetail)),
  };

  /// What the results other than songs say they are, since the kinds share
  /// one list.
  static const String albumDetail = 'Album';
  static const String artistDetail = 'Artist';
  static const String playlistDetail = 'Playlist';

  /// [row] with [kind] before its detail, such as an album's artist.
  static ListItem _named(String kind, ListItem row) =>
      row.copyWith(detail: row.detail == null ? kind : '$kind · ${row.detail}');

  /// The row that opens every result of [kind].
  ListItem _allRow(SearchKind kind, SearchQueryResults results) {
    final CachedList<Object?> list = results.of(kind);
    final int count = list.items.length;
    return ListItem(
      title: kind.allTitle,
      // Spotify's totals for a search are estimates, so the row counts what
      // loaded, with a + while there are more pages. A kind still being
      // topped up to a page has no count yet, so it never shows a short one.
      detail: SearchQueryResults.isToppingUp(list)
          ? null
          : list.isComplete
          ? '$count'
          : '$count+',
      opens: ListSpec.source(
        title: resultsTitle(results.query),
        source: (_) => resultsSource(spotify, results, kind),
      ),
    );
  }

  /// A song result's row, here and in the full list: it plays the song
  /// results loaded so far in order from it.
  static ListItem Function(SpotifyTrack track) _songRow(
    SearchQueryResults results,
  ) =>
      (SpotifyTrack track) => SpotifyMenus.trackRow(
        track,
        play: () => SpotifyMenus.playInList(track, results.songs.items),
      );

  /// The title of a list of results for [query]: the query in quotes, so
  /// it isn't taken for a library list of the same kind, such as Songs.
  static String resultsTitle(String query) => '\u201C$query\u201D';

  /// The full list of [kind] results, with the same rows and screens as
  /// the library: an album opens its songs, an artist its albums, a
  /// playlist its songs (one Spotify won't share plays as a whole), and a
  /// song plays the song results in order from it.
  static ListSource resultsSource(
    RotorSpotify spotify,
    SearchQueryResults results,
    SearchKind kind,
  ) => switch (kind) {
    SearchKind.songs => CachedListSource<SpotifyTrack>(
      results.songs,
      _songRow(results),
    ),
    SearchKind.albums => CachedListSource<SpotifyAlbum>(
      results.albums,
      SpotifyMenus.albumRow(spotify),
    ),
    SearchKind.artists => CachedListSource<SpotifyArtist>(
      results.artists,
      SpotifyMenus.artistRow(spotify),
    ),
    SearchKind.playlists => CachedListSource<SpotifyPlaylist>(
      results.playlists,
      SpotifyMenus.playlistRow(spotify),
      // The rows depend on the user's ID, which may load later.
      remapOn: spotify.account,
    ),
  };

  @override
  void dispose() {
    final SearchQueryResults? results = _results;
    if (results != null) {
      for (final CachedList<Object?> list in results.all) {
        list.removeListener(_changed);
      }
    }
    query.removeListener(_queryChanged);
    spotify.account.removeListener(_changed);
    super.dispose();
  }
}
