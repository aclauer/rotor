import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/stats/charts/chart_screen.dart';
import 'package:rotor/src/stats/charts/stats_charts.dart';
import 'package:rotor/src/stats/stats_menu.dart';

import '../../spotify/fakes.dart';
import '../../support/fake_haptics.dart';
import '../../support/fake_playback.dart';
import '../../support/fake_spotify_stats.dart';
import '../../support/golden_comparator.dart';
import '../../support/phones.dart';
import '../../support/spotify.dart';
import '../../support/wheel.dart';

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

ChartScreenState _chart(WidgetTester tester) =>
    tester.state<ChartScreenState>(find.byType(ChartScreen));

String _text(WidgetTester tester, Key key) {
  final Finder text = find.descendant(
    of: find.byKey(key),
    matching: find.byType(Text),
  );
  return tester
      .widgetList<Text>(text.evaluate().isEmpty ? find.byKey(key) : text)
      .map((Text text) => text.data)
      .join(' ');
}

String _caption(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(ChartScreen.captionKey)).data!;

String _message(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(ChartScreen.messageKey)).data!;

final DateTime _now = DateTime(2026, 11, 29, 12);

SpotifyArtist _artist(String name, List<String> genres) => SpotifyArtist(
  id: name,
  uri: 'spotify:artist:$name',
  name: name,
  genres: genres,
);

SpotifyTrack _track(
  String name, {
  required String artist,
  required String released,
  int seconds = 210,
  bool explicit = false,
  DateTime? addedAt,
}) => SpotifyTrack(
  id: name,
  uri: 'spotify:track:$name',
  name: name,
  duration: Duration(seconds: seconds),
  artists: <SpotifyArtist>[
    SpotifyArtist(id: artist, uri: 'spotify:artist:$artist', name: artist),
  ],
  album: SpotifyAlbum(
    id: 'album-$name',
    uri: 'spotify:album:album-$name',
    name: 'Album of $name',
    releaseDate: released,
  ),
  explicit: explicit,
  addedAt: addedAt,
);

/// Made-up top songs: a few artists over several decades.
List<SpotifyTrack> _topTracks(String prefix, int count) => <SpotifyTrack>[
  for (int i = 0; i < count; i++)
    _track(
      '$prefix $i',
      artist: <String>[
        'The Placeholders',
        'Mock Orchestra',
        'Test Signal',
        'Fixture Five',
        'Sample Rate',
        'Null Island',
        'Dry Run',
      ][i < 7 ? i : i % 3],
      released:
          '${<int>[1978, 1994, 2008, 2013, 2016, 2019, 2023][i % 7 == 6 ? 3 : i % 7]}',
      seconds: 120 + i * 17 % 300,
      explicit: i % 3 == 0,
    ),
];

final Map<SpotifyTimeRange, List<SpotifyArtist>> _artists =
    <SpotifyTimeRange, List<SpotifyArtist>>{
      SpotifyTimeRange.shortTerm: <SpotifyArtist>[
        _artist('The Placeholders', <String>['indie pop', 'bedroom pop']),
        _artist('Mock Orchestra', <String>['chamber pop', 'indie pop']),
        _artist('Test Signal', <String>['shoegaze']),
        _artist('Fixture Five', <String>['indie rock', 'shoegaze']),
        _artist('Sample Rate', <String>['synthwave']),
        _artist('Dry Run', <String>['r&b']),
      ],
      SpotifyTimeRange.mediumTerm: <SpotifyArtist>[
        _artist('Mock Orchestra', <String>['chamber pop']),
      ],
      SpotifyTimeRange.longTerm: <SpotifyArtist>[
        _artist('Null Island', <String>['ambient']),
      ],
    };

/// Liked songs, newest first, a few a month back to before the chart.
List<SpotifyTrack> _likedSongs() => <SpotifyTrack>[
  for (int i = 0; i < 40; i++)
    _track(
      'Liked $i',
      artist: 'The Placeholders',
      released: '2020',
      addedAt: _now.subtract(Duration(days: i * 11 + i % 4)).toUtc(),
    ),
];

