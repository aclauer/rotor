import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';

/// The Stats menus, from Main → Stats down.
///
/// Stats needs a Spotify login: logged out, it shows the "Log in to
/// Spotify" row, like Music ([SpotifyMenus.loginGate]). Its lists load from
/// the [RotorSpotify] in the [SpotifyScope] above the screens. Top lists
/// are kept for the app session; Recently Played loads again each time it
/// opens. Selecting a song or an artist does nothing yet.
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

  static ListSource _statsSource(BuildContext context) =>
      SpotifyMenus.loginGate(
        context,
        (RotorSpotify spotify) => StaticListSource(items),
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
      _withSpotify(
        context,
        (RotorSpotify spotify) => CachedListSource<SpotifyRanked<SpotifyTrack>>(
          spotify.topTracks(range),
          trackRow,
        ),
      );

  static ListSource _topArtists(BuildContext context, SpotifyTimeRange range) =>
      _withSpotify(
        context,
        (RotorSpotify spotify) =>
            CachedListSource<SpotifyRanked<SpotifyArtist>>(
              spotify.topArtists(range),
              artistRow,
            ),
      );

  static ListSource _recentlyPlayedSource(BuildContext context) =>
      _withSpotify(context, (RotorSpotify spotify) {
        // Times are worked out as the list loads; it's only open briefly.
        final DateTime Function() clock = spotify.clock;
        return CachedListSource<SpotifyPlay>(
          spotify.recentlyPlayed(),
          (SpotifyPlay play) => playRow(play, clock()),
        );
      });

  /// A Stats list, which is already behind the login. Without a
  /// [SpotifyScope], it shows that it isn't logged in.
  static ListSource _withSpotify(
    BuildContext context,
    ListSource Function(RotorSpotify spotify) source,
  ) {
    final RotorSpotify? spotify = SpotifyScope.maybeOf(context);
    if (spotify == null) {
      return MessageListSource(
        const SpotifyNotLoggedIn(),
        SpotifyMenus.noSpotifyMessage,
      );
    }
    return source(spotify);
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

  /// A short time since [time] for a list row: "Now" under a minute, then
  /// "5m ago", "2h ago", "3d ago" and "2w ago".
  static String timeAgo(DateTime time, DateTime now) {
    final Duration age = now.difference(time);
    if (age.inMinutes < 1) {
      return 'Now';
    }
    if (age.inHours < 1) {
      return '${age.inMinutes}m ago';
    }
    if (age.inDays < 1) {
      return '${age.inHours}h ago';
    }
    if (age.inDays < 7) {
      return '${age.inDays}d ago';
    }
    return '${age.inDays ~/ 7}w ago';
  }

  static String? _orNull(String text) => text.isEmpty ? null : text;
}
