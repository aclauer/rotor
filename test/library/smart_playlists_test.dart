import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/smart_playlists.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';
import 'package:rotor/src/stats/stats_menu.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/fake_spotify_stats.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

int _selected(WidgetTester tester) =>
    tester.state<ListScreenState>(find.byType(ListScreen).last).selectedIndex;

List<ListRow> _rows(WidgetTester tester) =>
    tester.widgetList<ListRow>(find.byType(ListRow)).toList();

List<String> _titles(WidgetTester tester) =>
    _rows(tester).map((ListRow row) => row.item.title).toList();

String? _status(WidgetTester tester) {
  final Finder status = find.byKey(ListScreen.statusKey);
  return status.evaluate().isEmpty ? null : tester.widget<Text>(status).data;
}

/// The time the widget tests run at.
final DateTime _now = DateTime.utc(2026, 6, 15, 12);

SpotifyTrack _liked(String name, DateTime addedAt) => SpotifyTrack(
  id: name,
  uri: 'spotify:track:$name',
  name: name,
  duration: const Duration(minutes: 3),
  artists: <SpotifyArtist>[fakeArtist('Artist $name')],
  addedAt: addedAt,
);

SpotifyPlay _play(String name, DateTime playedAt) =>
    SpotifyPlay(track: fakeTrack(name), playedAt: playedAt);

SpotifyPlaylist _playlist(String name) => SpotifyPlaylist(
  id: name,
  uri: 'spotify:playlist:$name',
  name: name,
  ownerId: 'me',
  totalItems: 0,
);

/// Liked songs, newest first, as Spotify sends them.
final List<SpotifyTrack> _likedSongs = <SpotifyTrack>[
  _liked('Today', _now),
  _liked('Last Week', _now.subtract(const Duration(days: 7))),
  _liked('Edge', _now.subtract(SmartPlaylists.recentlyAddedPeriod)),
  _liked(
    'Just Before',
    _now.subtract(
      SmartPlaylists.recentlyAddedPeriod + const Duration(seconds: 1),
    ),
  ),
  _liked('March', DateTime.utc(2026, 3, 1)),
  _liked('New Year', SmartPlaylists.likedThisYearSince(_now)),
  _liked(
    'Last Year',
    SmartPlaylists.likedThisYearSince(_now)
        .subtract(const Duration(seconds: 1)),
  ),
  _liked('Long Ago', DateTime.utc(2020)),
  _liked('Older', DateTime.utc(2019)),
];

