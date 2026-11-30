import 'package:flutter/widgets.dart';

import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_login_gate.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/stats/stats_list_source.dart';

/// Provides the [SpotifyStats] the Stats lists load from, and the clock for
/// Recently Played times.
class SpotifyStatsScope extends InheritedWidget {
  const SpotifyStatsScope({
    required this.stats,
    this.clock = DateTime.now,
    required super.child,
    super.key,
  });

  final SpotifyStats stats;

  /// The current time, for "2h ago".
  final DateTime Function() clock;

  /// The nearest scope above [context], or null. Read once by each list
  /// source, so it doesn't make [context] depend on it.
  static SpotifyStatsScope? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SpotifyStatsScope>();

  @override
  bool updateShouldNotify(SpotifyStatsScope oldWidget) =>
      stats != oldWidget.stats || clock != oldWidget.clock;
}

/// The Stats menus, from Main → Stats down.
///
/// Stats needs a Spotify login: logged out, it shows a "Log in to Spotify"
/// row instead (see [LoginGatedListSource]). Its lists load from the
/// [SpotifyStatsScope] above the screens. Selecting a song or an artist
/// does nothing yet.
abstract final class StatsMenu {
  /// Stats: Top Tracks, Top Artists and Recently Played.
  static const ListSpec stats = ListSpec.source(
    title: 'Stats',
    source: _statsSource,
  );

  /// The rows of [stats] once logged in.
  static const List<ListItem> items = <ListItem>[
    ListItem(title: 'Top Tracks', opens: topTracks),
    ListItem(title: 'Top Artists', opens: topArtists),
    ListItem(title: 'Recently Played', opens: recentlyPlayed),
  ];

  /// Top Tracks: one list per time range.
  static const ListSpec topTracks = ListSpec(
    title: 'Top Tracks',
    items: <ListItem>[
      ListItem(
        title: '4 Weeks',
        opens: ListSpec.source(title: '4 Weeks', source: _topTracksShort),
      ),
      ListItem(
        title: '6 Months',
        opens: ListSpec.source(title: '6 Months', source: _topTracksMedium),
      ),
      ListItem(
        title: 'All Time',
        opens: ListSpec.source(title: 'All Time', source: _topTracksLong),
      ),
    ],
  );

  /// Top Artists: one list per time range.
  static const ListSpec topArtists = ListSpec(
    title: 'Top Artists',
    items: <ListItem>[
      ListItem(
        title: '4 Weeks',
        opens: ListSpec.source(title: '4 Weeks', source: _topArtistsShort),
      ),
      ListItem(
        title: '6 Months',
        opens: ListSpec.source(title: '6 Months', source: _topArtistsMedium),
      ),
      ListItem(
        title: 'All Time',
        opens: ListSpec.source(title: 'All Time', source: _topArtistsLong),
      ),
    ],
  );

  /// Recently Played: the last songs, newest first, with how long ago.
  static const ListSpec recentlyPlayed = ListSpec.source(
    title: 'Recently Played',
    source: _recentlyPlayedSource,
  );

  static ListSource _statsSource(BuildContext context) => LoginGatedListSource(
    gate: SpotifyLoginGateScope.maybeOf(context),
    whenLoggedIn: () => StaticListSource(items),
  );

  static ListSource _topTracksShort(BuildContext context) =>
      _topTracks(context, SpotifyTimeRange.shortTerm);
  static ListSource _topTracksMedium(BuildContext context) =>
      _topTracks(context, SpotifyTimeRange.mediumTerm);
  static ListSource _topTracksLong(BuildContext context) =>
      _topTracks(context, SpotifyTimeRange.longTerm);
  static ListSource _topArtistsShort(BuildContext context) =>
      _topArtists(context, SpotifyTimeRange.shortTerm);
  static ListSource _topArtistsMedium(BuildContext context) =>
      _topArtists(context, SpotifyTimeRange.mediumTerm);
  static ListSource _topArtistsLong(BuildContext context) =>
      _topArtists(context, SpotifyTimeRange.longTerm);

  static ListSource _topTracks(BuildContext context, SpotifyTimeRange range) =>
      _source<SpotifyRanked<SpotifyTrack>>(
        context,
        (SpotifyStats stats) => stats.topTracks(range),
        (SpotifyRanked<SpotifyTrack> ranked, _) => trackRow(ranked),
      );

  static ListSource _topArtists(BuildContext context, SpotifyTimeRange range) =>
      _source<SpotifyRanked<SpotifyArtist>>(
        context,
        (SpotifyStats stats) => stats.topArtists(range),
        (SpotifyRanked<SpotifyArtist> ranked, _) => artistRow(ranked),
      );

  static ListSource _recentlyPlayedSource(BuildContext context) =>
      _source<SpotifyPlay>(context, (SpotifyStats stats) async {
        final List<SpotifyPlay> plays = await stats.recentlyPlayed();
        return SpotifyPage<SpotifyPlay>(items: plays, total: plays.length);
      }, playRow);

  /// A source loading from the [SpotifyStatsScope] above [context]. With no
  /// scope, the list fails as logged out.
  static ListSource _source<T>(
    BuildContext context,
    Future<SpotifyPage<T>> Function(SpotifyStats stats) load,
    ListItem Function(T item, DateTime now) toItem,
  ) {
    final SpotifyStatsScope? scope = SpotifyStatsScope.maybeOf(context);
    final SpotifyLoginGate? gate = SpotifyLoginGateScope.maybeOf(context);
    final DateTime Function() clock = scope?.clock ?? DateTime.now;
    return SpotifyPageListSource<T>(
      first: () => scope == null
          ? Future<SpotifyPage<T>>.error(const SpotifyNotLoggedIn())
          : load(scope.stats),
      // Times are worked out as each page arrives; a list is only open for
      // a short while.
      toItem: (T item) => toItem(item, clock()),
      onLoginLost: gate?.recheck,
    );
  }

  /// A Top Tracks row: "1. Title", with the artists on the right. Selecting
  /// it does nothing yet.
  static ListItem trackRow(SpotifyRanked<SpotifyTrack> ranked) => ListItem(
    title: '${ranked.rank}. ${ranked.item.name}',
    detail: _orNull(ranked.item.artistNames),
  );

  /// A Top Artists row: "1. Name". Selecting it does nothing yet.
  static ListItem artistRow(SpotifyRanked<SpotifyArtist> ranked) =>
      ListItem(title: '${ranked.rank}. ${ranked.item.name}');

  /// A Recently Played row: the song, with how long ago it played. Selecting
  /// it does nothing yet.
  static ListItem playRow(SpotifyPlay play, DateTime now) =>
      ListItem(title: play.track.name, detail: timeAgo(play.playedAt, now));

  static String? _orNull(String text) => text.isEmpty ? null : text;
}
