import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/history/history_store.dart';
import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/library/album_of_the_day.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/shuffle_list.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

SpotifyAlbum _album(String id, {String artist = 'The Fakes', String? name}) =>
    SpotifyAlbum(
      id: id,
      uri: 'spotify:album:$id',
      name: name ?? 'Album $id',
      artists: <SpotifyArtist>[
        SpotifyArtist(id: artist, uri: 'spotify:artist:$artist', name: artist),
      ],
    );

/// The day of a local date, as the rules count days.
DateTime _day(int year, int month, int day) =>
    HistoryRules.dateOf(DateTime(year, month, day, 12).toUtc());

HistoryPlay _play(
  String track,
  DateTime localTime, {
  String? album,
  String? context,
  Duration duration = const Duration(minutes: 3),
}) => HistoryPlay(
  trackUri: 'spotify:track:$track',
  name: track,
  artists: const <String>['The Fakes'],
  album: album,
  contextUri: context,
  duration: duration,
  playedAt: localTime.toUtc(),
);

DayPick _pick(String id, {int? tracks = 2}) => DayPick(
  album: _album(id),
  lastTrackUri: 'spotify:track:$id-last',
  trackCount: tracks,
);

void main() {
  final List<SpotifyAlbum> albums = <SpotifyAlbum>[
    for (final String id in <String>['a', 'b', 'c', 'd', 'e']) _album(id),
  ];

  group('the pick', () {
    test('is the same all day, whatever the order of the albums', () {
      final DateTime day = _day(2026, 12, 10);
      final SpotifyAlbum? first = AlbumOfTheDayRules.pick(
        albums,
        day,
        const <HistoryPlay>[],
      );
      expect(first, isNotNull);
      expect(
        AlbumOfTheDayRules.pick(
          albums.reversed.toList(),
          day,
          const <HistoryPlay>[],
        )?.uri,
        first!.uri,
      );
      expect(AlbumOfTheDayRules.draw(day), AlbumOfTheDayRules.draw(day));
    });

    test('changes from day to day, over every album', () {
      final Set<String> picked = <String>{
        for (int d = 1; d <= 60; d++)
          AlbumOfTheDayRules.pick(
            albums,
            DateTime.utc(2026, 1, d),
            const <HistoryPlay>[],
          )!.uri,
      };
      expect(picked, hasLength(albums.length));
      for (int d = 1; d <= 60; d++) {
        final double draw = AlbumOfTheDayRules.draw(DateTime.utc(2026, 1, d));
        expect(draw, greaterThanOrEqualTo(0));
        expect(draw, lessThan(1));
      }
    });

    test('without albums there is none', () {
      expect(
        AlbumOfTheDayRules.pick(
          const <SpotifyAlbum>[],
          _day(2026, 12, 10),
          const <HistoryPlay>[],
        ),
        isNull,
      );
    });

    test('albums played lately weigh less', () {
      final DateTime day = _day(2026, 12, 10);
      expect(AlbumOfTheDayRules.weight(null, day), 1);
      final double today = AlbumOfTheDayRules.weight(day, day);
      final double yesterday = AlbumOfTheDayRules.weight(
        _day(2026, 12, 9),
        day,
      );
      final double lastWeek = AlbumOfTheDayRules.weight(_day(2026, 12, 4), day);
      expect(today, greaterThan(0));
      expect(today, lessThan(yesterday));
      expect(yesterday, lessThan(lastWeek));
      expect(lastWeek, lessThan(1));
    });

    test('a play counts for the album it played from', () {
      final SpotifyAlbum album = albums.first;
      final AlbumPlays played = AlbumPlays(<HistoryPlay>[
        _play('x', DateTime(2026, 12, 8, 9), context: album.uri),
        // From somewhere else, even with the album's name.
        _play(
          'y',
          DateTime(2026, 12, 10, 9),
          context: 'spotify:playlist:p',
          album: album.name,
        ),
      ]);
      expect(played.lastPlayed(album), _day(2026, 12, 8));
      expect(played.lastPlayed(albums[1]), isNull);
    });

    test('a play without a context counts by album name and artist', () {
      final SpotifyAlbum album = albums.first;
      final AlbumPlays played = AlbumPlays(<HistoryPlay>[
        _play('x', DateTime(2026, 12, 9, 9), album: album.name),
      ]);
      expect(played.lastPlayed(album), _day(2026, 12, 9));
      expect(played.lastPlayed(_album('z', artist: 'Others')), isNull);
    });

    test('same-named albums by one artist tell apart by context', () {
      final SpotifyAlbum first = _album('s1', name: 'Self-Titled');
      final SpotifyAlbum second = _album('s2', name: 'Self-Titled');
      final AlbumPlays played = AlbumPlays(<HistoryPlay>[
        _play(
          'x',
          DateTime(2026, 12, 9, 9),
          context: first.uri,
          album: 'Self-Titled',
        ),
      ]);
      expect(played.lastPlayed(first), _day(2026, 12, 9));
      expect(played.lastPlayed(second), isNull);
    });

    test('an album played the day before comes up less often', () {
      // Two albums; one was always played the day before.
      final List<SpotifyAlbum> two = albums.take(2).toList();
      int recent = 0;
      for (int d = 0; d < 365; d++) {
        final DateTime local = DateTime(2026, 1, 1 + d, 12);
        final DateTime day = HistoryRules.dateOf(local.toUtc());
        final SpotifyAlbum? pick = AlbumOfTheDayRules.pick(
          two,
          day,
          <HistoryPlay>[
            _play(
              'x',
              local.subtract(const Duration(days: 1)),
              context: two.first.uri,
            ),
          ],
        );
        if (pick!.uri == two.first.uri) {
          recent++;
        }
      }
      // Weighted 2/9 against 1: about 18% of the days.
      expect(recent, greaterThan(20));
      expect(recent, lessThan(120));
    });
  });

  group('the streak', () {
    final DateTime monday = _day(2026, 12, 7);
    final DateTime tuesday = _day(2026, 12, 8);
    final DateTime wednesday = _day(2026, 12, 9);

    final Map<DateTime, DayPick> picks = <DateTime, DayPick>{
      monday: _pick('a'),
      tuesday: _pick('b'),
      wednesday: _pick('c'),
    };

    test('a day counts when its album played to its last song', () {
      expect(
        AlbumOfTheDayRules.finishedDays(picks, <HistoryPlay>[
          _play(
            'a-first',
            DateTime(2026, 12, 7, 20),
            context: 'spotify:album:a',
          ),
          _play(
            'a-last',
            DateTime(2026, 12, 7, 20, 3),
            context: 'spotify:album:a',
          ),
          // Tuesday's last song, played on Wednesday, in its own session.
          _play('b-last', DateTime(2026, 12, 9, 9), context: 'spotify:album:b'),
          // Another day's album doesn't count.
          _play(
            'a-last',
            DateTime(2026, 12, 9, 10),
            context: 'spotify:album:a',
          ),
        ]),
        <DateTime>{monday},
      );
    });

    test('the closer shuffled in from somewhere else doesn\'t count', () {
      expect(
        AlbumOfTheDayRules.finishedDays(picks, <HistoryPlay>[
          _play(
            'a-last',
            DateTime(2026, 12, 7, 20),
            context: 'spotify:collection:tracks',
            album: 'Album a',
          ),
        ]),
        isEmpty,
      );
    });

    test('a shuffled album counts once most of it played', () {
      final Map<DateTime, DayPick> five = <DateTime, DayPick>{
        monday: _pick('a', tracks: 5),
      };
      // The last song comes first.
      final List<HistoryPlay> shuffled = <HistoryPlay>[
        for (final (int i, String song) in <String>[
          'a-last',
          'a-3',
          'a-1',
          'a-2',
        ].indexed)
          _play(
            song,
            DateTime(2026, 12, 7, 20, i * 3),
            context: 'spotify:album:a',
          ),
      ];
      expect(AlbumOfTheDayRules.finishedDays(five, shuffled.take(1)), isEmpty);
      expect(AlbumOfTheDayRules.finishedDays(five, shuffled.take(2)), isEmpty);
      expect(
        AlbumOfTheDayRules.finishedDays(five, shuffled.take(3)),
        <DateTime>{monday},
      );
      // Without the last song it isn't finished.
      expect(AlbumOfTheDayRules.finishedDays(five, shuffled.skip(1)), isEmpty);
    });

    test('a long break in the album doesn\'t lose the day', () {
      final Map<DateTime, DayPick> four = <DateTime, DayPick>{
        monday: _pick('a', tracks: 4),
      };
      Set<DateTime> finished(List<(String, DateTime)> plays) =>
          AlbumOfTheDayRules.finishedDays(four, <HistoryPlay>[
            for (final (String song, DateTime at) in plays)
              _play(song, at, context: 'spotify:album:a'),
          ]);
      final DateTime morning = DateTime(2026, 12, 7, 9);
      final DateTime evening = DateTime(2026, 12, 7, 20);
      expect(
        finished(<(String, DateTime)>[
          ('a-1', morning),
          ('a-2', morning.add(const Duration(minutes: 3))),
          ('a-3', evening),
          ('a-last', evening.add(const Duration(minutes: 3))),
        ]),
        <DateTime>{monday},
      );
      // Shuffled, with the last song before the break.
      expect(
        finished(<(String, DateTime)>[
          ('a-last', morning),
          ('a-1', evening),
          ('a-3', evening.add(const Duration(minutes: 3))),
        ]),
        <DateTime>{monday},
      );
      // The next day's plays belong to that day.
      expect(
        finished(<(String, DateTime)>[
          ('a-1', evening),
          ('a-2', evening.add(const Duration(minutes: 3))),
          ('a-last', morning.add(const Duration(days: 1))),
        ]),
        isEmpty,
      );
    });

    test('an album started in its second half doesn\'t count', () {
      expect(
        AlbumOfTheDayRules.finishedDays(
          <DateTime, DayPick>{monday: _pick('a', tracks: 4)},
          <HistoryPlay>[
            _play('a-3', DateTime(2026, 12, 7, 20), context: 'spotify:album:a'),
            _play(
              'a-last',
              DateTime(2026, 12, 7, 20, 3),
              context: 'spotify:album:a',
            ),
          ],
        ),
        isEmpty,
      );
    });

    test('without a context, most of the album in one day counts', () {
      expect(
        AlbumOfTheDayRules.finishedDays(
          <DateTime, DayPick>{monday: _pick('a', tracks: 3)},
          <HistoryPlay>[
            _play('a-1', DateTime(2026, 12, 7, 20), album: 'Album a'),
            _play('a-last', DateTime(2026, 12, 7, 20, 3), album: 'Album a'),
          ],
        ),
        <DateTime>{monday},
      );
      expect(
        AlbumOfTheDayRules.finishedDays(
          <DateTime, DayPick>{monday: _pick('a', tracks: 4)},
          <HistoryPlay>[
            _play('a-last', DateTime(2026, 12, 7, 20), album: 'Album a'),
          ],
        ),
        isEmpty,
      );
    });

    test('a session that runs past midnight counts for its first day', () {
      expect(
        AlbumOfTheDayRules.finishedDays(picks, <HistoryPlay>[
          _play(
            'b-1',
            DateTime(2026, 12, 8, 23, 40),
            context: 'spotify:album:b',
          ),
          _play(
            'b-2',
            DateTime(2026, 12, 8, 23, 55),
            context: 'spotify:album:b',
          ),
          _play(
            'b-last',
            DateTime(2026, 12, 9, 0, 10),
            context: 'spotify:album:b',
          ),
        ]),
        <DateTime>{tuesday},
      );
      // A session whose first song started just before midnight counts for
      // that day, though the song was recorded after it.
      expect(
        AlbumOfTheDayRules.finishedDays(
          <DateTime, DayPick>{tuesday: _pick('b', tracks: 1)},
          <HistoryPlay>[
            _play(
              'b-last',
              DateTime(2026, 12, 9, 0, 1),
              context: 'spotify:album:b',
            ),
          ],
        ),
        <DateTime>{tuesday},
      );
      // After a long gap, past midnight is the next day, whose album this
      // isn't.
      expect(
        AlbumOfTheDayRules.finishedDays(picks, <HistoryPlay>[
          _play('b-1', DateTime(2026, 12, 8, 22), context: 'spotify:album:b'),
          _play(
            'b-last',
            DateTime(2026, 12, 9, 0, 59),
            context: 'spotify:album:b',
          ),
        ]),
        isEmpty,
      );
    });

    test('counts consecutive days and starts again after a gap', () {
      AlbumOfTheDayState state = AlbumOfTheDayState();
      state = AlbumOfTheDayRules.advance(state, <DateTime>[tuesday, monday]);
      expect(state.runEnd, tuesday);
      expect(state.runLength, 2);
      // Days already counted change nothing.
      state = AlbumOfTheDayRules.advance(state, <DateTime>[monday, tuesday]);
      expect(state.runLength, 2);
      state = AlbumOfTheDayRules.advance(state, <DateTime>[wednesday]);
      expect(state.runLength, 3);
      // A day missed: a new streak.
      state = AlbumOfTheDayRules.advance(state, <DateTime>[_day(2026, 12, 11)]);
      expect(state.runLength, 1);
      expect(state.runEnd, _day(2026, 12, 11));
    });

    test('shows through the next day, then ends', () {
      final AlbumOfTheDayState state = AlbumOfTheDayState(
        runEnd: tuesday,
        runLength: 2,
      );
      expect(AlbumOfTheDayRules.streak(state, tuesday), 2);
      expect(AlbumOfTheDayRules.streak(state, wednesday), 2);
      expect(AlbumOfTheDayRules.streak(state, _day(2026, 12, 10)), 0);
      expect(AlbumOfTheDayRules.streak(AlbumOfTheDayState(), tuesday), 0);
      expect(AlbumOfTheDayRules.streakLabel(3), 'Day 3');
    });

    test('keeps a week of picks', () {
      final Map<DateTime, DayPick> kept = AlbumOfTheDayRules.prune(
        picks,
        _day(2026, 12, 14),
      );
      expect(kept.keys, <DateTime>[tuesday, wednesday]);
    });
  });

  test('the state reads back what it saved', () {
    final AlbumOfTheDayState state = AlbumOfTheDayState(
      picks: <DateTime, DayPick>{
        _day(2026, 12, 9): _pick('a'),
        _day(2026, 12, 10): DayPick(album: _album('b')),
      },
      runEnd: _day(2026, 12, 9),
      runLength: 4,
    );
    final AlbumOfTheDayState? read = AlbumOfTheDayState.decode(state.encode());
    expect(read, isNotNull);
    expect(read!.picks, state.picks);
    expect(read.picks[_day(2026, 12, 9)]!.album.name, 'Album a');
    expect(
      read.picks[_day(2026, 12, 9)]!.album.artists.single.name,
      'The Fakes',
    );
    expect(read.runEnd, state.runEnd);
    expect(read.runLength, 4);
    expect(AlbumOfTheDayState.decode('not json'), isNull);
    expect(AlbumOfTheDayState.decode('{"version": 99}'), isNull);
    expect(
      SharedPreferencesAlbumOfTheDayStore.keyFor('me'),
      'albumOfTheDay.me',
    );
  });

  group('the screen', () {
    late FakePlayback playback;
    late FakeSpotifyLibrary library;
    late MemoryAlbumOfTheDayStore store;
    late DateTime now;

    String title(WidgetTester tester) =>
        tester.widget<TitleBar>(find.byType(TitleBar).last).title;

    List<ListItem> rows(WidgetTester tester) => tester
        .widgetList<ListRow>(find.byType(ListRow))
        .map((ListRow row) => row.item)
        .toList();

    DateTime today() => HistoryRules.dateOf(now.toUtc());

    Future<void> start(
      WidgetTester tester, {
      List<SpotifyAlbum>? saved,
      List<HistoryPlay> plays = const <HistoryPlay>[],
      Future<SpotifyProfile> Function()? loadProfile,
    }) async {
      usePhone(tester, iPhone17Pro);
      playback = FakePlayback();
      library = FakeSpotifyLibrary(
        savedAlbumList: saved ?? albums,
        albumTrackLists: <String, List<SpotifyTrack>>{
          for (final SpotifyAlbum album in albums)
            album.id: <SpotifyTrack>[
              fakeTrack('${album.id}-first'),
              fakeTrack('${album.id}-last'),
            ],
        },
      );
      await tester.pumpWidget(
        RotorApp(
          haptics: FakeHaptics(),
          playback: playback,
          spotify: fakeSpotify(
            library: library,
            clock: () => now,
            historyStore: MemoryHistoryStore(
              ListeningHistory.encode('me', plays),
            ),
            albumOfTheDayStore: store,
            loadProfile: loadProfile,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openAlbumOfTheDay(WidgetTester tester) async {
      // Main → Music → Album of the Day.
      await pressCenter(tester);
      final int row = MenuTree.musicItems.indexWhere(
        (ListItem item) => item.title == AlbumOfTheDay.title,
      );
      await turnWheel(tester, row);
      await pressCenter(tester);
      expect(title(tester), AlbumOfTheDay.title);
    }

    AlbumOfTheDayState saved(String user) =>
        AlbumOfTheDayState.decode(store.documents[user]!)!;

    setUp(() {
      store = MemoryAlbumOfTheDayStore();
      now = DateTime(2026, 12, 10, 21);
    });

    testWidgets('sits near the top of Music', (WidgetTester tester) async {
      expect(
        MenuTree.musicItems.map((ListItem item) => item.title).take(2),
        <String>['Playlists', AlbumOfTheDay.title],
      );
    });

    testWidgets('shows the day\'s album and plays it in order', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await openAlbumOfTheDay(tester);
      final SpotifyAlbum expected = AlbumOfTheDayRules.pick(
        albums,
        today(),
        const <HistoryPlay>[],
      )!;

      final ListItem row = rows(tester).single;
      expect(row.title, expected.name);
      expect(row.detail, 'The Fakes');
      expect(row.startsPlayback, isTrue);

      await pressCenter(tester);
      await tester.pumpAndSettle();
      expect(playback.requests, <PlayRequest>[
        PlayRequest.inContext(
          contextUri: expected.uri,
          trackUri: 'spotify:track:${expected.id}-first',
          index: 0,
          trackName: '${expected.id}-first',
        ),
      ]);

      // The pick is saved for the user, with its last song.
      expect(
        saved('me').picks[today()],
        DayPick(
          album: expected,
          lastTrackUri: 'spotify:track:${expected.id}-last',
          trackCount: 2,
        ),
      );
    });

    testWidgets('holding the album opens its options, not playback', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await openAlbumOfTheDay(tester);
      final SpotifyAlbum expected = AlbumOfTheDayRules.pick(
        albums,
        today(),
        const <HistoryPlay>[],
      )!;

      await holdCenter(tester);

      expect(title(tester), expected.name);
      expect(rows(tester).map((ListItem row) => row.title), <String>[
        GetInfo.title,
        ShuffleList.title,
        LibraryOptions.removeTitle,
      ]);
      expect(playback.requests, isEmpty);
      expect(library.libraryChanges, isEmpty);
    });

    testWidgets('a kept pick shows at once, with the streak', (
      WidgetTester tester,
    ) async {
      final DateTime yesterday = today().subtract(const Duration(days: 1));
      // Today's album was already picked; yesterday's was album e, played
      // to the end, after a streak of two days.
      store.documents['me'] = AlbumOfTheDayState(
        picks: <DateTime, DayPick>{
          yesterday: _pick('e'),
          today(): DayPick(album: _album('c')),
        },
        runEnd: yesterday.subtract(const Duration(days: 1)),
        runLength: 2,
      ).encode();
      await start(
        tester,
        plays: <HistoryPlay>[
          _play(
            'e-first',
            DateTime(2026, 12, 9, 20),
            context: 'spotify:album:e',
          ),
          _play(
            'e-last',
            DateTime(2026, 12, 9, 20, 3),
            context: 'spotify:album:e',
          ),
        ],
      );
      await openAlbumOfTheDay(tester);

      final ListItem row = rows(tester).single;
      expect(row.title, 'Album c');
      expect(row.detail, 'Day 3');
      // The saved albums weren't needed.
      expect(library.calls['savedAlbums'], isNull);
    });

    testWidgets('without the profile, nothing is read or saved', (
      WidgetTester tester,
    ) async {
      final String kept = AlbumOfTheDayState(
        runEnd: today().subtract(const Duration(days: 1)),
        runLength: 5,
      ).encode();
      store.documents['me'] = kept;
      await start(tester, loadProfile: () async => throw Exception('offline'));
      await openAlbumOfTheDay(tester);

      // An album still shows, without the saved streak.
      expect(rows(tester).single.detail, 'The Fakes');
      expect(store.documents, <String, String>{'me': kept});
    });

    testWidgets('each user keeps their own state', (WidgetTester tester) async {
      final String theirs = AlbumOfTheDayState(
        picks: <DateTime, DayPick>{today(): DayPick(album: _album('zzz'))},
        runEnd: today(),
        runLength: 9,
      ).encode();
      store.documents['someone else'] = theirs;
      await start(tester);
      await openAlbumOfTheDay(tester);

      expect(rows(tester).single.detail, 'The Fakes');
      expect(store.documents['someone else'], theirs);
      expect(store.documents['me'], isNotNull);
    });

    testWidgets('a kept pick no longer saved is picked again', (
      WidgetTester tester,
    ) async {
      store.documents['me'] = AlbumOfTheDayState(
        picks: <DateTime, DayPick>{today(): DayPick(album: _album('gone'))},
      ).encode();
      await start(tester);
      await openAlbumOfTheDay(tester);
      expect(rows(tester).single.title, 'Album gone');

      // Once the saved albums are all in, the pick is checked.
      final RotorSpotify spotify = tester
          .widget<SpotifyScope>(find.byType(SpotifyScope))
          .spotify;
      spotify.savedAlbums.request(100);
      await tester.pumpAndSettle();
      expect(rows(tester).single.title, isNot('Album gone'));
    });

    testWidgets('an empty library says so', (WidgetTester tester) async {
      await start(tester, saved: const <SpotifyAlbum>[]);
      await openAlbumOfTheDay(tester);

      expect(rows(tester), isEmpty);
      expect(find.text(SpotifyMenus.noAlbumsMessage), findsOneWidget);
      await pressCenter(tester);
      expect(playback.requests, isEmpty);
    });

    testWidgets('a refresh keeps the row while it checks', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await openAlbumOfTheDay(tester);
      final String shown = rows(tester).single.title;
      final RotorSpotify spotify = tester
          .widget<SpotifyScope>(find.byType(SpotifyScope))
          .spotify;

      library.gate = Completer<void>();
      spotify.cache.refresh('savedAlbums');
      await tester.pump();
      expect(rows(tester).single.title, shown);

      library.gate!.complete();
      await tester.pumpAndSettle();
      expect(rows(tester).single.title, shown);
    });
  });
}