void main() {
  test('a page the list doesn\'t need can fail without an error', () async {
    int pages = 0;
    final CachedList<int> list = CachedList<int>(
      () async => SpotifyPage<int>(
        items: const <int>[1, 2, 3],
        total: 6,
        next: () async {
          pages++;
          throw const SpotifyApiUnreachable('offline');
        },
      ),
    );
    await list.loadAtLeast(1);
    final DerivedListSource<int> source = DerivedListSource<int>(
      list,
      // Nothing to show, and no later page can change that.
      select: (List<int> loaded) => const <int>[],
      isEnough: (List<int> loaded) => loaded.isNotEmpty,
      row: (int item) => ListItem(title: '$item'),
      emptyMessage: 'No songs',
    );

    // Another screen asks the shared list for more.
    await expectLater(list.loadAtLeast(6), throwsA(isA<Exception>()));

    expect(pages, 1);
    expect(source.value.error, isNull);
    expect(source.value.isLoading, isFalse);
    expect(source.value.emptyMessage, 'No songs');
    source.dispose();
  });

  test('a ranked row keeps everything but its numbered title', () {
    void hold(BuildContext context) {}
    final ListItem row = ListItem(
      title: 'Hit',
      detail: 'Band',
      spokenDetail: 'By Band',
      onSelect: (_) {},
      onHold: hold,
    );
    final ListItem ranked = SmartPlaylists.rankedRow(
      SpotifyRanked<SpotifyTrack>(3, fakeTrack('Hit')),
      row,
    );
    expect(ranked.title, '3. Hit');
    expect(ranked.detail, 'Band');
    expect(ranked.spokenDetail, 'By Band');
    expect(ranked.onSelect, same(row.onSelect));
    expect(ranked.onHold, same(hold));
    expect(ranked.showsChevron, isFalse);
    expect(
      const ListItem(
        title: 'Play',
        startsPlayback: true,
      ).copyWith(title: 'Again').startsPlayback,
      isTrue,
    );
  });

  group('date filters', () {
    test('Recently Added starts exactly 30 days before now', () {
      final DateTime now = DateTime.utc(2026, 3, 30, 1, 30);
      expect(
        SmartPlaylists.recentlyAddedSince(now),
        DateTime.utc(2026, 2, 28, 1, 30),
      );
    });

    test('Recently Added is the same instant in any time zone', () {
      final DateTime instant = DateTime.utc(2026, 11, 1, 8);
      expect(
        SmartPlaylists.recentlyAddedSince(instant.toLocal()),
        SmartPlaylists.recentlyAddedSince(instant),
      );
      expect(SmartPlaylists.recentlyAddedSince(instant).isUtc, isTrue);
    });

    test('Liked This Year starts at local midnight on January 1', () {
      final DateTime start = DateTime(2026).toUtc();
      // The year is the phone's, however the time is given.
      for (final DateTime now in <DateTime>[
        DateTime(2026),
        DateTime(2026).toUtc(),
        DateTime(2026, 6, 15, 12),
        DateTime(2026, 12, 31, 23, 59, 59),
        DateTime(2026, 12, 31, 23, 59, 59).toUtc(),
      ]) {
        expect(SmartPlaylists.likedThisYearSince(now), start, reason: '$now');
      }
      expect(
        SmartPlaylists.likedThisYearSince(
          DateTime(2026).subtract(const Duration(seconds: 1)),
        ),
        DateTime(2025).toUtc(),
      );
    });

    test('a song saved at the start is in, a moment before is out', () {
      final DateTime since = DateTime.utc(2026);
      final List<SpotifyTrack> tracks = <SpotifyTrack>[
        _liked('After', since.add(const Duration(milliseconds: 1))),
        _liked('At', since),
        _liked('Before', since.subtract(const Duration(milliseconds: 1))),
        fakeTrack('Unknown'),
      ];

      expect(
        SmartPlaylists.likedSince(
          tracks,
          since,
        ).map((SpotifyTrack track) => track.name),
        <String>['After', 'At'],
      );
    });

    test('save times compare as instants, whatever their time zone', () {
      final DateTime since = DateTime.utc(2026, 1, 1, 8);
      final List<SpotifyTrack> tracks = <SpotifyTrack>[
        _liked('Same instant, local', since.toLocal()),
        _liked(
          'Earlier, local',
          since.subtract(const Duration(minutes: 1)).toLocal(),
        ),
      ];

      expect(
        SmartPlaylists.likedSince(
          tracks,
          since,
        ).map((SpotifyTrack track) => track.name),
        <String>['Same instant, local'],
      );
    });
  });

  group('lists', () {
    test('recent plays keep each song once, at its latest play', () {
      final List<SpotifyPlay> plays = <SpotifyPlay>[
        _play('A', DateTime.utc(2026, 1, 1, 5)),
        _play('B', DateTime.utc(2026, 1, 1, 4)),
        _play('A', DateTime.utc(2026, 1, 1, 3)),
        _play('C', DateTime.utc(2026, 1, 1, 2)),
        _play('B', DateTime.utc(2026, 1, 1, 1)),
      ];

      final List<SpotifyPlay> unique = SmartPlaylists.uniquePlays(plays);

      expect(unique.map((SpotifyPlay play) => play.track.name), <String>[
        'A',
        'B',
        'C',
      ]);
      expect(unique.first.playedAt, DateTime.utc(2026, 1, 1, 5));
      expect(unique[1].playedAt, DateTime.utc(2026, 1, 1, 4));
    });

    test('Top 25 keeps Spotify\'s ranks 1 to 25', () {
      // Rank 2 was skipped, so 25 ranks leave 24 songs.
      final List<SpotifyRanked<SpotifyTrack>> ranked =
          <SpotifyRanked<SpotifyTrack>>[
            for (int rank = 1; rank <= 30; rank++)
              if (rank != 2)
                SpotifyRanked<SpotifyTrack>(rank, fakeTrack('$rank')),
          ];

      final List<SpotifyRanked<SpotifyTrack>> top = SmartPlaylists.topTracks(
        ranked,
      );

      expect(top, hasLength(24));
      expect(top.last.rank, 25);
    });
  });

  group('menus', () {
    late FakeSpotifyLibrary library;
    late FakeSpotifyStats stats;
    late FakePlayback playback;
    late DateTime now;
    late RotorSpotify spotify;

    Future<void> start(
      WidgetTester tester, {
      List<SpotifyTrack>? liked,
      List<SpotifyTrack> top = const <SpotifyTrack>[],
      List<SpotifyPlay> plays = const <SpotifyPlay>[],
      int pageSize = 2,
    }) async {
      usePhone(tester, iPhone17Pro);
      library = FakeSpotifyLibrary(
        pageSize: pageSize,
        playlistList: <SpotifyPlaylist>[_playlist('Road Trip')],
        savedTrackList: List<SpotifyTrack>.of(liked ?? _likedSongs),
      );
      stats = FakeSpotifyStats(
        tracks: <SpotifyTimeRange, List<SpotifyTrack>>{
          SpotifyTimeRange.shortTerm: top,
        },
        plays: plays,
      );
      playback = FakePlayback();
      now = _now;
      spotify = fakeSpotify(library: library, stats: stats, clock: () => now);
      await tester.pumpWidget(
        RotorApp(haptics: FakeHaptics(), playback: playback, spotify: spotify),
      );
      await tester.pumpAndSettle();
    }

    Future<void> open(WidgetTester tester, int index) async {
      await turnWheel(tester, index - _selected(tester));
      await pressCenter(tester);
    }

    /// Opens Music → Playlists, then the row at [index].
    Future<void> openPlaylist(WidgetTester tester, int index) async {
      await open(tester, 0);
      await open(tester, 0);
      await open(tester, index);
    }

    testWidgets('the smart playlists come before the user\'s playlists', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await open(tester, 0);
      await open(tester, 0);

      expect(_title(tester), 'Playlists');
      expect(_titles(tester), <String>[
        'Recently Added',
        'Top 25',
        'Recently Played',
        'Liked This Year',
        'Road Trip',
      ]);
      expect(
        _rows(tester).every((ListRow row) => row.item.showsChevron),
        isTrue,
      );
      // Nothing loads until a smart playlist opens.
      expect(library.calls['savedTracks'], isNull);
      expect(stats.loads, isEmpty);
    });

    testWidgets('a failed playlist list keeps the smart playlists', (
      WidgetTester tester,
    ) async {
      usePhone(tester, iPhone17Pro);
      library = FakeSpotifyLibrary(savedTrackList: _likedSongs);
      library.errors['playlists'] = const SpotifyApiUnreachable('offline');
      await tester.pumpWidget(
        RotorApp(
          haptics: FakeHaptics(),
          playback: FakePlayback(),
          spotify: fakeSpotify(library: library, clock: () => _now),
        ),
      );
      await tester.pumpAndSettle();
      await open(tester, 0);
      await open(tester, 0);

      expect(_titles(tester), hasLength(4));
      expect(_status(tester), 'offline');

      await open(tester, 0);
      expect(_title(tester), 'Recently Added');
    });

    testWidgets('Recently Added shows the last 30 days and stops loading', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await openPlaylist(tester, 0);

      expect(_title(tester), 'Recently Added');
      expect(_titles(tester), <String>['Today', 'Last Week', 'Edge']);
      expect(_status(tester), isNull);
      // Pages of 2: the second page reaches a song saved before the start.
      expect(library.pagesLoaded['savedTracks'], 2);
    });

    testWidgets('Liked This Year shows the songs saved since January 1', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await openPlaylist(tester, 3);

      expect(_title(tester), 'Liked This Year');
      expect(_titles(tester), <String>[
        'Today',
        'Last Week',
        'Edge',
        'Just Before',
        'March',
        'New Year',
      ]);
      expect(_status(tester), isNull);
      expect(library.pagesLoaded['savedTracks'], 4);
    });

    testWidgets('the liked smart playlists share the liked songs', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await openPlaylist(tester, 0);
      expect(library.pagesLoaded['savedTracks'], 2);

      // Liked This Year goes on from the pages already loaded.
      await pressMenu(tester);
      await open(tester, 3);
      expect(_titles(tester), hasLength(6));
      expect(library.pagesLoaded['savedTracks'], 4);

      // And Liked Songs shows them at once.
      await pressMenu(tester);
      await pressMenu(tester);
      library.gate = Completer<void>();
      await open(tester, 5);
      expect(_title(tester), 'Liked Songs');
      expect(_titles(tester).take(2), <String>['Today', 'Last Week']);
      library.gate!.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('an open liked smart playlist shows a song unliked', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await openPlaylist(tester, 0);
      expect(_titles(tester), <String>['Today', 'Last Week', 'Edge']);

      // The liked songs load again with as many songs as before.
      await spotify.setInLibrary('spotify:track:Last Week', saved: false);
      await tester.pumpAndSettle();

      expect(_titles(tester), <String>['Today', 'Edge']);
      // The rows hold the new songs, at their new places.
      await open(tester, 1);
      final PlayInContext request = playback.requests.single as PlayInContext;
      expect(request.trackUri, 'spotify:track:Edge');
      expect(request.index, 1);
      expect(request.queueUris[request.queueIndex], 'spotify:track:Edge');
    });

    testWidgets('a liked smart playlist opened after a like loads again', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await openPlaylist(tester, 0);
      expect(_titles(tester), <String>['Today', 'Last Week', 'Edge']);
      await pressMenu(tester);

      // Nothing shows the liked songs while the like changes them.
      await spotify.setInLibrary('spotify:track:Last Week', saved: false);
      await tester.pumpAndSettle();
      await open(tester, 0);

      expect(_title(tester), 'Recently Added');
      expect(_titles(tester), <String>['Today', 'Edge']);
    });

    testWidgets('a song plays Liked Songs from that song', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await openPlaylist(tester, 0);

      await open(tester, 1);

      expect(_title(tester), 'Now Playing');
      final PlayInContext request = playback.requests.single as PlayInContext;
      expect(request.contextUri, SpotifyMenus.likedSongsUri(fakeProfile.id));
      expect(
        request.alternativeContextUri,
        SpotifyMenus.likedSongsAlternativeUri,
      );
      expect(request.trackUri, 'spotify:track:Last Week');
      // Its place in Liked Songs, with the liked songs around it queued.
      expect(request.index, 1);
      expect(request.queueUris[request.queueIndex], 'spotify:track:Last Week');
      expect(request.queueUris.first, 'spotify:track:Today');
    });

    testWidgets('Top 25 shows the first 25 of the 4-week top tracks', (
      WidgetTester tester,
    ) async {
      await start(
        tester,
        top: <SpotifyTrack>[
          for (int i = 1; i <= 30; i++) fakeTrack('Hit $i', artist: 'Band'),
        ],
      );
      await openPlaylist(tester, 1);

      expect(_title(tester), 'Top 25');
      await turnWheel(tester, 40);
      expect(_selected(tester), 24);
      // Numbered by rank, as in Stats → Top Tracks.
      expect(_titles(tester).last, '25. Hit 25');
      expect(_status(tester), isNull);
      expect(stats.loads, <String>['topTracks short_term 0']);

      // The 25 shown, in order, from the song.
      await pressCenter(tester);
      expect(playback.requests, <PlayRequest>[
        PlayRequest.trackList(<String>[
          for (int i = 1; i <= 25; i++) 'spotify:track:Hit $i',
        ], index: 24),
      ]);
    });

    testWidgets('Top 25 shares the 4-week top tracks with Stats', (
      WidgetTester tester,
    ) async {
      await start(tester, top: <SpotifyTrack>[fakeTrack('Hit')]);
      await openPlaylist(tester, 1);
      expect(_titles(tester), <String>['1. Hit']);

      await pressMenu(tester);
      await pressMenu(tester);
      await pressMenu(tester);
      // Main → Stats → Top Tracks → 4 Weeks.
      await open(tester, 2);
      await open(tester, 0);
      await open(tester, 0);
      expect(
        _title(tester),
        StatsMenu.rangeTitle('Top Tracks', SpotifyTimeRange.shortTerm),
      );
      expect(_titles(tester), <String>['1. Hit']);
      expect(stats.loads, <String>['topTracks short_term 0']);
    });

    testWidgets('Recently Played shows each song once and plays it', (
      WidgetTester tester,
    ) async {
      await start(
        tester,
        plays: <SpotifyPlay>[
          _play('Again', _now),
          _play('Once', _now.subtract(const Duration(minutes: 5))),
          _play('Again', _now.subtract(const Duration(minutes: 10))),
        ],
      );
      await openPlaylist(tester, 2);

      expect(_title(tester), 'Recently Played');
      expect(_titles(tester), <String>['Again', 'Once']);

      // The songs shown, in order, from the song.
      await open(tester, 1);
      expect(playback.requests, <PlayRequest>[
        const PlayRequest.trackList(<String>[
          'spotify:track:Again',
          'spotify:track:Once',
        ], index: 1),
      ]);
    });

    testWidgets('an empty smart playlist shows an empty list', (
      WidgetTester tester,
    ) async {
      await start(
        tester,
        liked: <SpotifyTrack>[_liked('Long Ago', DateTime.utc(2020))],
      );
      await openPlaylist(tester, 0);

      expect(_title(tester), 'Recently Added');
      expect(_titles(tester), isEmpty);
      expect(_status(tester), isNull);

      await pressCenter(tester);
      expect(playback.requests, isEmpty);
      expect(_title(tester), 'Recently Added');
    });

    testWidgets('a smart playlist that fails shows the error and retries', (
      WidgetTester tester,
    ) async {
      await start(tester);
      library.errors['savedTracks'] = const SpotifyApiUnreachable('offline');
      await openPlaylist(tester, 0);

      expect(_titles(tester), isEmpty);
      expect(find.text('offline'), findsOneWidget);

      // Past the retry gap. The 30 days now start a moment later.
      library.errors.remove('savedTracks');
      now = _now.add(const Duration(seconds: 3));
      await pressMenu(tester);
      await open(tester, 0);
      expect(_titles(tester), isEmpty);
      // A turn past the end retries.
      await turnWheel(tester, 1);
      expect(_titles(tester), <String>['Today', 'Last Week']);
    });
  });
}
