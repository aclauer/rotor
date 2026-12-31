import 'package:flutter/foundation.dart';

import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/search/search_cache.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// The rows of the search screen while logged in: one per [SearchKind] that
/// has results, with how many on the right, for the current [query].
///
/// An empty [query] has no rows. A new query shows its results, from the
/// [SearchCache] when it was searched for recently, and asks for them at
/// once. Each row opens the full list of its kind, loaded a page at a time.
class SearchResultsSource extends ChangeNotifier implements ListSource {
  SearchResultsSource({required this.spotify, required this.query}) {
    query.addListener(_queryChanged);
    _queryChanged();
  }

  final RotorSpotify spotify;

  /// What to search for, already debounced, or empty for nothing.
  final ValueListenable<String> query;

  SearchQueryResults? _results;
  late ListRows _value;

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
    final List<ListItem> items = <ListItem>[
      for (final SearchKind kind in SearchKind.values)
        if (results.of(kind).items.isNotEmpty) _row(kind, results),
    ];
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
          canRetry: !list.isErrorPermanent,
        );
      }
    }
    return ListRows(items: items);
  }

  ListItem _row(SearchKind kind, SearchQueryResults results) {
    final CachedList<Object?> list = results.of(kind);
    final int count = list.items.length;
    return ListItem(
      title: kind.title,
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
      (SpotifyTrack track) => SpotifyMenus.trackRow(
        track,
        play: () => SpotifyMenus.playInList(track, results.songs.items),
      ),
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
    super.dispose();
  }
}
