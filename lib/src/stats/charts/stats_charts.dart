import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/stats/charts/chart_data.dart';
import 'package:rotor/src/stats/charts/chart_math.dart';
import 'package:rotor/src/stats/charts/chart_source.dart';
import 'package:rotor/src/stats/charts/history_chart_math.dart';

/// One chart on Stats → Charts: its name, the period it covers, and where
/// its data comes from.
///
/// A chart that [usesRange] shows one [SpotifyTimeRange] at a time, and the
/// center button changes it. Any other chart covers its fixed [span].
///
/// To add a chart, add a [StatsChart] to [StatsCharts.all] with a [source]
/// that builds its data with a pure function, such as those in
/// [ChartMath] and [HistoryChartMath].
class StatsChart {
  const StatsChart({required this.title, required this.source, this.span});

  /// The chart's name, in the Charts list and the title bar.
  final String title;

  /// The fixed period the chart covers, such as "Last 12 Months", or null
  /// for a chart that shows the chosen time range.
  final String? span;

  /// Makes the chart's data source for [range], from the lists of
  /// [spotify]. A chart with a fixed [span] ignores [range].
  final ChartSource Function(RotorSpotify spotify, SpotifyTimeRange range)
  source;

  /// Whether the center button changes the time range.
  bool get usesRange => span == null;

  /// The period shown above the chart for [range].
  String spanFor(SpotifyTimeRange range) => span ?? range.label;
}

/// The charts of Stats → Charts, in order, and the Charts menu.
abstract final class StatsCharts {
  /// Every chart, in the order of the Charts list and the wheel.
  static final List<StatsChart> all = List<StatsChart>.unmodifiable(
    <StatsChart>[
      const StatsChart(title: 'Top Albums', source: _topAlbums),
      const StatsChart(title: 'Musical Age', source: _musicalAge),
      const StatsChart(title: 'Artist Share', source: _artistShare),
      const StatsChart(title: 'Song Lengths', source: _songLengths),
      const StatsChart(title: 'Explicit', source: _explicit),
      const StatsChart(
        title: 'Fresh vs Familiar',
        span: '4 Weeks vs 1 Year',
        source: _freshVsFamiliar,
      ),
      const StatsChart(
        title: 'Library Growth',
        span: 'Last 12 Months',
        source: _libraryGrowth,
      ),
      const StatsChart(
        title: 'Time of Day',
        span: HistoryChartMath.span,
        source: _timeOfDay,
      ),
      const StatsChart(
        title: 'By Day',
        span: HistoryChartMath.span,
        source: _byDay,
      ),
      const StatsChart(
        title: 'Listening Time',
        span: HistoryChartMath.span,
        source: _listeningTime,
      ),
      const StatsChart(
        title: 'Sessions',
        span: HistoryChartMath.span,
        source: _sessions,
      ),
      const StatsChart(
        title: 'On Repeat',
        span: HistoryChartMath.span,
        source: _onRepeat,
      ),
    ],
  );

  /// Stats → Charts: one row per chart, each opening it full screen.
  static final ListSpec menu = ListSpec(
    title: 'Charts',
    items: <ListItem>[
      for (int i = 0; i < all.length; i++)
        ListItem(
          title: all[i].title,
          opens: ChartSpec(charts: all, index: i),
        ),
    ],
  );

  /// How many of a top list's highest ranks a chart covers: Spotify's
  /// first page. Pages after it, loaded by scrolling a top list, are left
  /// out, so a chart doesn't change with how far the list was scrolled.
  static const int sample = SpotifyWebStats.maxPageSize;

  /// The top list's songs ranked within [sample].
  static List<SpotifyTrack> _tracks(
    CachedList<SpotifyRanked<SpotifyTrack>> list,
  ) => <SpotifyTrack>[
    for (final SpotifyRanked<SpotifyTrack> ranked in list.items)
      if (ranked.rank <= sample) ranked.item,
  ];

