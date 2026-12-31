import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';

/// The smart playlists at the top of Music → Playlists: lists Rotor makes
/// from the liked songs and the listening stats, like the iPod's built-in
/// playlists.
///
/// Each one is worked out from a list the rest of the app already loads, so
/// it shares that list's cache: the liked songs (shared with Liked Songs and
/// Songs), the 4-week top tracks (shared with Stats) and the recent plays.
abstract final class SmartPlaylists {
  static const String recentlyAddedTitle = 'Recently Added';
  static const String top25Title = 'Top 25';
  static const String recentlyPlayedTitle = 'Recently Played';
  static const String likedThisYearTitle = 'Liked This Year';

  /// How far back Recently Added goes.
  static const Duration recentlyAddedPeriod = Duration(days: 30);

  /// How many songs Top 25 shows.
  static const int topCount = 25;

  /// The top list Top 25 is taken from: Spotify's ranking over about the
  /// last 4 weeks. It's Spotify's estimate of what the user likes most, not
  /// a count of plays.
  static const SpotifyTimeRange topRange = SpotifyTimeRange.shortTerm;

  /// The smart playlist rows, in menu order.
  static List<ListItem> items(RotorSpotify spotify) => <ListItem>[
    _row(recentlyAddedTitle, (_) => recentlyAdded(spotify)),
    _row(top25Title, (_) => top25(spotify)),
    _row(recentlyPlayedTitle, (_) => recentlyPlayed(spotify)),
    _row(likedThisYearTitle, (_) => likedThisYear(spotify)),
  ];

  static ListItem _row(
    String title,
    ListSource Function(BuildContext context) source,
  ) => ListItem(
    title: title,
    opens: ListSpec.source(title: title, source: source),
  );

  /// The liked songs saved in the last [recentlyAddedPeriod], newest first.
  static ListSource recentlyAdded(RotorSpotify spotify) =>
      _likedSince(spotify, recentlyAddedSince(spotify.clock()));

  /// The liked songs saved since the start of the current year.
  static ListSource likedThisYear(RotorSpotify spotify) =>
      _likedSince(spotify, likedThisYearSince(spotify.clock()));

  /// The first [topCount] of the 4-week top tracks.
  /// A song plays the list in order from it.
  static ListSource top25(RotorSpotify spotify) {
    final CachedList<SpotifyRanked<SpotifyTrack>> list = spotify.topTracks(
      topRange,
    );
    return DerivedListSource<SpotifyRanked<SpotifyTrack>>(
      list,
      select: topTracks,
      isEnough: (List<SpotifyRanked<SpotifyTrack>> loaded) =>
          loaded.isNotEmpty && loaded.last.rank >= topCount,
      row: (SpotifyRanked<SpotifyTrack> ranked) => rankedRow(
        ranked,
        SpotifyMenus.trackRow(
          ranked.item,
          play: () => SpotifyMenus.playInList(ranked.item, <SpotifyTrack>[
            for (final SpotifyRanked<SpotifyTrack> shown in topTracks(
              list.items,
            ))
              shown.item,
          ]),
        ),
      ),
    );
  }

  /// [row] with its title numbered by [ranked]'s rank, "1. Title", as in
  /// Stats → Top Tracks.
  static ListItem rankedRow(SpotifyRanked<SpotifyTrack> ranked, ListItem row) =>
      row.copyWith(title: ranked.title(row.title));

  /// The recently played songs, newest first, each once. A song plays the
  /// list in order from it.
  static ListSource recentlyPlayed(RotorSpotify spotify) {
    final CachedList<SpotifyPlay> list = spotify.recentlyPlayed();
    return DerivedListSource<SpotifyPlay>(
      list,
      select: uniquePlays,
      row: (SpotifyPlay play) => SpotifyMenus.trackRow(
        play.track,
        play: () => SpotifyMenus.playInList(play.track, <SpotifyTrack>[
          for (final SpotifyPlay shown in uniquePlays(list.items)) shown.track,
        ]),
      ),
    );
  }

