import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/settings/settings_store.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/stats/stats_menu.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/fake_spotify_stats.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

int _selected(WidgetTester tester) =>
    tester.state<ListScreenState>(find.byType(ListScreen)).selectedIndex;

List<ListRow> _rows(WidgetTester tester) =>
    tester.widgetList<ListRow>(find.byType(ListRow)).toList();

List<String> _titles(WidgetTester tester) =>
    _rows(tester).map((ListRow row) => row.item.title).toList();

List<String?> _details(WidgetTester tester) =>
    _rows(tester).map((ListRow row) => row.item.detail).toList();

final DateTime _now = DateTime.utc(2026, 11, 29, 12);

final SpotifyAlbum _album = SpotifyAlbum(
  id: 'alb1',
  uri: 'spotify:album:alb1',
  name: 'Mock Sessions',
  artists: <SpotifyArtist>[fakeArtist('Runner Up')],
  releaseDate: '2024-03-01',
);

void main() {
  late FakeHaptics haptics;
  late FakeSpotifyAuth auth;
  // The fake time: Recently Played times and the retry gap read it.
  late DateTime now;
  RotorSpotify? spotify;
  late FakeSpotifyStats stats;
  late FakePlayback playback;

  final List<SpotifyTrack> tracks = <SpotifyTrack>[
    fakeTrack('Fixture Anthem', artist: 'The Placeholders'),
    fakeTrack('Second Favorite', artist: 'Mock Orchestra'),
    fakeTrack('Third Wheel', artist: 'Test Signal'),
  ];

  setUp(() {
    haptics = FakeHaptics();
    auth = FakeSpotifyAuth(loggedIn: true);
    now = _now;
    spotify = null;
    playback = FakePlayback();
    stats = FakeSpotifyStats(
      tracks: <SpotifyTimeRange, List<SpotifyTrack>>{
        SpotifyTimeRange.shortTerm: tracks,
        SpotifyTimeRange.mediumTerm: tracks.reversed.toList(),
        SpotifyTimeRange.longTerm: <SpotifyTrack>[tracks[1]],
      },
      artists: <SpotifyTimeRange, List<SpotifyArtist>>{
        SpotifyTimeRange.shortTerm: <SpotifyArtist>[fakeArtist('Recent Fave')],
        SpotifyTimeRange.mediumTerm: <SpotifyArtist>[
          fakeArtist('Half Year'),
          fakeArtist('Runner Up'),
        ],
        SpotifyTimeRange.longTerm: <SpotifyArtist>[
          fakeArtist('The Placeholders'),
          fakeArtist('Mock Orchestra'),
        ],
      },
      plays: <SpotifyPlay>[
        SpotifyPlay(track: tracks[0], playedAt: _now),
        SpotifyPlay(
          track: tracks[1],
          playedAt: _now.subtract(const Duration(minutes: 5)),
        ),
        SpotifyPlay(
          track: tracks[2],
          playedAt: _now.subtract(const Duration(hours: 2, minutes: 59)),
        ),
        SpotifyPlay(
          track: tracks[0],
          playedAt: _now.subtract(const Duration(days: 3)),
        ),
      ],
    );
  });

  /// Starts the app with a fake Spotify (or none, without [withSpotify]) and
  /// opens Main → Stats.
  Future<void> openStats(
    WidgetTester tester, {
    bool withSpotify = true,
    Phone phone = iPhone17Pro,
    double devicePixelRatio = 3,
    RotorSettings? settings,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    await tester.pumpWidget(
      RotorApp(
        settings: settings,
        haptics: haptics,
        playback: playback,
        spotify: withSpotify
            ? spotify = fakeSpotify(
                auth: auth,
                stats: stats,
                library: FakeSpotifyLibrary(
                  artistAlbumLists: <String, List<SpotifyAlbum>>{
                    'Runner Up': <SpotifyAlbum>[_album],
                  },
                ),
                clock: () => now,
              )
            : null,
      ),
    );
    await tester.pumpAndSettle();
    // Stats is the third item of the main menu.
    await turnWheel(tester, 2);
    await pressCenter(tester);
    expect(_title(tester), 'Stats');
  }

  /// From Stats, opens the row at [index].
  Future<void> open(WidgetTester tester, int index) async {
    await turnWheel(tester, index - _selected(tester));
    await pressCenter(tester);
  }

  test('Stats is in the main menu', () {
    final ListItem item = MenuTree.mainItems.firstWhere(
      (ListItem item) => item.title == 'Stats',
    );
    expect(item.opens, same(StatsMenu.stats));
  });

  testWidgets('logged in, Stats lists its menus', (WidgetTester tester) async {
    await openStats(tester);

    expect(_titles(tester), <String>[
      'Top Tracks',
      'Top Artists',
      'Recently Played',
      'History',
      'Charts',
    ]);
    expect(
      _rows(tester).map((ListRow row) => row.item.showsChevron),
      everyElement(isTrue),
    );
  });

  testWidgets('Top Tracks and Top Artists each have three time ranges', (
    WidgetTester tester,
  ) async {
    await openStats(tester);
    for (final int index in <int>[0, 1]) {
      await open(tester, index);
      expect(_titles(tester), <String>['4 Weeks', '6 Months', '1 Year']);
      await pressMenu(tester);
    }
  });

  testWidgets('a top tracks list shows the rank and the artists', (
    WidgetTester tester,
  ) async {
    await openStats(tester);
    await open(tester, 0);
    await open(tester, 0);

    expect(_title(tester), 'Top Tracks · 4 Weeks');
    expect(stats.loads, <String>['topTracks short_term 0']);
    expect(_titles(tester), <String>[
      '1. Fixture Anthem',
      '2. Second Favorite',
      '3. Third Wheel',
    ]);
    expect(_details(tester), <String>[
      'The Placeholders',
      'Mock Orchestra',
      'Test Signal',
    ]);
    // Songs play on select, like elsewhere: no chevron.
    expect(
      _rows(tester).map((ListRow row) => row.item.showsChevron),
      everyElement(isFalse),
    );

    await pressMenu(tester);
    await open(tester, 1);
    expect(_title(tester), 'Top Tracks · 6 Months');
    expect(_titles(tester).first, '1. Third Wheel');

    await pressMenu(tester);
    await open(tester, 2);
    expect(_title(tester), 'Top Tracks · 1 Year');
    expect(_titles(tester), <String>['1. Second Favorite']);
    expect(stats.loads.last, 'topTracks long_term 0');
  });

  testWidgets('a ranked list\'s title fits a narrow phone with Large Text', (
    WidgetTester tester,
  ) async {
    await openStats(
      tester,
      phone: narrowPhone,
      settings: RotorSettings(
        MemorySettingsStore(<String, bool>{'large_text': true}),
      ),
    );
    for (final int menu in <int>[0, 1]) {
      await open(tester, menu);
      for (final SpotifyTimeRange range in SpotifyTimeRange.values) {
        await open(tester, range.index);
        final String title = StatsMenu.rangeTitle(
          menu == 0 ? 'Top Tracks' : 'Top Artists',
          range,
        );
        expect(_title(tester), title);
        final RenderParagraph text = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: find.byType(TitleBar),
            matching: find.text(title),
          ),
        );
        expect(text.didExceedMaxLines, isFalse, reason: title);
        await pressMenu(tester);
      }
      await pressMenu(tester);
    }
  });

  testWidgets('a top artists list shows the rank', (WidgetTester tester) async {
    await openStats(tester);
    await open(tester, 1);
    await open(tester, 2);

    expect(_title(tester), 'Top Artists · 1 Year');
    expect(stats.loads, <String>['topArtists long_term 0']);
    expect(_titles(tester), <String>[
      '1. The Placeholders',
      '2. Mock Orchestra',
    ]);
    expect(_details(tester), <String?>[null, null]);
  });

  testWidgets('a top track plays the list in order from it', (
    WidgetTester tester,
  ) async {
    await openStats(tester);
    await open(tester, 0);
    await open(tester, 1);
    final int ticks = haptics.ticks;

    // 6 Months is reversed: its second row is 'Second Favorite'.
    await open(tester, 1);

    expect(playback.requests, <PlayRequest>[
      const PlayRequest.trackList(<String>[
        'spotify:track:Third Wheel',
        'spotify:track:Second Favorite',
        'spotify:track:Fixture Anthem',
      ], index: 1),
    ]);
    // Now Playing opens once it starts.
    expect(_title(tester), 'Now Playing');
    expect(haptics.ticks, ticks + 1);
  });

  testWidgets('a recently played song plays the list in order from it', (
    WidgetTester tester,
  ) async {
    await openStats(tester);
    await open(tester, 2);

    await open(tester, 2);

    // Every play, repeats included, as the list shows them.
    expect(playback.requests, <PlayRequest>[
      const PlayRequest.trackList(<String>[
        'spotify:track:Fixture Anthem',
        'spotify:track:Second Favorite',
        'spotify:track:Third Wheel',
        'spotify:track:Fixture Anthem',
      ], index: 2),
    ]);
    expect(_title(tester), 'Now Playing');
  });

  testWidgets('a failed play stays on the list', (WidgetTester tester) async {
    await openStats(tester);
    await open(tester, 0);
    await open(tester, 0);
    playback.error = const ConnectionFailed();

    await open(tester, 2);

    expect(playback.requests, <PlayRequest>[
      const PlayRequest.trackList(<String>[
        'spotify:track:Fixture Anthem',
        'spotify:track:Second Favorite',
        'spotify:track:Third Wheel',
      ], index: 2),
    ]);
    expect(_title(tester), 'Top Tracks · 4 Weeks');
    expect(_selected(tester), 2);
    expect(find.text(const ConnectionFailed().message), findsOneWidget);
  });

  testWidgets('a top artist opens their albums, like Music → Artists', (
    WidgetTester tester,
  ) async {
    await openStats(tester);
    await open(tester, 1);
    await open(tester, 1);
    expect(_title(tester), 'Top Artists · 6 Months');
    expect(_titles(tester), <String>['1. Half Year', '2. Runner Up']);
    expect(
      _rows(tester).map((ListRow row) => row.item.showsChevron),
      everyElement(isTrue),
    );

    await open(tester, 1);

    expect(_title(tester), 'Runner Up');
    // All Albums, below Shuffle.
    await open(tester, 2);
    expect(_titles(tester), <String>['Mock Sessions']);
    expect(_details(tester), <String>['2024']);
    expect(playback.requests, isEmpty);
  });

  testWidgets('Recently Played shows how long ago each song played', (
    WidgetTester tester,
  ) async {
    await openStats(tester);
    await open(tester, 2);

    expect(_title(tester), 'Recently Played');
    expect(stats.loads, <String>['recentlyPlayed']);
    expect(_titles(tester), <String>[
      'Fixture Anthem',
      'Second Favorite',
      'Third Wheel',
      'Fixture Anthem',
    ]);
    // Only the time, so the title keeps most of the row, and two plays of
    // one title tell apart.
    expect(_details(tester), <String>['Now', '5m ago', '2h ago', '3d ago']);
    // A screen reader still hears the artists after the time.
    expect(_rows(tester).map((ListRow row) => row.item.spokenDetail), <String>[
      'Now, The Placeholders',
      '5m ago, Mock Orchestra',
      '2h ago, Test Signal',
      '3d ago, The Placeholders',
    ]);
    final SemanticsHandle semantics = tester.ensureSemantics();
    await tester.pump();
    expect(
      find.bySemanticsLabel(RegExp('5m ago, Mock Orchestra')),
      findsWidgets,
    );
    semantics.dispose();
  });

  testWidgets('Recently Played says Loading… until its first rows arrive', (
    WidgetTester tester,
  ) async {
    await openStats(tester);
    stats.gate = Completer<void>();
    await open(tester, 2);

    expect(_title(tester), 'Recently Played');
    expect(find.byType(ListRow), findsNothing);
    expect(find.text(ListScreen.loadingMessage), findsOneWidget);

    stats.gate!.complete();
    await tester.pumpAndSettle();

    expect(_titles(tester).first, 'Fixture Anthem');
    expect(find.text(ListScreen.loadingMessage), findsNothing);
  });

  testWidgets('a long top list loads the next page as the highlight nears it', (
    WidgetTester tester,
  ) async {
    stats = FakeSpotifyStats(
      tracks: <SpotifyTimeRange, List<SpotifyTrack>>{
        SpotifyTimeRange.shortTerm: <SpotifyTrack>[
          for (int i = 1; i <= 90; i++) fakeTrack('Song $i'),
        ],
      },
      pageSize: 30,
    );
    await openStats(tester);
    await open(tester, 0);
    await open(tester, 0);
    // The first screenful needs only the first page.
    expect(stats.loads, <String>['topTracks short_term 0']);

    await turnWheel(tester, 15);
    expect(stats.loads, contains('topTracks short_term 30'));
    await turnWheel(tester, 40);
    expect(stats.loads.last, 'topTracks short_term 60');
    expect(_selected(tester), 55);
    expect(find.text('56. Song 56'), findsOneWidget);
  });

  testWidgets('a failed list shows the Spotify message and retries on a turn', (
    WidgetTester tester,
  ) async {
    stats.error = const SpotifyRateLimited();
    await openStats(tester);
    await open(tester, 1);
    await open(tester, 0);

    expect(find.text(const SpotifyRateLimited().message), findsOneWidget);
    expect(stats.loads, hasLength(1));

    // Within the retry gap, a turn past the end doesn't ask Spotify again.
    stats.error = null;
    await turnWheel(tester, 1);
    expect(stats.loads, hasLength(1));

    now = now.add(const Duration(seconds: 3));
    await turnWheel(tester, 1);
    expect(stats.loads, hasLength(2));
    expect(_titles(tester), <String>['1. Recent Fave']);
  });

  testWidgets('top lists are kept, but Recently Played loads each time', (
    WidgetTester tester,
  ) async {
    await openStats(tester);
    await open(tester, 0);
    await open(tester, 0);
    await pressMenu(tester);
    await open(tester, 0);
    expect(stats.loads, <String>['topTracks short_term 0']);
    expect(_titles(tester).first, '1. Fixture Anthem');

    await pressMenu(tester);
    await pressMenu(tester);
    await open(tester, 2);
    await pressMenu(tester);
    await open(tester, 2);
    expect(
      stats.loads.where((String load) => load == 'recentlyPlayed'),
      hasLength(2),
    );
  });

  testWidgets('logging out and in again loads the top lists again', (
    WidgetTester tester,
  ) async {
    await openStats(tester);
    await open(tester, 0);
    await open(tester, 0);
    await pressMenu(tester);
    await pressMenu(tester);
    expect(stats.loads, <String>['topTracks short_term 0']);

    await spotify!.account.logOut();
    await tester.pumpAndSettle();
    expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);

    await pressCenter(tester);
    await open(tester, 0);
    await open(tester, 0);
    expect(stats.loads, <String>[
      'topTracks short_term 0',
      'topTracks short_term 0',
    ]);
  });

  testWidgets('logging out while Recently Played loads shows the login ended', (
    WidgetTester tester,
  ) async {
    await openStats(tester);
    stats.gate = Completer<void>();
    await open(tester, 2);
    expect(_title(tester), 'Recently Played');
    expect(stats.loads, <String>['recentlyPlayed']);
    expect(find.byType(ListRow), findsNothing);

    await spotify!.account.logOut();
    await tester.pumpAndSettle();

    // The cancelled list says the login ended, instead of loading forever.
    expect(_title(tester), 'Recently Played');
    expect(find.text(const SpotifyNotLoggedIn().message), findsOneWidget);
    expect(find.text(ListScreen.loadingMessage), findsNothing);

    // The load that was on its way is dropped, and nothing loads again.
    stats.gate!.complete();
    await tester.pumpAndSettle();
    await turnWheel(tester, 2);
    expect(find.byType(ListRow), findsNothing);
    expect(stats.loads, <String>['recentlyPlayed']);
  });

  testWidgets('a lost login switches Stats to logged out', (
    WidgetTester tester,
  ) async {
    await openStats(tester);
    auth.loggedIn = false;
    stats.error = const SpotifySessionExpired();
    await open(tester, 2);
    expect(find.text(const SpotifySessionExpired().message), findsOneWidget);

    await pressMenu(tester);
    expect(_title(tester), 'Stats');
    expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
  });

  group('logged out', () {
    setUp(() => auth.loggedIn = false);

    testWidgets('Stats shows a Log in row that logs in', (
      WidgetTester tester,
    ) async {
      await openStats(tester);

      expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
      expect(_rows(tester).single.item.showsChevron, isFalse);
      expect(stats.loads, isEmpty);

      await pressCenter(tester);

      expect(auth.logInCalls, 1);
      expect(_title(tester), 'Stats');
      expect(_titles(tester), <String>[
        'Top Tracks',
        'Top Artists',
        'Recently Played',
        'History',
        'Charts',
      ]);
      expect(_selected(tester), 0);
    });

    testWidgets('a failed login shows why below the row', (
      WidgetTester tester,
    ) async {
      auth.logInError = const SpotifyLoginCancelled();
      await openStats(tester);

      await pressCenter(tester);

      expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
      expect(find.text(const SpotifyLoginCancelled().message), findsOneWidget);

      // Turning past the row doesn't log in again; the center button does.
      await turnWheel(tester, 2);
      expect(auth.logInCalls, 1);
      await pressCenter(tester);
      expect(auth.logInCalls, 2);
      expect(_titles(tester).first, 'Top Tracks');
      expect(find.text(const SpotifyLoginCancelled().message), findsNothing);
    });

    testWidgets('without Spotify, the Log in row does nothing', (
      WidgetTester tester,
    ) async {
      await openStats(tester, withSpotify: false);

      expect(_titles(tester), <String>[SpotifyMenus.logInTitle]);
      await pressCenter(tester);
      expect(_title(tester), 'Stats');
      expect(auth.logInCalls, 0);
    });
  });

  group('golden', () {
    useThresholdGoldenComparator();

    testWidgets(
      'Classic Top Tracks list on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        stats = FakeSpotifyStats(
          tracks: <SpotifyTimeRange, List<SpotifyTrack>>{
            SpotifyTimeRange.shortTerm: <SpotifyTrack>[
              ...tracks,
              fakeTrack(
                'A Song With a Very Long Title Indeed',
                artist: 'An Artist With an Even Longer Name',
              ),
              for (int i = 5; i <= 30; i++)
                fakeTrack('Song $i', artist: 'Artist $i'),
            ],
          },
        );
        await openStats(tester, devicePixelRatio: 2);
        await open(tester, 0);
        await open(tester, 0);
        await turnWheel(tester, 3);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile(
            'goldens/stats_top_tracks_iphone_17_pro_402x874.png',
          ),
        );
      },
    );

    testWidgets(
      'Classic Recently Played on a small phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await openStats(tester, phone: smallPhone, devicePixelRatio: 2);
        await open(tester, 2);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/stats_recently_played_small_375x667.png'),
        );
      },
    );

    testWidgets(
      'Classic Stats logged out after a failed login on a small phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        auth
          ..loggedIn = false
          ..logInError = const SpotifyLoginCancelled();
        await openStats(tester, phone: smallPhone, devicePixelRatio: 2);
        await pressCenter(tester);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/stats_logged_out_small_375x667.png'),
        );
      },
    );
  });

  test('timeAgo is short', () {
    String ago(Duration age) => StatsMenu.timeAgo(_now.subtract(age), _now);
    expect(ago(Duration.zero), 'Now');
    expect(ago(const Duration(seconds: 59)), 'Now');
    expect(ago(const Duration(minutes: -3)), 'Now');
    expect(ago(const Duration(minutes: 1)), '1m ago');
    expect(ago(const Duration(minutes: 59)), '59m ago');
    expect(ago(const Duration(hours: 1)), '1h ago');
    expect(ago(const Duration(hours: 23, minutes: 59)), '23h ago');
    expect(ago(const Duration(days: 1)), '1d ago');
    expect(ago(const Duration(days: 6)), '6d ago');
    expect(ago(const Duration(days: 7)), '1w ago');
    expect(ago(const Duration(days: 30)), '4w ago');
    // A local now against a UTC play time compares the instants.
    final DateTime localNow = DateTime(2026, 11, 29, 9);
    expect(
      StatsMenu.timeAgo(
        localNow.toUtc().subtract(const Duration(hours: 2)),
        localNow,
      ),
      '2h ago',
    );
  });
}
