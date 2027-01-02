import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/now_playing/panel_tabs.dart';
import 'package:rotor/src/now_playing/up_next.dart';
import 'package:rotor/src/now_playing/up_next_jump.dart';
import 'package:rotor/src/now_playing/up_next_panel.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/hold_hint.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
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
    String saved = 'none',
    ScreenSpec root = const NowPlayingSpec(),
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    haptics = FakeHaptics();
    settings
      ..set(BoolSetting.largeText, largeText)
      ..setNowPlayingPanel(saved);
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
        root: root,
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
    testWidgets('center goes from nothing to Up Next and on', (
      WidgetTester tester,
    ) async {
      await start(tester);
      PanelTabs tabs() => tester.widget<PanelTabs>(find.byType(PanelTabs));
      // Closed, the names tell that there is something to open.
      expect(tabs().names, <String>['Up Next', 'Album', 'Lyrics']);
      expect(tabs().emphasis, 0);
      expect(player.reads, 0);

      await pressCenter(tester);
      expect(panel(tester), NowPlayingPanel.upNext);
      expect((tabs().position, tabs().emphasis), (0, 1));
      expect(rows(tester), <String>['Amber', 'Bridges', 'Copper', 'Dial Tone']);
      expect(player.reads, 1);
      // The song stays in view above it.
      expect(title(tester), NowPlayingScreen.title);
      expect(find.text('Midnight Drive'), findsOneWidget);
      expect(find.byKey(NowPlayingScreen.progressKey), findsOneWidget);

      await pressCenter(tester);
      expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
      await pressCenter(tester);
      expect(panel(tester), NowPlayingPanel.lyrics);
      expect((tabs().position, tabs().emphasis), (2, 1));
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
        await start(tester, saved: saved);
        expect(panel(tester), choice);
      }
    });

    testWidgets('leaves out what isn\'t there', (WidgetTester tester) async {
      await start(tester, loggedIn: false);
      expect(tester.widget<PanelTabs>(find.byType(PanelTabs)).names, <String>[
        'Lyrics',
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
      await start(tester, loggedIn: false, withLyrics: false);
      expect(find.byType(PanelTabs), findsNothing);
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
      expect(highlighted(tester), isNull);
      expect(haptics.ticks, 4);
      await turnWheel(tester, 1);
      expect(highlighted(tester), 'Amber');
      // Without a highlight, center goes on, and plays nothing.
      await tester.pump(UpNextPanel.highlightDelay);
      await tester.pump(UpNextPanel.pressRest);
      await pressCenter(tester);
      expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
      expect(player.commands, isEmpty);
    });

    for (final (Phone phone, bool largeText, int count) in <(Phone, bool, int)>[
      (iPhone14ProMax, false, 7),
      (iPhone14ProMax, true, 6),
      (iPhone17Pro, false, 6),
      (iPhone17Pro, true, 5),
      (smallPhone, false, 4),
      (smallPhone, true, 3),
      (narrowPhone, false, 3),
      (narrowPhone, true, 2),
      (largePhone, false, 7),
      (largePhone, true, 6),
    ]) {
      testWidgets('takes the room the lyrics take, for $count songs, on a '
          '${phone.name}, large text: $largeText', (WidgetTester tester) async {
        player.upcoming = songs(<String>[
          for (int i = 0; i < 20; i++) 'Song $i',
        ]);
        await start(tester, phone: phone, largeText: largeText);
        (Rect, double) room() => (
          tester.getRect(find.byKey(NowPlayingScreen.artKey)),
          tester.getRect(find.byKey(NowPlayingScreen.elapsedKey)).bottom,
        );
        await pressCenter(tester);
        expect(panel(tester), NowPlayingPanel.upNext);
        expect(rows(tester), hasLength(count));
        expect(tester.takeException(), isNull);
        final (Rect, double) here = room();
        await tester.pumpWidget(const SizedBox.shrink());
        await start(
          tester,
          phone: phone,
          largeText: largeText,
          saved: NowPlayingPanel.lyrics.value,
        );
        expect(panel(tester), NowPlayingPanel.lyrics);
        expect(room(), here);
      });
    }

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
        expect(fit, inInclusiveRange(2, 6));
        final double bottom = tester.getRect(find.byType(ListRow).last).bottom;
        expect(
          bottom,
          lessThanOrEqualTo(
            tester.getRect(find.byType(NowPlayingScreen)).bottom + 0.5,
          ),
        );
        await turnWheel(tester, 10);
        expect(highlighted(tester), 'Song 9');
        expect(rows(tester).last, 'Song 9');
        expect(rows(tester), hasLength(fit));
        await tester.pump(UpNextPanel.highlightDelay);
        expect(rows(tester).first, 'Song 0');
      }
    });

    testWidgets('MENU takes the highlight away first, and then leaves', (
      WidgetTester tester,
    ) async {
      player.upcoming = songs(<String>[for (int i = 0; i < 20; i++) 'Song $i']);
      await start(
        tester,
        withLyrics: false,
        root: const ListSpec(
          title: 'Menu',
          items: <ListItem>[
            ListItem(title: 'Now Playing', opens: NowPlayingSpec()),
          ],
        ),
      );
      await pressCenter(tester);
      await pressCenter(tester);
      await turnWheel(tester, 12);
      expect(highlighted(tester), 'Song 11');
      await pressMenu(tester);
      expect(title(tester), NowPlayingScreen.title);
      expect(highlighted(tester), isNull);
      expect(rows(tester).first, 'Song 0');
      // Center goes on at once, and plays nothing.
      await pressCenter(tester);
      expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
      expect(player.commands, isEmpty);
      await turnWheel(tester, 1);
      expect(highlighted(tester), isNotNull);
      await pressMenu(tester);
      expect(highlighted(tester), isNull);
      await pressMenu(tester);
      expect(title(tester), 'Menu');
    });

    testWidgets('MENU just as the highlight goes doesn\'t leave', (
      WidgetTester tester,
    ) async {
      await start(
        tester,
        withLyrics: false,
        root: const ListSpec(
          title: 'Menu',
          items: <ListItem>[
            ListItem(title: 'Now Playing', opens: NowPlayingSpec()),
          ],
        ),
      );
      await pressCenter(tester);
      await pressCenter(tester);
      await turnWheel(tester, 1);
      await tester.pump(UpNextPanel.highlightDelay);
      expect(highlighted(tester), isNull);
      await pressMenu(tester);
      expect(title(tester), NowPlayingScreen.title);
      await tester.pump(UpNextPanel.pressRest);
      await pressMenu(tester);
      expect(title(tester), 'Menu');
    });

    testWidgets('turning back past the first row takes the highlight away', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await turnWheel(tester, 2);
      await turnWheel(tester, -5);
      expect(highlighted(tester), isNull);
      // Two rows down, one up, and off.
      expect(haptics.ticks, 4);
      await pressCenter(tester);
      expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
      expect(player.commands, isEmpty);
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

      // Back past the first row takes the highlight away, so center switches
      // the panel again.
      ClickWheel wheel() => tester.widget(find.byType(ClickWheel));
      wheel().onAdjust!(-1);
      await tester.pumpAndSettle();
      expect(highlighted(tester), 'Amber');
      expect(wheel().semanticsValue?.decreased, 'Up Next, 4 songs');
      expect(wheel().onAdjust!(-1), isTrue);
      await tester.pumpAndSettle();
      expect(highlighted(tester), isNull);
      expect(wheel().semanticsValue?.value, 'Up Next, 4 songs');
      expect(wheel().onAdjust!(-1), isFalse);
      await pressCenter(tester);
      expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
      expect(player.commands, isEmpty);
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

  group('choosing a song', () {
    /// Presses the center button without letting time pass.
    Future<void> choose(WidgetTester tester) async {
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pump();
    }

    /// Lets the player be, and the list check that the song stays.
    Future<void> settle(WidgetTester tester) async {
      await tester.pump(UpNextJump.settle);
      await tester.pump();
      await tester.pump(UpNextSource.settleDelay);
      await tester.pump();
    }

    /// Holds the center button while music plays, which never settles.
    Future<void> hold(WidgetTester tester) async {
      final TestGesture finger = await tester.startGesture(
        tester.getCenter(find.byType(ClickWheel)),
      );
      await tester.pump(ClickWheel.defaultHoldDuration);
      await finger.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text(GetInfo.title), findsOneWidget);
    }

    int skips() =>
        player.commands.where((Object command) => command == 'next').length;

    /// The songs each play asked for, from the one chosen on.
    List<List<String>> plays() => <List<String>>[
      for (final PlayRequest request in player.requests)
        if (request case PlayTrackList(
          :final List<String> uris,
          :final int index,
        ))
          <String>[
            for (final String uri in uris.skip(index)) uri.split(':').last,
          ],
    ];

    /// Opens the page while music plays, with row [row] highlighted.
    Future<void> openPlaying(WidgetTester tester, {int row = 0}) async {
      player.isPaused = true;
      await open(tester);
      await turnWheel(tester, row + 1);
      player
        ..isPaused = false
        ..reportCurrent(position: const Duration(minutes: 1));
      await tester.pump();
    }

    /// Stops the music, so nothing animates at the end of a test.
    Future<void> stop(WidgetTester tester) async {
      player
        ..isPaused = true
        ..reportCurrent();
      await tester.pump(const Duration(seconds: 5));
    }

    testWidgets('plays it, keeps the rest, and leaves the panel open', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester, row: 2);
      await choose(tester);
      await settle(tester);

      expect(skips(), 0);
      expect(plays(), <List<String>>[
        <String>['Copper', 'Dial Tone'],
      ]);
      expect(player.current.name, 'Copper');
      expect(player.upcoming.single!.name, 'Dial Tone');
      expect(panel(tester), NowPlayingPanel.upNext);
      expect(highlighted(tester), isNull);
      await stop(tester);
    });

    testWidgets('no press is lost once its highlight has gone', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester, row: 1);
      await choose(tester);
      await settle(tester);
      expect(highlighted(tester), isNull);
      // When the highlight would have gone by itself.
      const Duration step = Duration(milliseconds: 100);
      for (
        Duration waited = Duration.zero;
        waited < UpNextPanel.highlightDelay * 1.2;
        waited += step
      ) {
        await tester.pump(step);
        final UpNextPanelState state = tester.state(find.byType(UpNextPanel));
        expect(state.pressed.isMine, isFalse, reason: 'after $waited');
      }
      await choose(tester);
      expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
      await stop(tester);
    });

    testWidgets('the row says so until it plays, and the list stays', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester, row: 2);
      player.reportsSkips = false;
      await choose(tester);
      await tester.pump(const Duration(seconds: 3));
      expect(rows(tester), hasLength(4));
      final ClickWheel wheel = tester.widget(find.byType(ClickWheel));
      expect(
        wheel.semanticsValue?.value,
        'Copper, ${UpNextSource.startingDetail}',
      );
      expect(highlighted(tester), 'Copper');

      player.reportCurrent();
      await tester.pump();
      expect(rows(tester), <String>['Dial Tone']);
      await settle(tester);
      expect(plays(), hasLength(1));
      await stop(tester);
    });

    testWidgets('any other command, or leaving, stops it', (
      WidgetTester tester,
    ) async {
      final Map<String, Future<void> Function()> ways =
          <String, Future<void> Function()>{
            'play/pause': () => tester.tapAt(wheelPoint(tester, 90)),
            'next': () => tester.tapAt(wheelPoint(tester, 0)),
            'previous': () => tester.tapAt(wheelPoint(tester, 180)),
            'its options': () => hold(tester),
            'closing it': () => tester.pumpWidget(const SizedBox.shrink()),
            'the background': () async {
              for (final AppLifecycleState state in <AppLifecycleState>[
                AppLifecycleState.inactive,
                AppLifecycleState.hidden,
                AppLifecycleState.inactive,
                AppLifecycleState.resumed,
              ]) {
                tester.binding.handleAppLifecycleStateChanged(state);
              }
            },
          };
      for (final MapEntry<String, Future<void> Function()> way
          in ways.entries) {
        player = FakeQueuePlayer(
          fakeTrack('Midnight Drive'),
          songs(<String>['Amber', 'Bridges', 'Copper', 'Dial Tone']),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await openPlaying(tester, row: 3);
        player.reportsSkips = false;
        await choose(tester);
        expect(player.requests, hasLength(1), reason: way.key);
        await way.value();
        await tester.pump();
        final int sent = player.commands.length;
        // The song shows only now.
        player.reportCurrent();
        await tester.pump();
        await tester.pump(const Duration(seconds: 20));
        expect(player.commands, hasLength(sent), reason: way.key);
        await stop(tester);
      }
    });

    testWidgets('choosing another on the way goes there instead', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester, row: 1);
      player.reportsSkips = false;
      await choose(tester);
      await turnWheel(tester, 2, settle: false);
      await choose(tester);
      player
        ..reportsSkips = true
        ..reportCurrent();
      await tester.pump();
      await settle(tester);
      expect(player.current.name, 'Dial Tone');
      expect(plays().last, <String>['Dial Tone']);
      expect(panel(tester), NowPlayingPanel.upNext);
      expect(highlighted(tester), isNull);
      await stop(tester);
    });

    testWidgets('choosing another during the rest at the end goes on to it', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester);
      await choose(tester);
      expect(player.current.name, 'Amber');
      await tester.pump(const Duration(milliseconds: 300));
      expect(panel(tester), NowPlayingPanel.upNext);
      await turnWheel(tester, 3, settle: false);
      await tester.pump();
      expect(highlighted(tester), 'Dial Tone');
      await choose(tester);

      await tester.pump(UpNextJump.settle);
      await tester.pump();
      await settle(tester);
      expect(player.current.name, 'Dial Tone');
      expect(skips(), 1);
      expect(plays(), hasLength(1));
      expect(panel(tester), NowPlayingPanel.upNext);
      expect(highlighted(tester), isNull);
      await stop(tester);
    });

    testWidgets('choosing again right after it was stopped plays that', (
      WidgetTester tester,
    ) async {
      final Map<String, Future<void> Function()> ways =
          <String, Future<void> Function()>{
            'play/pause': () => tester.tapAt(wheelPoint(tester, 90)),
            'the background': () async {
              for (final AppLifecycleState state in <AppLifecycleState>[
                AppLifecycleState.inactive,
                AppLifecycleState.hidden,
                AppLifecycleState.inactive,
                AppLifecycleState.resumed,
              ]) {
                tester.binding.handleAppLifecycleStateChanged(state);
              }
            },
            'its options': () async {
              await hold(tester);
              await tester.tapAt(wheelPoint(tester, -90));
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 250));
            },
          };
      for (final MapEntry<String, Future<void> Function()> way
          in ways.entries) {
        await tester.pumpWidget(const SizedBox.shrink());
        player = FakeQueuePlayer(
          fakeTrack('Midnight Drive'),
          songs(<String>['Amber', 'Bridges', 'Copper', 'Dial Tone']),
        );
        await openPlaying(tester, row: 2);
        player.ignoresPlays = true;
        await choose(tester);
        await way.value();
        await tester.pump();
        await choose(tester);
        await tester.pump();
        expect(
          find.text(UpNextSource.startingDetail),
          findsOneWidget,
          reason: way.key,
        );

        // The stopped one notices within a second, and the new one goes on,
        // or tries again if it did before.
        player.ignoresPlays = false;
        for (int i = 0; i < 8; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        await settle(tester);
        expect(player.current.name, 'Copper', reason: way.key);
        expect(highlighted(tester), isNull, reason: way.key);
        expect(player.isPaused, isFalse, reason: way.key);
        await stop(tester);
      }
    });

    testWidgets('the last song leaves no message while it starts', (
      WidgetTester tester,
    ) async {
      player.upcoming = songs(<String>['Amber']);
      await openPlaying(tester);
      await choose(tester);
      await tester.pump();
      expect(rows(tester), isEmpty);
      expect(find.text(UpNextSource.emptyMessage), findsNothing);
      await settle(tester);
      expect(panel(tester), NowPlayingPanel.upNext);
      expect(highlighted(tester), isNull);
      await stop(tester);
    });

    testWidgets('the same song again is told from the one playing', (
      WidgetTester tester,
    ) async {
      player.upcoming = songs(<String>['Midnight Drive', 'Amber']);
      await openPlaying(tester);
      await choose(tester);
      expect(player.commands, isEmpty);
      await tester.pump(UpNextJump.repeatDelay);
      await tester.pump();
      expect(skips(), 1);
      await settle(tester);
      expect(rows(tester), <String>['Amber']);
      expect(player.requests, isEmpty);
      await stop(tester);
    });

    testWidgets('an entry without a row before it doesn\'t matter', (
      WidgetTester tester,
    ) async {
      player.upcoming = <SpotifyTrack?>[
        null,
        ...songs(<String>['Amber', 'Bridges']),
      ];
      await openPlaying(tester);
      await choose(tester);
      await settle(tester);
      expect(player.current.name, 'Amber');
      expect(plays().single, <String>['Amber', 'Bridges']);
      await stop(tester);
    });

    testWidgets('that never shows is started once more, and then told', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester, row: 1);
      player.reportsSkips = false;
      await choose(tester);
      // Late news of the song before.
      player.report(
        const PlayerState(
          trackUri: 'spotify:track:Midnight Drive',
          trackName: 'Midnight Drive',
          artistName: 'Test Artist',
          albumName: '',
          position: Duration(minutes: 1, seconds: 1),
          duration: Duration(minutes: 3),
          isPaused: false,
        ),
      );
      await tester.pump(const Duration(seconds: 3));
      expect(plays(), hasLength(1));
      await tester.pump(UpNextJump.startTimeout);
      await tester.pump();
      expect(plays(), hasLength(2));
      expect(find.text(const SongNotStarted().message), findsNothing);

      await tester.pump(UpNextJump.startTimeout);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(plays(), hasLength(2));
      expect(find.text(const SongNotStarted().message), findsOneWidget);
      expect(panel(tester), NowPlayingPanel.upNext);
      await tester.pump(UpNextSource.settleDelay);
      expect(player.reads, greaterThan(1));
      await stop(tester);
    });

    testWidgets('that doesn\'t stay is started once more', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester, row: 1);
      await choose(tester);
      expect(player.current.name, 'Bridges');
      player
        ..advance()
        ..reportCurrent();
      await tester.pump(UpNextJump.settle);
      await tester.pump();
      expect(plays(), hasLength(2));
      await settle(tester);
      expect(player.current.name, 'Bridges');
      expect(rows(tester), <String>['Copper', 'Dial Tone']);
      await stop(tester);
    });

    testWidgets('whose followers Spotify drops says so', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester, row: 1);
      await choose(tester);
      // What Spotify plays next after all.
      player.upcoming = songs(<String>['Elsewhere', 'Far Off']);
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(player.current.name, 'Bridges');
      expect(find.text(const SongsNotKept().message), findsOneWidget);
      expect(rows(tester), <String>['Elsewhere', 'Far Off']);
      await stop(tester);
    });

    testWidgets('that the user queued is skipped to, unless stopped', (
      WidgetTester tester,
    ) async {
      for (final bool stops in <bool>[false, true]) {
        await tester.pumpWidget(const SizedBox.shrink());
        player = FakeQueuePlayer(
          fakeTrack('Midnight Drive'),
          songs(<String>['Amber', 'Bridges']),
        );
        await open(tester);
        final RotorSpotify spotify = SpotifyScope.maybeOf(
          tester.element(find.byType(NowPlayingScreen)),
        )!;
        for (final String name in <String>['One', 'Two', 'Three']) {
          await spotify.addToUpNext('spotify:track:$name');
        }
        await tester.pump(UpNextSource.settleDelay);
        await tester.pump();
        expect(rows(tester).take(4), <String>['One', 'Two', 'Three', 'Amber']);
        await turnWheel(tester, 3);
        player
          ..isPaused = false
          ..skipGate = Completer<void>()
          ..reportCurrent(position: const Duration(minutes: 1));
        await tester.pump();
        await choose(tester);
        expect(skips(), 1);
        if (stops) {
          await tester.tapAt(wheelPoint(tester, 90));
          await tester.pump();
        }
        player.skipGate!.complete();
        player.skipGate = null;
        await tester.pump();
        await settle(tester);
        expect(skips(), stops ? 1 : 3);
        expect(plays(), isEmpty);
        if (!stops) {
          expect(player.current.name, 'Three');
          expect(rows(tester), <String>['Amber', 'Bridges']);
        }
        await stop(tester);
      }
    });

    testWidgets('by another artist with the same title is another song', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester, row: 1);
      player.ignoresPlays = true;
      await choose(tester);
      player.report(
        const PlayerState(
          trackUri: 'spotify:track:another',
          trackName: 'Bridges',
          artistName: 'Someone Else',
          albumName: '',
          position: Duration.zero,
          duration: Duration(minutes: 3),
          isPaused: false,
        ),
      );
      await tester.pump();
      expect(rows(tester), hasLength(4));
      player.ignoresPlays = false;
      await tester.pump(UpNextJump.startsWithin);
      await tester.pump(UpNextJump.wrongAfter);
      await tester.pump();
      await settle(tester);
      expect(player.current.name, 'Bridges');
      expect(plays(), hasLength(2));
      await stop(tester);
    });

    testWidgets('a song further on in an album in order is one command', (
      WidgetTester tester,
    ) async {
      final List<SpotifyTrack> album = <SpotifyTrack>[
        for (final (int i, String name) in <String>[
          'Midnight Drive',
          'Amber',
          'Bridges',
          'Copper',
          'Dial Tone',
        ].indexed)
          fakeTrack(name).atPosition(i),
      ];
      const String uri = 'spotify:album:night';
      for (final bool isShuffling in <bool>[false, true]) {
        await tester.pumpWidget(const SizedBox.shrink());
        player = FakeQueuePlayer(album.first, album.sublist(1))
          ..contextUri = uri
          ..isShuffling = isShuffling;
        await open(tester);
        final RotorSpotify spotify = SpotifyScope.maybeOf(
          tester.element(find.byType(NowPlayingScreen)),
        )!;
        spotify.cache.list<SpotifyTrack>(
          'album:night',
          () async => throw StateError('Loaded already'),
          first: SpotifyPage<SpotifyTrack>(items: album, total: album.length),
        );
        await turnWheel(tester, 4);
        player
          ..isPaused = false
          ..reportCurrent(position: const Duration(minutes: 1));
        await tester.pump();
        await choose(tester);
        await settle(tester);
        expect(player.current.name, 'Dial Tone');
        expect(panel(tester), NowPlayingPanel.upNext);
        expect(highlighted(tester), isNull);
        expect(skips(), 0);
        expect(
          player.requests.single,
          isShuffling
              ? isA<PlayTrackList>()
              : isA<PlayInContext>().having(
                  (PlayInContext request) => request.contextUri,
                  'the album',
                  uri,
                ),
        );
        await stop(tester);
      }
    });

    testWidgets('paused music plays once it\'s there', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await turnWheel(tester, 1);
      await choose(tester);
      expect(player.commands, <Object>['next']);
      await settle(tester);
      expect(player.commands, <Object>['next', 'playPause']);
      expect(player.isPaused, isFalse);
      await stop(tester);
    });

    testWidgets('an error stops it and keeps the list', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester, row: 2);
      player.error = const ConnectionLost();
      await choose(tester);
      await settle(tester);
      expect(player.requests, hasLength(1));
      expect(panel(tester), NowPlayingPanel.upNext);
      expect(rows(tester), hasLength(4));
      await tester.pump(const Duration(seconds: 5));
      await stop(tester);
    });
  });

  group('a press as the highlight goes', () {
    Future<TestGesture> touchCenter(WidgetTester tester) =>
        tester.startGesture(tester.getCenter(find.byType(ClickWheel)));

    /// Highlights the second row, and waits until just before that ends.
    Future<void> almostGone(WidgetTester tester) async {
      await open(tester);
      // Settling would take some of the time.
      await turnWheel(tester, 2, settle: false);
      await tester.pump(
        UpNextPanel.highlightDelay - const Duration(milliseconds: 100),
      );
      expect(highlighted(tester), 'Bridges');
    }

    /// Lets a song start, if one was chosen, and stops the music.
    Future<void> finish(WidgetTester tester) async {
      await tester.pump(UpNextJump.settle);
      await tester.pump();
      player
        ..isPaused = true
        ..reportCurrent();
      await tester.pump(const Duration(seconds: 5));
    }

    testWidgets('plays the song highlighted when it began', (
      WidgetTester tester,
    ) async {
      await almostGone(tester);
      final TestGesture finger = await touchCenter(tester);
      await tester.pump(const Duration(milliseconds: 200));
      expect(highlighted(tester), 'Bridges');
      await finger.up();
      await tester.pump();
      await tester.pump();
      expect(player.current.name, 'Bridges');
      expect(panel(tester), NowPlayingPanel.upNext);
      await finish(tester);
    });

    testWidgets('that becomes a hold opens that song\'s options', (
      WidgetTester tester,
    ) async {
      await almostGone(tester);
      await holdCenter(tester);
      expect(title(tester), 'Bridges');
      expect(player.commands, isEmpty);
    });

    testWidgets('does nothing when that song started meanwhile', (
      WidgetTester tester,
    ) async {
      for (final bool holds in <bool>[false, true]) {
        await tester.pumpWidget(const SizedBox.shrink());
        player = FakeQueuePlayer(
          fakeTrack('Midnight Drive'),
          songs(<String>['Amber', 'Bridges']),
        );
        await open(tester);
        await turnWheel(tester, 1);
        final TestGesture finger = await touchCenter(tester);
        await advance(tester);
        if (holds) {
          await tester.pump(ClickWheel.defaultHoldDuration);
        }
        await finger.up();
        await tester.pumpAndSettle();
        expect(player.commands, isEmpty);
        expect(panel(tester), NowPlayingPanel.upNext);
        expect(title(tester), NowPlayingScreen.title);
      }
    });

    testWidgets('does nothing right after, and then switches the panel', (
      WidgetTester tester,
    ) async {
      await almostGone(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(highlighted(tester), isNull);
      await pressCenter(tester);
      await holdCenter(tester);
      expect(panel(tester), NowPlayingPanel.upNext);
      expect(title(tester), NowPlayingScreen.title);
      expect(player.commands, isEmpty);

      await tester.pump(UpNextPanel.pressRest);
      await pressCenter(tester);
      expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
    });

    testWidgets('twice on the first row plays it and stays', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await turnWheel(tester, 1);
      for (int i = 0; i < 2; i++) {
        await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(player.current.name, 'Amber');
      expect(panel(tester), NowPlayingPanel.upNext);
      expect(
        player.commands.where((Object command) => command == 'next'),
        hasLength(1),
      );
      await finish(tester);
    });

    testWidgets('goes by its own touch while another finger rests', (
      WidgetTester tester,
    ) async {
      await open(tester);
      // The other finger lands after the first, so the wheel ignores it.
      final TestGesture first = await tester.startGesture(
        wheelPoint(tester, 0),
      );
      final TestGesture resting = await tester.startGesture(
        wheelPoint(tester, 180),
      );
      await first.cancel();
      await turnWheel(tester, 2);
      expect(highlighted(tester), 'Bridges');
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pump();
      await tester.pump();
      expect(player.current.name, 'Bridges');
      expect(panel(tester), NowPlayingPanel.upNext);
      await resting.cancel();
      await finish(tester);
    });

    testWidgets('a finger resting on the wheel keeps the highlight', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await turnWheel(tester, 1);
      final TestGesture finger = await tester.startGesture(
        wheelPoint(tester, 0),
      );
      await tester.pump(UpNextPanel.highlightDelay * 3);
      expect(highlighted(tester), 'Amber');
      await finger.cancel();
      await tester.pump(UpNextPanel.highlightDelay);
      expect(highlighted(tester), isNull);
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

  group('shuffle changing elsewhere', () {
    /// Opens the panel with shuffle off.
    Future<void> openInOrder(WidgetTester tester) async {
      player.isShuffling = false;
      await open(tester);
      expect(player.reads, 1);
    }

    /// Turns shuffle on or off, and Spotify plays another order.
    Future<void> shuffle(WidgetTester tester, {required bool on}) async {
      player
        ..isShuffling = on
        ..upcoming = player.upcoming.reversed.toList()
        ..reportCurrent(position: const Duration(minutes: 1));
      await tester.pump();
    }

    Future<void> settle(WidgetTester tester) async {
      await tester.pump(UpNextSource.settleDelay);
      await tester.pump();
    }

    const List<String> reversed = <String>[
      'Dial Tone',
      'Copper',
      'Bridges',
      'Amber',
    ];

    testWidgets('reads the list once more, each time', (
      WidgetTester tester,
    ) async {
      await openInOrder(tester);
      final List<String> before = rows(tester);
      await shuffle(tester, on: true);
      // What shows stays until the answer comes.
      expect(rows(tester), before);
      expect(player.reads, 1);
      await settle(tester);
      expect(rows(tester), reversed);
      expect(player.reads, 2);
      await tester.pump(const Duration(minutes: 5));
      expect(player.reads, 2);

      await shuffle(tester, on: false);
      await settle(tester);
      expect(rows(tester), before);
      expect(player.reads, 3);
    });

    testWidgets('twice in a row reads it once', (WidgetTester tester) async {
      await openInOrder(tester);
      await shuffle(tester, on: true);
      await tester.pump(const Duration(milliseconds: 300));
      await shuffle(tester, on: false);
      await settle(tester);
      await tester.pump(const Duration(seconds: 5));
      expect(player.reads, 2);
    });

    testWidgets('with a new song at the same time reads it once', (
      WidgetTester tester,
    ) async {
      for (final String order in <String>['one', 'shuffle', 'song']) {
        await tester.pumpWidget(const SizedBox.shrink());
        player = FakeQueuePlayer(
          fakeTrack('Midnight Drive'),
          songs(<String>['Amber', 'Bridges', 'Copper', 'Dial Tone']),
        );
        await openInOrder(tester);
        switch (order) {
          case 'one':
            player.isShuffling = true;
            await advance(tester);
          case 'shuffle':
            await shuffle(tester, on: true);
            await tester.pump(const Duration(milliseconds: 100));
            await advance(tester);
          case 'song':
            await advance(tester);
            await tester.pump(const Duration(milliseconds: 100));
            await shuffle(tester, on: true);
        }
        await settle(tester);
        await tester.pump(const Duration(seconds: 5));
        expect(player.reads, 2, reason: order);
      }
    });

    testWidgets('drops an answer that was on its way', (
      WidgetTester tester,
    ) async {
      player.isShuffling = false;
      final Completer<void> gate = player.queueGate = Completer<void>();
      await start(tester, withLyrics: false);
      await pressCenter(tester);
      await shuffle(tester, on: true);
      player.queueGate = null;
      gate.complete();
      await tester.pump();
      expect(rows(tester), isEmpty);
      await settle(tester);
      expect(rows(tester), reversed);
      expect(player.reads, 2);
    });

    testWidgets('reads nothing when Spotify only starts or stops telling', (
      WidgetTester tester,
    ) async {
      await open(tester);
      for (final bool? isShuffling in <bool?>[true, null, false]) {
        player
          ..isShuffling = isShuffling
          ..reportCurrent(position: const Duration(minutes: 1));
        await tester.pump(const Duration(seconds: 5));
      }
      expect(player.reads, 1);
    });

    testWidgets('reads nothing while the panel is closed', (
      WidgetTester tester,
    ) async {
      await openInOrder(tester);
      await shuffle(tester, on: true);
      // Closed before the read, and then while it's closed.
      await pressCenter(tester);
      expect(panel(tester), isNot(NowPlayingPanel.upNext));
      await tester.pump(const Duration(seconds: 5));
      await shuffle(tester, on: false);
      await tester.pump(const Duration(seconds: 5));
      expect(player.reads, 1);
    });

    testWidgets('waits while another screen is in front', (
      WidgetTester tester,
    ) async {
      await openInOrder(tester);
      await holdCenter(tester);
      await shuffle(tester, on: true);
      await tester.pump(const Duration(seconds: 5));
      expect(player.reads, 1);
      await pressMenu(tester);
      await tester.pump();
      expect(player.reads, 2);
      expect(rows(tester), reversed);
    });

    testWidgets('waits as long as Spotify asks', (WidgetTester tester) async {
      player
        ..isShuffling = false
        ..queueError = const SpotifyRateLimited(
          retryAfter: Duration(seconds: 15),
        );
      await open(tester);
      expect(player.reads, 1);
      player.queueError = null;
      await shuffle(tester, on: true);
      await tester.pump(const Duration(seconds: 12));
      expect(player.reads, 1);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(player.reads, 2);
      expect(rows(tester), reversed);
      await tester.pump(UpNextPanel.retryDelay * 2);
      expect(player.reads, 2);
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
      await start(tester, withLyrics: false);
      // Settling would take some of the time until the next try.
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pump();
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
        lessThanOrEqualTo(
          tester.getRect(find.byType(NowPlayingScreen)).bottom + 0.5,
        ),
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

    testWidgets('on their way leave the wheel nothing to do', (
      WidgetTester tester,
    ) async {
      await start(tester, withLyrics: false);
      player.queueGate = Completer<void>();
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      // Also before the panel is there.
      await turnWheel(tester, 2, settle: false);
      await tester.pump();
      await turnWheel(tester, 2, settle: false);
      await tester.pump(NowPlayingScreen.seekDelay);
      expect(find.text(ListScreen.loadingMessage), findsOneWidget);
      expect(haptics.ticks, 0);
      expect(player.seeks, isEmpty);
      final ClickWheel wheel = tester.widget(find.byType(ClickWheel));
      expect(wheel.semanticsValue?.value, ListScreen.loadingMessage);
      expect(wheel.semanticsValue?.increased, ListScreen.loadingMessage);

      player.queueGate!.complete();
      await tester.pumpAndSettle();
      await turnWheel(tester, 1);
      expect(highlighted(tester), 'Amber');
      expect(haptics.ticks, 1);
      expect(player.seeks, isEmpty);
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
        expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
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
