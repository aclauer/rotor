import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/stats/charts/stats_charts.dart';
import 'package:rotor/src/stats/history_menu.dart';

/// The Stats menus, from Main → Stats down.
///
/// Stats needs a Spotify login: logged out, it shows the "Log in to
/// Spotify" row, like Music ([SpotifyMenus.loginGate]). Its lists load from
/// the [RotorSpotify] in the [SpotifyScope] above the screens. Top lists
/// are kept for the app session; Recently Played loads again each time it
/// opens. History is the [HistoryMenu].
///
/// Rows reuse the library's: a song plays on its own, like a song from
/// Search ([SpotifyMenus.trackRow]), and an artist opens their albums, like
/// Music → Artists ([SpotifyMenus.artistRow]).
abstract final class StatsMenu {
  /// Stats: Top Tracks, Top Artists, Recently Played and History.
  static const ListSpec stats = ListSpec.source(
    title: 'Stats',
    source: _statsSource,
  );

  /// The rows of [stats] once logged in.
  static final List<ListItem> items = List<ListItem>.unmodifiable(<ListItem>[
    ListItem(title: 'Top Tracks', opens: topTracks),
    ListItem(title: 'Top Artists', opens: topArtists),
    const ListItem(title: 'Recently Played', opens: recentlyPlayed),
    const ListItem(title: 'History', opens: HistoryMenu.history),
    ListItem(title: 'Charts', opens: StatsCharts.menu),
  ]);

  /// Top Tracks: one list per time range.
  static final ListSpec topTracks = _ranges('Top Tracks', _topTracks);

  /// Top Artists: one list per time range.
  static final ListSpec topArtists = _ranges('Top Artists', _topArtists);

  /// Recently Played: the last songs, newest first, with how long ago.
  static const ListSpec recentlyPlayed = ListSpec.source(
    title: 'Recently Played',
    source: _recentlyPlayedSource,
  );

  /// A menu of the time ranges, each opening the list [source] makes for
  /// it, titled with [rangeTitle].
  static ListSpec _ranges(
    String title,
    ListSource Function(BuildContext context, SpotifyTimeRange range) source,
  ) => ListSpec(
    title: title,
    items: <ListItem>[
      for (final SpotifyTimeRange range in SpotifyTimeRange.values)
        ListItem(
          title: range.label,
          opens: ListSpec.source(
            title: rangeTitle(title, range),
            source: (BuildContext context) => source(context, range),
          ),
        ),
    ],
  );

  /// The title of a ranked list: the menu's name and the range, such as
  /// "Top Artists · 4 Weeks", so the list says what it ranks.
  static String rangeTitle(String title, SpotifyTimeRange range) =>
      '$title · ${range.label}';

  static ListSource _statsSource(BuildContext context) =>
      SpotifyMenus.loginGate(
        context,
        (RotorSpotify spotify) => StaticListSource(items),
      );

  static ListSource _topTracks(BuildContext context, SpotifyTimeRange range) =>
      _withSpotify(context, (RotorSpotify spotify) {
        final CachedList<SpotifyRanked<SpotifyTrack>> list = spotify.topTracks(
          range,
        );
        return CachedListSource<SpotifyRanked<SpotifyTrack>>(
          list,
          (SpotifyRanked<SpotifyTrack> ranked) => trackRow(
            ranked,
            list: () => <SpotifyTrack>[
              for (final SpotifyRanked<SpotifyTrack> shown in list.items)
                shown.item,
            ],
          ),
        );
      });

  static ListSource _topArtists(BuildContext context, SpotifyTimeRange range) =>
      _withSpotify(
        context,
        (RotorSpotify spotify) =>
            CachedListSource<SpotifyRanked<SpotifyArtist>>(
              spotify.topArtists(range),
              artistRow(spotify),
            ),
      );

  static ListSource _recentlyPlayedSource(BuildContext context) =>
      _withSpotify(context, (RotorSpotify spotify) {
        // Times are worked out as the list loads; it's only open briefly.
        final DateTime Function() clock = spotify.clock;
        final CachedList<SpotifyPlay> list = spotify.recentlyPlayed();
        return CachedListSource<SpotifyPlay>(
          list,
          (SpotifyPlay play) => playRow(
            play,
            clock(),
            list: () => <SpotifyTrack>[
              for (final SpotifyPlay shown in list.items) shown.track,
            ],
          ),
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

  /// A Top Tracks row: "1. Title", with the artists on the right.
  /// Selecting it plays the songs of [list], the list shown, in order from
  /// it ([SpotifyMenus.playInList]), or without a list the song on its own.
  /// Holding the center button opens the song's library options.
  static ListItem trackRow(
    SpotifyRanked<SpotifyTrack> ranked, {
    List<SpotifyTrack> Function()? list,
  }) => ListItem(
    title: ranked.title(ranked.item.name),
    detail: _orNull(ranked.item.artistNames),
    onSelect: _songRow(ranked.item, list).onSelect,
    onHold: SpotifyMenus.libraryOptions(ranked.item),
    art: SpotifyArt(ranked.item.images),
    explicit: ranked.item.explicit,
  );

  static ListItem _songRow(
    SpotifyTrack track,
    List<SpotifyTrack> Function()? list,
  ) => SpotifyMenus.trackRow(
    track,
    play: list == null ? null : () => SpotifyMenus.playInList(track, list()),
  );

  /// A Top Artists row: "1. Name". Selecting it opens the artist's albums,
  /// as [SpotifyMenus.artistRow] does, and holding the center button opens
  /// the artist's options.
  static ListItem Function(SpotifyRanked<SpotifyArtist> ranked) artistRow(
    RotorSpotify spotify,
  ) {
    final ListItem Function(SpotifyArtist artist) row = SpotifyMenus.artistRow(
      spotify,
    );
    return (SpotifyRanked<SpotifyArtist> ranked) => ListItem(
      title: ranked.title(ranked.item.name),
      opens: row(ranked.item).opens,
      onHold: SpotifyMenus.artistOptions(ranked.item),
      art: SpotifyArt(ranked.item.images),
    );
  }

  /// A Recently Played row: the song, with how long ago it played on the
  /// right, and no artists drawn, so the title keeps most of the row; a
  /// screen reader hears the artists after the time. Selecting
  /// it plays the songs of
  /// [list] in order from it, as [trackRow] does. Holding the center
  /// button opens the song's library options.
  static ListItem playRow(
    SpotifyPlay play,
    DateTime now, {
    List<SpotifyTrack> Function()? list,
  }) {
    final String ago = timeAgo(play.playedAt, now);
    final String artists = play.track.artistNames;
    return ListItem(
      title: play.track.name,
      detail: ago,
      spokenDetail: artists.isEmpty ? null : '$ago, $artists',
      onSelect: _songRow(play.track, list).onSelect,
      onHold: SpotifyMenus.libraryOptions(play.track),
      art: SpotifyArt(play.track.images),
      explicit: play.track.explicit,
    );
  }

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