  /// A liked song plays Liked Songs from that song, as in Liked Songs: the
  /// liked songs are in saved order, newest first, so Spotify goes on with
  /// the next song of the smart playlist, and then older liked songs.
  static ListSource _likedSince(RotorSpotify spotify, DateTime since) =>
      DerivedListSource<SpotifyTrack>(
        spotify.savedTracks,
        select: (List<SpotifyTrack> loaded) => likedSince(loaded, since),
        isEnough: (List<SpotifyTrack> loaded) =>
            loaded.isNotEmpty && _savedBefore(loaded.last, since),
        row: SpotifyMenus.likedSongRow(spotify),
      );

  /// The start of Recently Added for the time [now]: an exact amount of time
  /// before it, so it doesn't depend on the time zone.
  static DateTime recentlyAddedSince(DateTime now) =>
      now.toUtc().subtract(recentlyAddedPeriod);

  /// The start of Liked This Year for the time [now]: midnight on January 1
  /// of the current year in the phone's time zone, as the user's calendar
  /// counts the year.
  static DateTime likedThisYearSince(DateTime now) =>
      DateTime(now.toLocal().year).toUtc();

  /// The songs of [loaded] saved at or after [since], in their order. Songs
  /// without a save time are left out.
  static List<SpotifyTrack> likedSince(
    List<SpotifyTrack> loaded,
    DateTime since,
  ) => <SpotifyTrack>[
    for (final SpotifyTrack track in loaded)
      if (_savedSince(track, since)) track,
  ];

  static bool _savedSince(SpotifyTrack track, DateTime since) {
    final DateTime? addedAt = track.addedAt;
    return addedAt != null && !addedAt.isBefore(since);
  }

  static bool _savedBefore(SpotifyTrack track, DateTime since) =>
      track.addedAt?.isBefore(since) ?? false;

  /// The tracks of the top list [loaded] ranked [topCount] or better.
  static List<SpotifyRanked<SpotifyTrack>> topTracks(
    List<SpotifyRanked<SpotifyTrack>> loaded,
  ) => <SpotifyRanked<SpotifyTrack>>[
    for (final SpotifyRanked<SpotifyTrack> ranked in loaded)
      if (ranked.rank <= topCount) ranked,
  ];

  /// Each song of [plays] once, at its first and so most recent play, in
  /// the order of [plays].
  static List<SpotifyPlay> uniquePlays(List<SpotifyPlay> plays) {
    final Set<String> seen = <String>{};
    return <SpotifyPlay>[
      for (final SpotifyPlay play in plays)
        if (seen.add(play.track.uri)) play,
    ];
  }
}

/// A [ListSource] showing the items [select] picks from a [CachedList], one
/// row per item made by [row].
///
/// It loads the list's pages one at a time, until the selected items fill
/// the screen's request, the list is complete, or [isEnough] says the
/// loaded items already hold every item to select, such as when a list in
/// date order reaches an earlier date.
class DerivedListSource<T> extends ChangeNotifier implements ListSource {
  DerivedListSource(
    this.list, {
    required this.select,
    required this.row,
    bool Function(List<T> loaded)? isEnough,
    this.emptyMessage,
  }) : isEnough = isEnough ?? _never {
    list.addListener(_changed);
    _value = _rows();
  }

  final CachedList<T> list;

  /// The items to show, from every item loaded so far.
  final List<T> Function(List<T> loaded) select;

  /// Whether the items loaded so far hold every item to show, so later
  /// pages aren't needed.
  final bool Function(List<T> loaded) isEnough;

  /// Makes the row for one item.
  final ListItem Function(T item) row;

  /// What the list says once it has loaded with no rows, or null to show
  /// nothing.
  final String? emptyMessage;

  static bool _never(Object? loaded) => false;

