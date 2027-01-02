import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/now_playing/page_dots.dart';
import 'package:rotor/src/now_playing/up_next.dart';
import 'package:rotor/src/now_playing/up_next_panel.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/hold_hint.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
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
  late FakeHaptics haptics;
  late RotorSettings settings;

  List<SpotifyTrack> songs(List<String> names) => names.map(fakeTrack).toList();

  setUp(() {
    lyrics = FakeLyricsSource(LyricsText(LyricsKind.synced, fakeLrc(5)));
    settings = RotorSettings.inMemory();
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
    bool largeText = false,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    haptics = FakeHaptics();
    settings.set(BoolSetting.largeText, largeText);
    player.reportCurrent(position: const Duration(minutes: 1));
    await tester.pumpWidget(
      RotorApp(
        haptics: haptics,
        playback: player,
        settings: settings,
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

  NowPlayingPanel panel(WidgetTester tester) =>
      tester.state<NowPlayingScreenState>(find.byType(NowPlayingScreen)).panel;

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
    expect(find.byType(UpNextPanel), findsOneWidget);
  }

  /// The next song starts by itself.
  Future<void> advance(WidgetTester tester) async {
    player
      ..advance()
      ..reportCurrent();
    await tester.pump();
  }

  group('the panel', () {
    testWidgets('center goes from nothing to Up Next to the lyrics', (
      WidgetTester tester,
    ) async {
      await start(tester);
      PageDots dots() => tester.widget<PageDots>(find.byType(PageDots));
      expect((dots().count, dots().index), (3, 0));
      expect(player.reads, 0);

      await pressCenter(tester);
      expect(panel(tester), NowPlayingPanel.upNext);
      expect(dots().index, 1);
      expect(rows(tester), <String>['Amber', 'Bridges', 'Copper', 'Dial Tone']);
      expect(player.reads, 1);
      // The song stays in view above it.
      expect(title(tester), NowPlayingScreen.title);
      expect(find.text('Midnight Drive'), findsOneWidget);
      expect(find.byKey(NowPlayingScreen.progressKey), findsOneWidget);

      await pressCenter(tester);
      expect(panel(tester), NowPlayingPanel.lyrics);
      expect(dots().index, 2);
      await pressCenter(tester);
      expect(panel(tester), NowPlayingPanel.none);
    });

    testWidgets('a saved choice opens whatever its place in the order', (
      WidgetTester tester,
    ) async {
      // What each choice has always been saved as.
      for (final (String saved, NowPlayingPanel choice)
          in <(String, NowPlayingPanel)>[
            ('none', NowPlayingPanel.none),
            ('lyrics', NowPlayingPanel.lyrics),
            ('up_next', NowPlayingPanel.upNext),
          ]) {
        await tester.pumpWidget(const SizedBox.shrink());
        settings.setNowPlayingPanel(saved);
        await start(tester);
        expect(panel(tester), choice);
      }
    });

    testWidgets('leaves out what isn\'t there', (WidgetTester tester) async {
      await start(tester, loggedIn: false);
      expect(tester.widget<PageDots>(find.byType(PageDots)).count, 2);
      await tester.pumpWidget(const SizedBox.shrink());
      await start(tester, loggedIn: false, withLyrics: false);
      expect(find.byType(PageDots), findsNothing);
    });

    testWidgets('nothing is highlighted until the wheel turns, for a while', (
      WidgetTester tester,
    ) async {
      await open(tester);
      expect(highlighted(tester), isNull);
      await turnWheel(tester, 1);
      expect(highlighted(tester), 'Amber');
      await turnWheel(tester, 2);
      expect(highlighted(tester), 'Copper');
      expect(haptics.ticks, 3);
      await turnWheel(tester, 5);
      expect(highlighted(tester), 'Dial Tone');
      expect(haptics.ticks, 4);
      expect(player.seeks, isEmpty);

      await tester.pump(UpNextPanel.highlightDelay);
      expect(highlighted(tester), isNull);
      await turnWheel(tester, -1);
      expect(highlighted(tester), 'Amber');
      // Center goes on, and plays nothing.
      await pressCenter(tester);
      expect(panel(tester), NowPlayingPanel.none);
      expect(player.commands, isEmpty);
    });

    testWidgets('scrolls by whole rows, and back to the top after a rest', (
      WidgetTester tester,
    ) async {
      player.upcoming = songs(<String>[for (int i = 0; i < 20; i++) 'Song $i']);
      for (final bool largeText in <bool>[false, true]) {
        await tester.pumpWidget(const SizedBox.shrink());
        settings.setNowPlayingPanel(NowPlayingPanel.none.value);
        await start(
          tester,
          withLyrics: false,
          phone: narrowPhone,
          largeText: largeText,
        );
        await pressCenter(tester);
        expect(tester.takeException(), isNull);
        final int fit = rows(tester).length;
        expect(fit, inInclusiveRange(3, 6));
        final double bottom = tester.getRect(find.byType(ListRow).last).bottom;
        expect(
          bottom,
          lessThanOrEqualTo(tester.getRect(find.byType(PageDots)).top + 0.5),
        );
        await turnWheel(tester, 10);
        expect(highlighted(tester), 'Song 9');
        expect(rows(tester).last, 'Song 9');
        expect(rows(tester), hasLength(fit));
        await tester.pump(UpNextPanel.highlightDelay);
        expect(rows(tester).first, 'Song 0');
      }
    });

    testWidgets('holding center opens the options of the highlighted row', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await holdCenter(tester);
      expect(title(tester), 'Midnight Drive');
      await pressMenu(tester);
      await turnWheel(tester, 2);
      await holdCenter(tester);
      expect(title(tester), 'Bridges');
      await pressMenu(tester);
      expect(panel(tester), NowPlayingPanel.upNext);
    });

    testWidgets('a highlighted row keeps the hold hint away', (
      WidgetTester tester,
    ) async {
      final Finder hint = find.text(HoldHint.text);
      await open(tester);
      await turnWheel(tester, 1);
      await tester.pump(HoldHint.rest);
      await tester.pump();
      expect(highlighted(tester), 'Amber');
      expect(hint, findsNothing);

      // It comes a rest after the highlight has gone.
      await tester.pump(UpNextPanel.highlightDelay - HoldHint.rest);
      await tester.pump();
      expect(highlighted(tester), isNull);
      expect(hint, findsNothing);
      await tester.pump(HoldHint.rest);
      await tester.pump();
      expect(hint, findsOneWidget);

      // The next turn hides it.
      await turnWheel(tester, 1);
      expect(hint, findsNothing);
    });

    testWidgets('a screen reader hears the rows', (WidgetTester tester) async {
      await open(tester);
      ClickWheel wheel() => tester.widget(find.byType(ClickWheel));
      expect(wheel().semanticsValue?.value, 'Up Next, 4 songs');
      expect(wheel().semanticsValue?.increased, 'Amber, Test Artist');
      wheel().onAdjust!(1);
      await tester.pumpAndSettle();
      expect(wheel().semanticsValue?.value, 'Amber, Test Artist');
      expect(wheel().semanticsValue?.increased, 'Bridges, Test Artist');
    });

    testWidgets('keeps the place in the list with a screen reader on', (
      WidgetTester tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await open(tester);
      await turnWheel(tester, 2);
      await tester.pump(UpNextPanel.highlightDelay * 10);
      expect(highlighted(tester), 'Bridges');
    });

    testWidgets('isn\'t read while something else is in front', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await holdCenter(tester);
      await advance(tester);
      await tester.pump(const Duration(seconds: 5));
      expect(player.reads, 1);
      await pressMenu(tester);
      await tester.pump();
      expect(player.reads, 2);

      for (final AppLifecycleState state in <AppLifecycleState>[
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      player
        ..advance()
        ..reportCurrent();
      await tester.binding.delayed(const Duration(seconds: 5));
      expect(player.reads, 2);
      for (final AppLifecycleState state in <AppLifecycleState>[
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      await tester.pump();
      expect(player.reads, 3);
      expect(rows(tester), <String>['Copper', 'Dial Tone']);
    });
  });

  group('a new song', () {
    testWidgets('leaves the list at once, and the highlight on its song', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await turnWheel(tester, 3);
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
      expect(highlighted(tester), isNull);
    });

    testWidgets('that is the same song again is read for', (
      WidgetTester tester,
    ) async {
      player.upcoming = songs(<String>['Midnight Drive', 'Amber']);
      await open(tester);
      await advance(tester);
      expect(rows(tester), <String>['Midnight Drive', 'Amber']);
      await tester.pump(UpNextSource.settleDelay);
      await tester.pump();
      expect(player.reads, 2);
      expect(rows(tester), <String>['Amber']);
    });

    testWidgets('is not a song that starts over', (WidgetTester tester) async {
      await open(tester);
      await turnWheel(tester, 3);
      player.reportCurrent();
      await tester.pump();
      expect(rows(tester), hasLength(4));
      expect(highlighted(tester), 'Copper');
      await tester.pump(const Duration(seconds: 5));
      expect(player.reads, 1);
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

  group('a song added', () {
    /// Adds the highlighted song from its options.
    Future<void> add(WidgetTester tester) async {
      await holdCenter(tester);
      await turnWheel(tester, 2);
      await pressCenter(tester);
      expect(find.text(LibraryOptions.addedToUpNextTitle), findsOneWidget);
      await tester.pump(LibraryOptions.confirmationDuration);
      await tester.pumpAndSettle();
      expect(panel(tester), NowPlayingPanel.upNext);
    }

    testWidgets('shows in the open panel, and the highlight stays', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await turnWheel(tester, 3);
      await add(tester);
      await tester.pump(UpNextSource.settleDelay);
      await tester.pump();
      expect(player.added, <String>['spotify:track:Copper']);
      expect(rows(tester), <String>[
        'Copper',
        'Amber',
        'Bridges',
        'Copper',
        'Dial Tone',
      ]);
      // On the row that was highlighted, not on the new one.
      final List<ListRow> shown = tester
          .widgetList<ListRow>(find.byType(ListRow))
          .toList();
      expect(shown.indexWhere((ListRow row) => row.selected), 3);
      expect(player.reads, 2);
    });

    testWidgets('that Spotify lists late is waited for', (
      WidgetTester tester,
    ) async {
      await open(tester);
      player.hidesAdded = true;
      await add(tester);
      expect(rows(tester), hasLength(4));
      player.hidesAdded = false;
      await tester.pump(UpNextSource.retryDelays.first);
      await tester.pump();
      expect(rows(tester), hasLength(5));
    });

    testWidgets('just before the page opens is waited for too', (
      WidgetTester tester,
    ) async {
      await start(tester, withLyrics: false);
      final RotorSpotify spotify = SpotifyScope.maybeOf(
        tester.element(find.byType(NowPlayingScreen)),
      )!;
      await spotify.addToUpNext('spotify:track:Evening');
      player.hidesAdded = true;
      await pressCenter(tester);
      expect(rows(tester), isEmpty);
      player.hidesAdded = false;
      await tester.pump(UpNextSource.retryDelays.first);
      await tester.pump();
      expect(rows(tester).first, 'Evening');
    });

    testWidgets('that never shows stops being asked for', (
      WidgetTester tester,
    ) async {
      await open(tester);
      player.hidesAdded = true;
      await add(tester);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(minutes: 1));
      expect(player.reads, 4);
      expect(rows(tester), hasLength(4));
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

    testWidgets('that stay wrong show a message, and are tried once more', (
      WidgetTester tester,
    ) async {
      player.lateAnswers.addAll(<SpotifyUpNext>[late(), late(), late()]);
      await start(
        tester,
        withLyrics: false,
        phone: narrowPhone,
        largeText: true,
      );
      await pressCenter(tester);
      for (final Duration delay in UpNextSource.retryDelays) {
        await tester.pump(delay);
        await tester.pump();
      }
      expect(find.text(UpNextSource.outOfDateMessage), findsOneWidget);
      expect(player.reads, 3);

      await tester.pump(UpNextPanel.retryDelay);
      await tester.pump();
      expect(player.reads, 4);
      expect(rows(tester).first, 'Amber');
    });

    testWidgets('aren\'t asked for again while something else is in front', (
      WidgetTester tester,
    ) async {
      player.lateAnswers.add(late());
      await open(tester);
      expect(player.reads, 1);
      await holdCenter(tester);
      await tester.pump(const Duration(seconds: 10));
      expect(player.reads, 1);
      await pressMenu(tester);
      await tester.pump();
      expect(player.reads, 2);
      expect(rows(tester).first, 'Amber');
    });

    testWidgets('that fail leave the rows, with the error in the last place', (
      WidgetTester tester,
    ) async {
      player.upcoming = songs(<String>[for (int i = 0; i < 20; i++) 'Song $i']);
      await start(tester, withLyrics: false, phone: narrowPhone);
      await pressCenter(tester);
      final int fit = rows(tester).length;
      player.queueError = const SpotifyRateLimited();
      await advance(tester);
      await tester.pump(UpNextSource.settleDelay);
      await tester.pump();
      expect(rows(tester), hasLength(fit - 1));
      expect(rows(tester).first, 'Song 1');
      final Rect message = tester.getRect(
        find.text(const SpotifyRateLimited().message),
      );
      expect(
        message.top,
        greaterThanOrEqualTo(tester.getRect(find.byType(ListRow).last).bottom),
      );
      expect(
        message.bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(PageDots)).top + 0.5),
      );

      // Every song can still be reached.
      await turnWheel(tester, 30);
      expect(highlighted(tester), 'Song 19');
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

    testWidgets('with nothing say so, and the wheel scrubs', (
      WidgetTester tester,
    ) async {
      player.upcoming = <SpotifyTrack?>[];
      await open(tester);
      expect(find.text(UpNextSource.emptyMessage), findsOneWidget);
      await turnWheel(tester, 2);
      expect(haptics.ticks, 2);
      await tester.pump(NowPlayingScreen.seekDelay);
      expect(player.seeks, hasLength(1));
      await tester.pump(NowPlayingScreen.seekSettle);
    });

    testWidgets('that fail show why, and aren\'t asked for again and again', (
      WidgetTester tester,
    ) async {
      player.queueError = const SpotifyRateLimited(
        retryAfter: Duration(seconds: 5),
      );
      await open(tester);
      expect(find.text(const SpotifyRateLimited().message), findsOneWidget);
      await tester.pump(UpNextPanel.retryDelay);
      await tester.pump();
      expect(player.reads, 2);
      await tester.pump(const Duration(minutes: 5));
      expect(player.reads, 2);

      // Opening it again asks.
      await pressCenter(tester);
      player.queueError = null;
      await pressCenter(tester);
      await tester.pump();
      expect(player.reads, 3);
      expect(rows(tester).first, 'Amber');
    });

    testWidgets('that fail never keep center from going on', (
      WidgetTester tester,
    ) async {
      for (final Exception error in <Exception>[
        const SpotifyApiFailed(500),
        const SpotifyApiForbidden(),
        const SpotifyRateLimited(),
      ]) {
        await tester.pumpWidget(const SizedBox.shrink());
        settings.setNowPlayingPanel(NowPlayingPanel.none.value);
        player
          ..queueError = error
          ..reads = 0;
        await start(tester);
        await pressCenter(tester);
        expect(panel(tester), NowPlayingPanel.upNext);
        expect(find.text(ListScreen.retryHint), findsNothing);
        // Also once trying again could help.
        await tester.pump(const Duration(seconds: 5));
        await pressCenter(tester);
        expect(panel(tester), NowPlayingPanel.lyrics);
        expect(player.reads, 1);
      }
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

    for (final (Phone phone, String name) in <(Phone, String)>[
      (iPhone17Pro, 'iphone_17_pro_402x874'),
      (narrowPhone, 'narrow_320x568'),
    ]) {
      for (final (String kind, int turns, bool largeText)
          in <(String, int, bool)>[
            ('open', 0, false),
            ('highlighted', 2, false),
            ('large_text', 2, true),
          ]) {
        testWidgets(
          'Up Next panel, $kind, on a ${phone.name}',
          skip: !kGoldensSupported,
          tags: kGoldenTag,
          (WidgetTester tester) async {
            player.upcoming = songs(<String>[
              'Amber Avenue',
              'Borrowed Bridges',
              'Copper Causeway',
              'A Distant Dial Tone That Rings On and On',
              'Evening Engine',
              'Folded Ferry',
              'Glass Gravity',
              'Hollow Hours',
              'Inland Island',
              'Junebug Junction',
            ]);
            await start(
              tester,
              phone: phone,
              devicePixelRatio: 2,
              largeText: largeText,
            );
            await pressCenter(tester);
            if (turns > 0) {
              await turnWheel(tester, turns);
            }
            await expectLater(
              find.byType(RotorApp),
              matchesGoldenFile('goldens/up_next_panel_${kind}_$name.png'),
            );
          },
        );
      }
    }
  });
}
