import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/history/history_store.dart';
import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/library/album_of_the_day.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

SpotifyAlbum _album(String id, {String artist = 'The Fakes'}) => SpotifyAlbum(
  id: id,
  uri: 'spotify:album:$id',
  name: 'Album $id',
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
      for (int i = 0; i < 5; i++) {
        expect(
          AlbumOfTheDayRules.pick(
            albums.reversed.toList(),
            day,
            const <HistoryPlay>[],
          )?.uri,
          first!.uri,
        );
      }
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
        expect(draw, inInclusiveRange(0, 1));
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
      final SpotifyAlbum album = albums.first;
      double weight(DateTime played) => AlbumOfTheDayRules.weight(
        album,
        day,
        <HistoryPlay>[_play('x', played, context: album.uri)],
      );
      expect(AlbumOfTheDayRules.weight(album, day, const <HistoryPlay>[]), 1);
      final double today = weight(DateTime(2026, 12, 10, 9));
      final double yesterday = weight(DateTime(2026, 12, 9, 9));
      final double lastWeek = weight(DateTime(2026, 12, 4, 9));
      expect(today, greaterThan(0));
      expect(today, lessThan(yesterday));
      expect(yesterday, lessThan(lastWeek));
      expect(lastWeek, lessThan(1));
      // A play from another album doesn't count.
      expect(
        AlbumOfTheDayRules.weight(album, day, <HistoryPlay>[
          _play('x', DateTime(2026, 12, 10, 9), context: albums[1].uri),
        ]),
        1,
      );
    });

    test('a play counts by its album name and artist too', () {
      final SpotifyAlbum album = albums.first;
      expect(
        AlbumOfTheDayRules.isFrom(
          _play('x', DateTime(2026, 12, 10), album: album.name),
          album,
        ),
        isTrue,
      );
      expect(
        AlbumOfTheDayRules.isFrom(
          _play('x', DateTime(2026, 12, 10), album: 'Something Else'),
          album,
        ),
        isFalse,
      );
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
      monday: const DayPick(
        albumUri: 'spotify:album:a',
        lastTrackUri: 'spotify:track:a-last',
      ),
      tuesday: const DayPick(
        albumUri: 'spotify:album:b',
        lastTrackUri: 'spotify:track:b-last',
      ),
      wednesday: const DayPick(
        albumUri: 'spotify:album:c',
        lastTrackUri: 'spotify:track:c-last',
      ),
    };

    test('a day counts when its album played to its last song', () {
      expect(
        AlbumOfTheDayRules.finishedDays(picks, <HistoryPlay>[
          _play('a-first', DateTime(2026, 12, 7, 20)),
          _play('a-last', DateTime(2026, 12, 7, 20, 40)),
          // Tuesday's last song, played on Wednesday, in its own session.
          _play('b-last', DateTime(2026, 12, 9, 9)),
          // Another day's album doesn't count.
          _play('a-last', DateTime(2026, 12, 9, 10)),
        ]),
        <DateTime>{monday},
      );
    });

    test('a session that runs past midnight counts for its first day', () {
      expect(
        AlbumOfTheDayRules.finishedDays(picks, <HistoryPlay>[
          _play('b-1', DateTime(2026, 12, 8, 23, 40)),
          _play('b-2', DateTime(2026, 12, 8, 23, 55)),
          _play('b-last', DateTime(2026, 12, 9, 0, 10)),
        ]),
        <DateTime>{tuesday},
      );
      // After a long gap, past midnight is the next day.
      expect(
        AlbumOfTheDayRules.finishedDays(picks, <HistoryPlay>[
          _play('b-1', DateTime(2026, 12, 8, 22)),
          _play('b-last', DateTime(2026, 12, 9, 0, 59)),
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
      final DateTime today = _day(2026, 12, 14);
      final Map<DateTime, DayPick> kept = AlbumOfTheDayRules.prune(
        picks,
        today,
      );
      expect(kept.keys, <DateTime>[tuesday, wednesday]);
    });
  });

  test('the state reads back what it saved', () {
    final AlbumOfTheDayState state = AlbumOfTheDayState(
      user: 'me',
      picks: <DateTime, DayPick>{
        _day(2026, 12, 9): const DayPick(
          albumUri: 'spotify:album:a',
          lastTrackUri: 'spotify:track:t',
        ),
        _day(2026, 12, 10): const DayPick(albumUri: 'spotify:album:b'),
      },
      runEnd: _day(2026, 12, 9),
      runLength: 4,
    );
    final AlbumOfTheDayState? read = AlbumOfTheDayState.decode(state.encode());
    expect(read, isNotNull);
    expect(read!.user, 'me');
    expect(read.picks, state.picks);
    expect(read.runEnd, state.runEnd);
    expect(read.runLength, 4);
    expect(AlbumOfTheDayState.decode('not json'), isNull);
    expect(AlbumOfTheDayState.decode('{"version": 99}'), isNull);
  });

  group('the screen', () {
    late FakePlayback playback;
    late FakeSpotifyLibrary library;
    late MemoryAlbumOfTheDayStore store;
    late MemoryHistoryStore historyStore;
    late DateTime now;

    String title(WidgetTester tester) =>
        tester.widget<TitleBar>(find.byType(TitleBar).last).title;

    List<ListItem> rows(WidgetTester tester) => tester
        .widgetList<ListRow>(find.byType(ListRow))
        .map((ListRow row) => row.item)
        .toList();

    Future<void> start(
      WidgetTester tester, {
      List<SpotifyAlbum>? saved,
      List<HistoryPlay> plays = const <HistoryPlay>[],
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
      historyStore = MemoryHistoryStore(ListeningHistory.encode('me', plays));
      await tester.pumpWidget(
        RotorApp(
          haptics: FakeHaptics(),
          playback: playback,
          spotify: fakeSpotify(
            library: library,
            clock: () => now,
            historyStore: historyStore,
            albumOfTheDayStore: store,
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
      final DateTime today = HistoryRules.dateOf(now.toUtc());
      final SpotifyAlbum expected = AlbumOfTheDayRules.pick(
        albums,
        today,
        const <HistoryPlay>[],
      )!;

      final ListItem row = rows(tester).single;
      expect(row.title, expected.name);
      expect(row.detail, 'The Fakes');
      expect(row.startsPlayback, isTrue);

      await pressCenter(tester);
      expect(playback.requests, <PlayRequest>[
        PlayRequest.inContext(
          contextUri: expected.uri,
          trackUri: 'spotify:track:${expected.id}-first',
          index: 0,
          trackName: '${expected.id}-first',
        ),
      ]);

      // The pick is saved with its last song.
      final AlbumOfTheDayState state = AlbumOfTheDayState.decode(
        store.document!,
      )!;
      expect(
        state.picks[today],
        DayPick(
          albumUri: expected.uri,
          lastTrackUri: 'spotify:track:${expected.id}-last',
        ),
      );
    });

    testWidgets('keeps the day\'s album, and shows the streak', (
      WidgetTester tester,
    ) async {
      final DateTime today = HistoryRules.dateOf(now.toUtc());
      final DateTime yesterday = today.subtract(const Duration(days: 1));
      // Today's album was already picked; yesterday's was album e, played
      // to the end, after a streak of two days.
      store.document = AlbumOfTheDayState(
        user: 'me',
        picks: <DateTime, DayPick>{
          yesterday: const DayPick(
            albumUri: 'spotify:album:e',
            lastTrackUri: 'spotify:track:e-last',
          ),
          today: const DayPick(albumUri: 'spotify:album:c'),
        },
        runEnd: yesterday.subtract(const Duration(days: 1)),
        runLength: 2,
      ).encode();
      await start(
        tester,
        plays: <HistoryPlay>[
          _play('e-first', DateTime(2026, 12, 9, 20)),
          _play('e-last', DateTime(2026, 12, 9, 20, 3)),
        ],
      );
      await openAlbumOfTheDay(tester);

      final ListItem row = rows(tester).single;
      expect(row.title, 'Album c');
      expect(row.detail, 'Day 3');
    });

    testWidgets('another user\'s saved state is ignored', (
      WidgetTester tester,
    ) async {
      final DateTime today = HistoryRules.dateOf(now.toUtc());
      store.document = AlbumOfTheDayState(
        user: 'someone else',
        picks: <DateTime, DayPick>{
          today: const DayPick(albumUri: 'spotify:album:zzz'),
        },
        runEnd: today,
        runLength: 9,
      ).encode();
      await start(tester);
      await openAlbumOfTheDay(tester);

      expect(rows(tester).single.detail, 'The Fakes');
    });

    testWidgets('an empty library says so', (WidgetTester tester) async {
      await start(tester, saved: const <SpotifyAlbum>[]);
      await openAlbumOfTheDay(tester);

      expect(rows(tester), isEmpty);
      expect(find.text(SpotifyMenus.noAlbumsMessage), findsOneWidget);
      await pressCenter(tester);
      expect(playback.requests, isEmpty);
    });
  });
}