  int _wanted = 0;
  int _mappedFrom = -1;
  int _mappedGeneration = -1;
  List<ListItem> _view = const <ListItem>[];
  late ListRows _value;

  @override
  ListRows get value => _value;

  /// Whether no more pages are needed. Items out of date count for
  /// nothing, as the list loads them again from the start.
  bool get _isDone =>
      !list.isStale && (list.isComplete || isEnough(list.items));

  @override
  void request(int count) {
    if (count > _wanted) {
      _wanted = count;
    }
    if (_isDone) {
      return;
    }
    if (list.error != null && !list.isLoading) {
      list.request(list.items.length + 1);
      if (list.error != null && !list.isLoading && !list.isErrorPermanent) {
        // The list ignored the retry, as it failed moments ago: a new value
        // with the same rows lets a later turn try again, as for any
        // [CachedListSource].
        _value = _rows();
        notifyListeners();
      }
      return;
    }
    _loadMore();
  }

  /// Asks for the next page while the selected rows don't fill the request.
  void _loadMore() {
    if (_isDone || list.isLoading || list.error != null) {
      return;
    }
    if (list.isStale) {
      // Loads the list again, as many items as it had.
      list.request(math.max(list.items.length, 1));
    } else if (!list.isStarted || _view.length < _wanted) {
      list.request(list.items.length + 1);
    }
  }

  void _changed() {
    _value = _rows();
    notifyListeners();
    _loadMore();
  }

  ListRows _rows() {
    final List<T> loaded = list.items;
    // A list loaded again has new items, maybe as many as before.
    if (loaded.length != _mappedFrom || list.generation != _mappedGeneration) {
      _mappedFrom = loaded.length;
      _mappedGeneration = list.generation;
      _view = List<ListItem>.unmodifiable(select(loaded).map(row));
    }
    // An error of a page this list doesn't need, as the shared list was asked
    // for more elsewhere, isn't this list's.
    final Object? error = _isDone ? null : list.error;
    if (error != null && !list.isLoading) {
      return ListRows(
        items: _view,
        error: error,
        errorMessage: libraryErrorMessage(error),
      );
    }
    // A refresh loads in the background: the rows selected before stay,
    // and they say they're loading only if they weren't all there, or if
    // there are none to show.
    return ListRows(
      items: _view,
      isLoading: list.isStale
          ? (list.isRefreshing && _view.isEmpty) ||
                !(list.isComplete || isEnough(list.items))
          : list.isLoading || !_isDone,
      emptyMessage: emptyMessage,
    );
  }

  @override
  void dispose() {
    list.removeListener(_changed);
    super.dispose();
  }
}

/// A [ListSource] showing fixed [prefix] rows above the rows of [source],
/// such as the smart playlists above the user's playlists. It passes
/// requests on to [source] and shows its loading state and errors below the
/// fixed rows.
class PrefixedListSource extends ChangeNotifier implements ListSource {
  PrefixedListSource(List<ListItem> prefix, this.source)
    : prefix = List<ListItem>.unmodifiable(
        prefix.where((ListItem item) => !item.hidden),
      ) {
    source.addListener(_changed);
    _value = _rows();
  }

  /// The fixed rows, without hidden ones.
  final List<ListItem> prefix;

  /// Where the rows after [prefix] come from. Disposed with this source.
  final ListSource source;

  late ListRows _value;

  @override
  ListRows get value => _value;

  @override
  void request(int count) => source.request(count);

  void _changed() {
    _value = _rows();
    notifyListeners();
  }

  ListRows _rows() {
    final ListRows rows = source.value;
    return ListRows(
      items: List<ListItem>.unmodifiable(<ListItem>[...prefix, ...rows.items]),
      isLoading: rows.isLoading,
      error: rows.error,
      errorMessage: rows.errorMessage,
    );
  }

  @override
  void dispose() {
    source
      ..removeListener(_changed)
      ..dispose();
    super.dispose();
  }
}