void main() {
  late FakeHaptics haptics;
  late FakeSpotifyStats stats;
  late FakeSpotifyLibrary library;

  setUp(() {
    haptics = FakeHaptics();
    stats = FakeSpotifyStats(
      tracks: <SpotifyTimeRange, List<SpotifyTrack>>{
        SpotifyTimeRange.shortTerm: _topTracks('Recent', 20),
        SpotifyTimeRange.mediumTerm: _topTracks('Half', 3),
        SpotifyTimeRange.longTerm: <SpotifyTrack>[
          ..._topTracks('Recent', 5),
          ..._topTracks('Year', 15),
        ],
      },
      artists: _artists,
    );
    library = FakeSpotifyLibrary(savedTrackList: _likedSongs());
  });

  /// Starts the app and opens Main → Stats → Charts.
  Future<void> openCharts(
    WidgetTester tester, {
    Phone phone = iPhone17Pro,
    double devicePixelRatio = 3,
    bool withSpotify = true,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    await tester.pumpWidget(
      RotorApp(
        haptics: haptics,
        playback: FakePlayback(),
        spotify: withSpotify
            ? fakeSpotify(stats: stats, library: library, clock: () => _now)
            : null,
      ),
    );
    await tester.pumpAndSettle();
    // Stats is the third item of the main menu, and Charts its fourth row.
    await turnWheel(tester, 2);
    await pressCenter(tester);
    await turnWheel(tester, 3);
    await pressCenter(tester);
    expect(_title(tester), 'Charts');
  }

  /// From Charts, opens the chart at [index].
  Future<void> openChart(WidgetTester tester, int index) async {
    final int selected = tester
        .state<ListScreenState>(find.byType(ListScreen))
        .selectedIndex;
    await turnWheel(tester, index - selected);
    await pressCenter(tester);
  }

  int indexOf(String title) =>
      StatsCharts.all.indexWhere((StatsChart chart) => chart.title == title);

  test('Stats has a Charts row listing every chart', () {
    final ListItem row = StatsMenu.items.firstWhere(
      (ListItem item) => item.title == 'Charts',
    );
    expect(row.opens, same(StatsCharts.menu));
    final List<ListItem> items = StatsCharts.menu.items!;
    expect(items.map((ListItem item) => item.title), <String>[
      'Top Genres',
      'Musical Age',
      'Artist Share',
      'Song Lengths',
      'Explicit',
      'Fresh vs Familiar',
      'Library Growth',
    ]);
    for (int i = 0; i < items.length; i++) {
      final ChartSpec spec = items[i].opens! as ChartSpec;
      expect(spec.index, i);
      expect(spec.charts, same(StatsCharts.all));
      expect(spec.title, items[i].title);
    }
  });

  test('time ranges cycle from 4 Weeks to 1 Year and back', () {
    expect(
      ChartScreen.nextRange(SpotifyTimeRange.shortTerm),
      SpotifyTimeRange.mediumTerm,
    );
    expect(
      ChartScreen.nextRange(SpotifyTimeRange.mediumTerm),
      SpotifyTimeRange.longTerm,
    );
    expect(
      ChartScreen.nextRange(SpotifyTimeRange.longTerm),
      SpotifyTimeRange.shortTerm,
    );
  });

  testWidgets('a chart shows its period, place and caption', (
    WidgetTester tester,
  ) async {
    await openCharts(tester);
    await openChart(tester, 0);

    expect(_title(tester), 'Top Genres');
    expect(_text(tester, ChartScreen.spanKey), '4 Weeks 1 of 7');
    expect(_caption(tester), 'Indie Pop leads with 52%');
  });

  testWidgets('the wheel moves between charts with a tick, stopping at the '
      'ends', (WidgetTester tester) async {
    await openCharts(tester);
    await openChart(tester, 0);
    final int before = haptics.ticks;

    await turnWheel(tester, 1);
    expect(_title(tester), 'Musical Age');
    expect(_chart(tester).index, 1);
    expect(haptics.ticks, before + 1);

    await turnWheel(tester, -1);
    expect(_title(tester), 'Top Genres');
    // Past the first chart: nothing moves, and nothing ticks.
    await turnWheel(tester, -1);
    expect(_title(tester), 'Top Genres');
    expect(haptics.ticks, before + 2);

    await turnWheel(tester, StatsCharts.all.length + 2);
    expect(_title(tester), 'Library Growth');
    expect(_text(tester, ChartScreen.spanKey), 'Last 12 Months 7 of 7');
  });

  testWidgets('the center button cycles the time range and keeps it across '
      'charts', (WidgetTester tester) async {
    await openCharts(tester);
    await openChart(tester, indexOf('Top Genres'));
    final int before = haptics.ticks;

    await pressCenter(tester);
    expect(_chart(tester).range, SpotifyTimeRange.mediumTerm);
    expect(_text(tester, ChartScreen.spanKey), '6 Months 1 of 7');
    expect(_caption(tester), 'Chamber Pop leads with 100%');
    expect(haptics.ticks, before + 1);

    await pressCenter(tester);
    expect(_text(tester, ChartScreen.spanKey), '1 Year 1 of 7');
    expect(_caption(tester), 'Ambient leads with 100%');

    await turnWheel(tester, 1);
    expect(_title(tester), 'Musical Age');
    expect(_chart(tester).range, SpotifyTimeRange.longTerm);

    await pressCenter(tester);
    expect(_chart(tester).range, SpotifyTimeRange.shortTerm);
    expect(stats.loads, contains('topTracks long_term 0'));
  });

  testWidgets('the center button does nothing on a chart with a fixed span', (
    WidgetTester tester,
  ) async {
    await openCharts(tester);
    await openChart(tester, indexOf('Library Growth'));
    final int before = haptics.ticks;

    await pressCenter(tester);
    expect(_chart(tester).range, SpotifyTimeRange.shortTerm);
    expect(_text(tester, ChartScreen.spanKey), 'Last 12 Months 7 of 7');
    expect(haptics.ticks, before);
  });

  testWidgets('MENU goes back to the Charts list', (WidgetTester tester) async {
    await openCharts(tester);
    await openChart(tester, 2);
    await turnWheel(tester, 1);

    await pressMenu(tester);
    expect(_title(tester), 'Charts');
    expect(find.byType(ChartScreen), findsNothing);
  });

  testWidgets('each chart shows its data from the fake lists', (
    WidgetTester tester,
  ) async {
    await openCharts(tester);
    await openChart(tester, 0);
    final List<String> captions = <String>[];
    for (int i = 0; i < StatsCharts.all.length; i++) {
      captions.add(_caption(tester));
      await turnWheel(tester, 1);
    }
    expect(captions, <String>[
      'Indie Pop leads with 52%',
      'Mostly 2010s: 11 of 20 songs',
      'Top 5 artists: 90% of top songs',
      'Mostly 2–3 min: 6 · Longest 6:49',
      '7 of 20 top songs are explicit',
      '15 of 20 aren’t in your 1 Year tops',
      'Most in November: 3 of 33 songs',
    ]);
  });

  testWidgets('Library Growth loads liked songs until a page reaches past '
      'the first month', (WidgetTester tester) async {
    library = FakeSpotifyLibrary(savedTrackList: _likedSongs(), pageSize: 10);
    await openCharts(tester);
    await openChart(tester, indexOf('Library Growth'));

    // 33 songs are in the 12 months: the fourth page reaches past them.
    expect(library.pagesLoaded['savedTracks'], 4);
    expect(_caption(tester), 'Most in November: 3 of 33 songs');
  });

  testWidgets('a chart without data says so in place of the chart', (
    WidgetTester tester,
  ) async {
    stats = FakeSpotifyStats();
    await openCharts(tester);
    await openChart(tester, 0);

    expect(_message(tester), 'Spotify sent no genres for your top artists');
    expect(find.byKey(ChartScreen.captionKey), findsNothing);
    await turnWheel(tester, 1);
    expect(_message(tester), 'No release dates for these songs');
  });

  testWidgets('a chart shows Loading… and then the Spotify error', (
    WidgetTester tester,
  ) async {
    await openCharts(tester);
    stats.error = const SpotifyApiFailed(503);
    await openChart(tester, indexOf('Musical Age'));

    expect(_message(tester), const SpotifyApiFailed(503).message);
  });

  testWidgets('without Spotify, a chart says it is not logged in', (
    WidgetTester tester,
  ) async {
    usePhone(tester, iPhone17Pro);
    await tester.pumpWidget(
      RotorApp(
        haptics: haptics,
        playback: FakePlayback(),
        root: ListSpec(
          title: 'Test',
          items: <ListItem>[
            ListItem(
              title: 'Chart',
              opens: ChartSpec(charts: StatsCharts.all),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await pressCenter(tester);

    expect(_message(tester), SpotifyMenus.noSpotifyMessage);
  });

  testWidgets('a screen reader reads every bar of the chart', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await openCharts(tester);
    await openChart(tester, indexOf('Explicit'));

    expect(
      find.bySemanticsLabel(
        'Explicit, 4 Weeks. Explicit: 35%, Clean: 65%. '
        '7 of 20 top songs are explicit',
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  group('golden', () {
    useThresholdGoldenComparator();

    testWidgets(
      'Classic Top Genres on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await openCharts(tester, devicePixelRatio: 2);
        await openChart(tester, indexOf('Top Genres'));

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/top_genres_iphone_17_pro_402x874.png'),
        );
      },
    );

    testWidgets(
      'Classic Musical Age on a small phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await openCharts(tester, phone: smallPhone, devicePixelRatio: 2);
        await openChart(tester, indexOf('Musical Age'));

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/musical_age_small_375x667.png'),
        );
      },
    );

    testWidgets(
      'Classic Fresh vs Familiar on a narrow phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await openCharts(tester, phone: narrowPhone, devicePixelRatio: 2);
        await openChart(tester, indexOf('Fresh vs Familiar'));

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/fresh_vs_familiar_narrow_320x568.png'),
        );
      },
    );
  });
}