  /// The input for a top list: its pages until one reaches past [sample],
  /// or the list ends.
  static ChartInput _topInput(CachedList<SpotifyRanked<SpotifyTrack>> list) =>
      ChartInput.until(
        list,
        needsMore: () => list.items.isEmpty || list.items.last.rank < sample,
      );

  /// A chart of the first page of the top tracks over [range].
  static ChartSource _ofTopTracks(
    RotorSpotify spotify,
    SpotifyTimeRange range,
    ChartData Function(List<SpotifyTrack> tracks) build,
  ) {
    final CachedList<SpotifyRanked<SpotifyTrack>> top = spotify.topTracks(
      range,
    );
    return ChartSource(<ChartInput>[_topInput(top)], () => build(_tracks(top)));
  }

  static ChartSource _topAlbums(RotorSpotify spotify, SpotifyTimeRange range) =>
      _ofTopTracks(spotify, range, ChartMath.topAlbums);

  static ChartSource _musicalAge(
    RotorSpotify spotify,
    SpotifyTimeRange range,
  ) => _ofTopTracks(spotify, range, ChartMath.musicalAge);

  static ChartSource _artistShare(
    RotorSpotify spotify,
    SpotifyTimeRange range,
  ) => _ofTopTracks(spotify, range, ChartMath.artistShare);

  static ChartSource _songLengths(
    RotorSpotify spotify,
    SpotifyTimeRange range,
  ) => _ofTopTracks(spotify, range, ChartMath.songLengths);

  static ChartSource _explicit(RotorSpotify spotify, SpotifyTimeRange range) =>
      _ofTopTracks(spotify, range, ChartMath.explicitShare);

  static ChartSource _freshVsFamiliar(
    RotorSpotify spotify,
    SpotifyTimeRange range,
  ) {
    final CachedList<SpotifyRanked<SpotifyTrack>> recent = spotify.topTracks(
      SpotifyTimeRange.shortTerm,
    );
    final CachedList<SpotifyRanked<SpotifyTrack>> year = spotify.topTracks(
      SpotifyTimeRange.longTerm,
    );
    return ChartSource(<ChartInput>[
      _topInput(recent),
      _topInput(year),
    ], () => ChartMath.freshVsFamiliar(_tracks(recent), _tracks(year)));
  }

  static ChartSource _libraryGrowth(
    RotorSpotify spotify,
    SpotifyTimeRange range,
  ) {
    final CachedList<SpotifyTrack> saved = spotify.savedTracks;
    // One time for the window and the chart, so they cover the same months.
    final DateTime now = spotify.clock();
    final DateTime start = ChartMath.growthStart(now);
    // Liked songs come newest first: load pages until one reaches back
    // past the first month. A song without a save time can't tell, so
    // loading stops there.
    bool needsMore() {
      final List<SpotifyTrack> items = saved.items;
      if (items.isEmpty) {
        return true;
      }
      final DateTime? addedAt = items.last.addedAt;
      return addedAt != null && !addedAt.isBefore(start);
    }

    return ChartSource(<ChartInput>[
      ChartInput.until(saved, needsMore: needsMore),
    ], () => ChartMath.libraryGrowth(saved.items, spotify.clock()));
  }

  static ChartSource _timeOfDay(RotorSpotify spotify, SpotifyTimeRange range) =>
      ChartSource.history(spotify.history, HistoryChartMath.timeOfDay);

  static ChartSource _byDay(RotorSpotify spotify, SpotifyTimeRange range) =>
      ChartSource.history(spotify.history, HistoryChartMath.byDay);

  static ChartSource _listeningTime(
    RotorSpotify spotify,
    SpotifyTimeRange range,
  ) => ChartSource.history(spotify.history, HistoryChartMath.listeningTime);

  static ChartSource _sessions(RotorSpotify spotify, SpotifyTimeRange range) =>
      ChartSource.history(spotify.history, HistoryChartMath.sessions);

  static ChartSource _onRepeat(RotorSpotify spotify, SpotifyTimeRange range) =>
      ChartSource.history(spotify.history, HistoryChartMath.onRepeat);
}
