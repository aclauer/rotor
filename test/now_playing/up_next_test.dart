import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/lyrics/lyrics_view.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/now_playing/page_dots.dart';
import 'package:rotor/src/now_playing/up_next.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_queue.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_lyrics.dart';
import '../support/fake_queue.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

SpotifyTrack _episode(String name) => SpotifyTrack(
  id: name,
  uri: 'spotify:episode:$name',
  name: name,
  duration: const Duration(minutes: 30),
  artists: <SpotifyArtist>[
    SpotifyArtist(id: 'show', uri: 'spotify:show:show', name: 'Test Show'),
  ],
  isEpisode: true,
);

void main() {
  late FakeQueuePlayer player;
  late FakeLyricsSource lyrics;

  List<SpotifyTrack> songs(List<String> names) => names.map(fakeTrack).toList();

  setUp(() {
    lyrics = FakeLyricsSource(LyricsText(LyricsKind.synced, fakeLrc(5)));
    player = FakeQueuePlayer(
      fakeTrack('Midnight Drive'),
      songs(<String>['Amber', 'Bridges', 'Copper', 'Dial Tone']),
    );
  });

  Future<void> start(
    WidgetTester tester, {
    bool withLyrics = true,
    bool loggedIn = true,
    Phone phone = iPhone17Pro,
    double devicePixelRatio = 3,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    player.reportCurrent(position: const Duration(minutes: 1));
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        playback: player,
        spotify: fakeSpotify(
          auth: FakeSpotifyAuth(loggedIn: loggedIn),
          queue: player,
        ),
        lyrics: withLyrics ? LyricsLibrary(source: lyrics) : null,
        root: const NowPlayingSpec(),
      ),
    );
    await tester.pumpAndSettle();
  }

  NowPlayingPage page(WidgetTester tester) =>
      tester.state<NowPlayingScreenState>(find.byType(NowPlayingScreen)).page;

  String title(WidgetTester tester) =>
      tester.widget<TitleBar>(find.byType(TitleBar).last).title;

  List<String> rows(WidgetTester tester) => tester
      .widgetList<ListRow>(find.byType(ListRow))
      .map((ListRow row) => row.item.title)
      .toList();

  String? highlighted(WidgetTester tester) {
    for (final ListRow row in tester.widgetList<ListRow>(
      find.byType(ListRow),
    )) {
      if (row.selected) {
        return row.item.title;
      }
    }
    return null;
  }

  /// Starts on Up Next, without lyrics.
  Future<void> open(WidgetTester tester) async {
    await start(tester, withLyrics: false);
    await pressCenter(tester);
    expect(title(tester), NowPlayingScreen.upNextTitle);
  }

  /// The next song starts by itself.
  Future<void> advance(WidgetTester tester) async {
    player
      ..advance()
      ..reportCurrent();
    await tester.pump();
  }

  group('the pages', () {
    testWidgets('center goes from the cover to lyrics to Up Next', (
      WidgetTester tester,
    ) async {
      await start(tester);
      PageDots dots() => tester.widget<PageDots>(find.byType(PageDots));
      expect((dots().count, dots().index), (3, 0));
      expect(player.reads, 0);

      await pressCenter(tester);
      expect(page(tester), NowPlayingPage.lyrics);
      expect(dots().index, 1);

      await pressCenter(tester);
      expect(page(tester), NowPlayingPage.upNext);
      expect(dots().index, 2);
      expect(rows(tester), <String>['Amber', 'Bridges', 'Copper', 'Dial Tone']);
      expect(player.reads, 1);

      await pressMenu(tester);
      expect(page(tester), NowPlayingPage.cover);
      expect(title(tester), NowPlayingScreen.title);
    });

    testWidgets('a page without what it needs is left out', (
      WidgetTester tester,
    ) async {
      await start(tester, loggedIn: false);
      expect(tester.widget<PageDots>(find.byType(PageDots)).count, 2);
      await pressCenter(tester);
      await pressCenter(tester);
      expect(page(tester), NowPlayingPage.cover);
    });

    testWidgets('without any other page there are no dots', (
      WidgetTester tester,
    ) async {
      await start(tester, loggedIn: false, withLyrics: false);
      expect(find.byType(PageDots), findsNothing);
      await pressCenter(tester);
      expect(page(tester), NowPlayingPage.cover);
    });

    testWidgets('lyrics that keep failing don\'t block the way', (
      WidgetTester tester,
    ) async {
      lyrics.error = LyricsFailure.unreachable;
      await start(tester);
      await pressCenter(tester);
      expect(find.textContaining(LyricsView.retryMessage), findsOneWidget);
      await pressCenter(tester);
      expect(lyrics.lookups, hasLength(2));
      expect(find.textContaining(LyricsView.goOnMessage), findsOneWidget);
      await pressCenter(tester);
      expect(page(tester), NowPlayingPage.upNext);
    });

    testWidgets('holding center opens the options of the row', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await turnWheel(tester, 1);
      await holdCenter(tester);
      expect(title(tester), 'Bridges');
      await pressMenu(tester);
      expect(page(tester), NowPlayingPage.upNext);
    });
  });

  group('choosing a song', () {
    testWidgets('plays it, keeps the rest, and shows the cover', (
      WidgetTester tester,
    ) async {
      await open(tester);
      player.isPaused = false;
      await turnWheel(tester, 2);
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pump();
      await tester.pump();

      expect(player.current.name, 'Copper');
      expect(player.upcoming.single!.name, 'Dial Tone');
      expect(page(tester), NowPlayingPage.cover);
      expect(find.text('Copper'), findsOneWidget);
      expect(player.reads, 1);
    });

    testWidgets('⏮ ⏭ and a second press wait until it plays', (
      WidgetTester tester,
    ) async {
      await open(tester);
      player.reportsSkips = false;
      await turnWheel(tester, 1);
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pump();
      expect(find.text(UpNextSource.startingDetail), findsOneWidget);

      await tester.tapAt(wheelPoint(tester, 0));
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pump();
      expect(player.commands, <Object>['next']);

      // Each song is reported a little late.
      player
        ..isPaused = false
        ..reportsSkips = true
        ..reportCurrent();
      await tester.pump();
      await tester.pump();
      expect(player.commands, <Object>['next', 'next']);
      expect(player.current.name, 'Bridges');
      expect(page(tester), NowPlayingPage.cover);
    });

    testWidgets('an error stays on the list and reads it again', (
      WidgetTester tester,
    ) async {
      await open(tester);
      player.error = const ConnectionLost();
      await pressCenter(tester);
      expect(page(tester), NowPlayingPage.upNext);
      expect(player.reads, 2);
      expect(rows(tester).first, 'Amber');
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('leaving meanwhile stays where the user went', (
      WidgetTester tester,
    ) async {
      await open(tester);
      player
        ..reportsSkips = false
        ..error = const ConnectionLost();
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.tapAt(wheelPoint(tester, -90));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(page(tester), NowPlayingPage.cover);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 10));
    });
  });

  group('a new song', () {
    testWidgets('leaves the list at once, and the highlight on its song', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await turnWheel(tester, 2);
      expect(highlighted(tester), 'Copper');

      await advance(tester);
      expect(rows(tester), <String>['Bridges', 'Copper', 'Dial Tone']);
      expect(highlighted(tester), 'Copper');
      expect(player.reads, 1);

      // One read, with what was added at the end.
      player.upcoming.add(fakeTrack('Evening'));
      await tester.pump(UpNextSource.settleDelay);
      await tester.pump();
      expect(player.reads, 2);
      expect(rows(tester).last, 'Evening');
      expect(highlighted(tester), 'Copper');
      await tester.pump(const Duration(minutes: 5));
      expect(player.reads, 2);
    });

    testWidgets('several in a row are read for once', (
      WidgetTester tester,
    ) async {
      await open(tester);
      for (int i = 0; i < 3; i++) {
        await advance(tester);
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.pump(UpNextSource.settleDelay);
      expect(player.reads, 2);
      expect(rows(tester), <String>['Dial Tone']);
    });

    testWidgets('of another list replaces the rows', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await turnWheel(tester, 2);
      player
        ..current = fakeTrack('Other')
        ..upcoming = songs(<String>['X', 'Y', 'Z'])
        ..reportCurrent();
      await tester.pump();
      expect(find.text(ListScreen.loadingMessage), findsOneWidget);
      await tester.pump(UpNextSource.settleDelay);
      await tester.pump();
      expect(rows(tester), <String>['X', 'Y', 'Z']);
      expect(highlighted(tester), 'X');
    });

    testWidgets('that is the same song again counts too', (
      WidgetTester tester,
    ) async {
      player.upcoming = songs(<String>['Midnight Drive', 'Amber']);
      await open(tester);
      expect(rows(tester), <String>['Midnight Drive', 'Amber']);
      await advance(tester);
      expect(rows(tester), <String>['Amber']);
      await tester.pump(UpNextSource.settleDelay);
    });

    testWidgets('a pause or a seek ahead reads nothing', (
      WidgetTester tester,
    ) async {
      await open(tester);
      player.reportCurrent(position: const Duration(minutes: 2));
      await tester.pump(const Duration(seconds: 5));
      expect(player.reads, 1);
    });
  });

  group('answers', () {
    SpotifyUpNext late() => SpotifyUpNext(
      current: FakeQueuePlayer.nameOf(fakeTrack('Before')),
      entries: songs(<String>['Midnight Drive', 'Amber']),
    );

    testWidgets('for the song before are asked for again', (
      WidgetTester tester,
    ) async {
      player.lateAnswers.add(late());
      await open(tester);
      expect(find.text(ListScreen.loadingMessage), findsOneWidget);
      await tester.pump(UpNextSource.retryDelays.first);
      await tester.pump();
      expect(player.reads, 2);
      expect(rows(tester).first, 'Amber');
    });

    testWidgets('that stay wrong show a message, and a turn tries again', (
      WidgetTester tester,
    ) async {
      player.lateAnswers.addAll(<SpotifyUpNext>[late(), late(), late()]);
      await open(tester);
      for (final Duration delay in UpNextSource.retryDelays) {
        await tester.pump(delay);
        await tester.pump();
      }
      expect(find.text(UpNextSource.outOfDateMessage), findsOneWidget);
      await tester.pump(const Duration(minutes: 1));
      expect(player.reads, 3);

      await turnWheel(tester, 1);
      expect(player.reads, 4);
      expect(rows(tester).first, 'Amber');
    });

    testWidgets('that come after a new song are ignored', (
      WidgetTester tester,
    ) async {
      final Completer<void> gate = player.queueGate = Completer<void>();
      await open(tester);
      await advance(tester);
      gate.complete();
      await tester.pump();
      expect(rows(tester), isEmpty);
      await tester.pump(UpNextSource.settleDelay);
      await tester.pump();
      expect(rows(tester).first, 'Bridges');
    });

    testWidgets('with nothing say so, and center goes to the cover', (
      WidgetTester tester,
    ) async {
      player.upcoming = <SpotifyTrack?>[];
      await open(tester);
      expect(find.text(UpNextSource.emptyMessage), findsOneWidget);
      await pressCenter(tester);
      expect(page(tester), NowPlayingPage.cover);
    });

    testWidgets('that fail show why, and quick turns don\'t ask each time', (
      WidgetTester tester,
    ) async {
      player.queueError = const SpotifyRateLimited(
        retryAfter: Duration(minutes: 1),
      );
      await open(tester);
      expect(find.text(const SpotifyRateLimited().message), findsOneWidget);
      await turnWheel(tester, 5);
      expect(player.reads, 1);
    });

    testWidgets('with episodes and entries that can\'t be shown', (
      WidgetTester tester,
    ) async {
      player.upcoming = <SpotifyTrack?>[
        null,
        _episode('Pilot'),
        fakeTrack('Amber'),
      ];
      await open(tester);
      expect(rows(tester), <String>['Pilot', 'Amber']);
      expect(find.text('Test Show'), findsOneWidget);
    });
  });

  group('golden', () {
    useThresholdGoldenComparator();

    testWidgets(
      'Up Next on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await start(tester, devicePixelRatio: 2);
        await pressCenter(tester);
        await pressCenter(tester);
        await turnWheel(tester, 1);
        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/up_next_iphone_17_pro_402x874.png'),
        );
      },
    );

    testWidgets(
      'the cover with its page dots on a narrow phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await start(tester, phone: narrowPhone, devicePixelRatio: 2);
        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/now_playing_dots_narrow_320x568.png'),
        );
      },
    );
  });
}
