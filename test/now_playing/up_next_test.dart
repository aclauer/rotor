import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/lyrics/lyrics_view.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/now_playing/page_dots.dart';
import 'package:rotor/src/now_playing/up_next.dart';
import 'package:rotor/src/now_playing/up_next_jump.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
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
    RotorSettings? settings,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    player.reportCurrent(position: const Duration(minutes: 1));
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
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

    int skips() =>
        player.commands.where((Object command) => command == 'next').length;

    /// Opens the page while music plays, with row [row] highlighted.
    Future<void> openPlaying(WidgetTester tester, {int row = 0}) async {
      player.isPaused = true;
      await open(tester);
      await turnWheel(tester, row);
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

    testWidgets('plays it, keeps the rest, and shows the cover', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester, row: 2);
      await choose(tester);
      await settle(tester);

      expect(player.commands, <Object>['next', 'next', 'next']);
      expect(player.current.name, 'Copper');
      expect(player.upcoming.single!.name, 'Dial Tone');
      expect(page(tester), NowPlayingPage.cover);
      await stop(tester);
    });

    testWidgets('the rows go as their songs pass, and the row says so', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester, row: 2);
      player.reportsSkips = false;
      await choose(tester);
      await tester.pump();
      expect(rows(tester), hasLength(4));
      final ClickWheel wheel = tester.widget(find.byType(ClickWheel));
      expect(
        wheel.semanticsValue?.value,
        'Copper, ${UpNextSource.startingDetail}',
      );

      player.reportCurrent();
      await tester.pump();
      expect(rows(tester).first, 'Bridges');
      expect(highlighted(tester), 'Copper');
      expect(skips(), 2);
      await tester.tapAt(wheelPoint(tester, -90));
      await stop(tester);
      expect(skips(), 2);
      expect(page(tester), NowPlayingPage.cover);
    });

    testWidgets('any other command, or leaving, stops it', (
      WidgetTester tester,
    ) async {
      final Map<String, Future<void> Function()> ways =
          <String, Future<void> Function()>{
            'play/pause': () => tester.tapAt(wheelPoint(tester, 90)),
            'next': () => tester.tapAt(wheelPoint(tester, 0)),
            'previous': () => tester.tapAt(wheelPoint(tester, 180)),
            'menu': () => tester.tapAt(wheelPoint(tester, -90)),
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
        expect(skips(), 1, reason: way.key);
        await way.value();
        await tester.pump();
        final int sent = player.commands.length;
        // The skip shows only now.
        player.reportCurrent();
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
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
      expect(skips(), 4);
      expect(page(tester), NowPlayingPage.cover);
      await stop(tester);
    });

    testWidgets('choosing another during the rest at the end goes on to it', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester);
      await choose(tester);
      expect(player.current.name, 'Amber');
      await tester.pump(const Duration(milliseconds: 300));
      expect(page(tester), NowPlayingPage.upNext);
      await turnWheel(tester, 2, settle: false);
      await tester.pump();
      expect(highlighted(tester), 'Dial Tone');
      await choose(tester);

      await tester.pump(UpNextJump.settle);
      await tester.pump();
      await settle(tester);
      expect(player.current.name, 'Dial Tone');
      expect(skips(), 4);
      expect(page(tester), NowPlayingPage.cover);
      await stop(tester);
    });

    testWidgets('leaving while the experiment pauses sends nothing more', (
      WidgetTester tester,
    ) async {
      final RotorSettings settings = RotorSettings.inMemory()
        ..toggle(BoolSetting.pausesToSkip);
      addTearDown(settings.dispose);
      await start(tester, withLyrics: false, settings: settings);
      await pressCenter(tester);
      player
        ..isPaused = false
        ..reportCurrent(position: const Duration(minutes: 1))
        ..toggleGate = Completer<void>();
      await tester.pump();
      await choose(tester);
      await tester.tapAt(wheelPoint(tester, -90));
      await tester.pump();
      player.toggleGate!.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
      expect(skips(), 0);
      expect(player.isPaused, isFalse);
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
            'leaving the page': () async {
              await tester.tapAt(wheelPoint(tester, -90));
              // The skip already sent shows, so the list matches again.
              player.reportCurrent();
              await tester.pump();
              await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
              await tester.pump();
              await tester.pump();
              await turnWheel(tester, 1, settle: false);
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
        player.reportsSkips = false;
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
        expect(page(tester), NowPlayingPage.upNext, reason: way.key);

        // The stopped one's skip shows, or not, and then the new one goes on.
        player
          ..reportsSkips = true
          ..reportCurrent();
        await tester.pump(UpNextJump.stepTimeout);
        await tester.pump();
        await settle(tester);
        await settle(tester);
        expect(player.current.name, 'Copper', reason: way.key);
        expect(page(tester), NowPlayingPage.cover, reason: way.key);
        expect(player.isPaused, isFalse, reason: way.key);
        await stop(tester);
      }
    });

    testWidgets('a slow check for the album doesn\'t hold it up', (
      WidgetTester tester,
    ) async {
      final List<SpotifyTrack> album = <SpotifyTrack>[
        fakeTrack('Midnight Drive').atPosition(0),
        for (int i = 0; i < 4; i++)
          fakeTrack(<String>['Amber', 'Bridges', 'Copper', 'Dial Tone'][i])
              .atPosition(i + 1),
      ];
      player
        ..contextUri = 'spotify:album:night'
        ..orderGate = Completer<void>();
      await open(tester);
      SpotifyScope.maybeOf(tester.element(find.byType(NowPlayingScreen)))!.cache
          .list<SpotifyTrack>(
            'album:night',
            () async => throw StateError('Loaded already'),
            first: SpotifyPage<SpotifyTrack>(items: album, total: album.length),
          );
      await turnWheel(tester, 3);
      player
        ..isPaused = false
        ..reportCurrent(position: const Duration(minutes: 1));
      await tester.pump();
      await choose(tester);
      expect(skips(), 0);
      await tester.pump(UpNextJump.contextTimeout);
      await tester.pump();
      await settle(tester);
      expect(skips(), 4);
      expect(player.current.name, 'Dial Tone');
      await stop(tester);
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
      expect(page(tester), NowPlayingPage.cover);
      await stop(tester);
    });

    testWidgets('the same song twice in a row is two skips', (
      WidgetTester tester,
    ) async {
      player.upcoming = songs(<String>['Amber', 'Amber', 'Bridges']);
      await openPlaying(tester, row: 2);
      await choose(tester);
      expect(skips(), 1);
      await tester.pump(UpNextJump.repeatDelay);
      await tester.pump();
      await settle(tester);
      expect(player.current.name, 'Bridges');
      expect(skips(), 3);
      await stop(tester);
    });

    testWidgets('stops at the song when Spotify passes others by itself', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester, row: 2);
      player.upcoming.removeAt(1);
      await choose(tester);
      await settle(tester);
      expect(player.current.name, 'Copper');
      expect(skips(), 2);
      await stop(tester);
    });

    testWidgets('an entry without a row counts once something else plays', (
      WidgetTester tester,
    ) async {
      for (final bool plays in <bool>[true, false]) {
        await tester.pumpWidget(const SizedBox.shrink());
        player = FakeQueuePlayer(fakeTrack('Midnight Drive'), <SpotifyTrack?>[
          null,
          ...songs(<String>['Amber', 'Bridges']),
        ]);
        await openPlaying(tester, row: 1);
        if (plays) {
          player.upcoming[0] = fakeTrack('Local File');
        }
        await choose(tester);
        await settle(tester);
        expect(player.current.name, 'Bridges');
        expect(skips(), plays ? 3 : 2);
        await stop(tester);
      }
    });

    testWidgets('a report of the song before isn\'t taken for the next', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester, row: 1);
      player.reportsSkips = false;
      await choose(tester);
      // Late news of the song before the skip.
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
      await tester.pump(const Duration(seconds: 1));
      expect(skips(), 1);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));

      // Nothing else came: it gave up, and the list is read again.
      expect(skips(), 1);
      expect(page(tester), NowPlayingPage.upNext);
      expect(player.reads, greaterThan(1));
      await stop(tester);
    });

    testWidgets('a song that doesn\'t stay keeps the list open', (
      WidgetTester tester,
    ) async {
      await openPlaying(tester);
      await choose(tester);
      expect(player.current.name, 'Amber');
      player
        ..advance()
        ..reportCurrent();
      await settle(tester);
      expect(page(tester), NowPlayingPage.upNext);
      expect(rows(tester), <String>['Copper', 'Dial Tone']);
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
      for (final String? inOrder in <String?>[uri, null]) {
        await tester.pumpWidget(const SizedBox.shrink());
        player = FakeQueuePlayer(album.first, album.sublist(1))
          ..contextUri = uri
          ..orderedContext = inOrder;
        await open(tester);
        final RotorSpotify spotify = SpotifyScope.maybeOf(
          tester.element(find.byType(NowPlayingScreen)),
        )!;
        spotify.cache.list<SpotifyTrack>(
          'album:night',
          () async => throw StateError('Loaded already'),
          first: SpotifyPage<SpotifyTrack>(items: album, total: album.length),
        );
        await turnWheel(tester, 3);
        player
          ..isPaused = false
          ..reportCurrent(position: const Duration(minutes: 1));
        await tester.pump();
        await choose(tester);
        await settle(tester);
        expect(player.current.name, 'Dial Tone');
        expect(page(tester), NowPlayingPage.cover);
        // Shuffled, it skips.
        expect(player.requests, hasLength(inOrder == null ? 0 : 1));
        expect(skips(), inOrder == null ? 4 : 0);
        await stop(tester);
      }
    });

    testWidgets('paused music plays once it\'s there', (
      WidgetTester tester,
    ) async {
      await open(tester);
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
      expect(skips(), 1);
      expect(page(tester), NowPlayingPage.upNext);
      expect(rows(tester), hasLength(4));
      await tester.pump(const Duration(seconds: 5));
      await stop(tester);
    });

    testWidgets('the experiment plays again however it ends', (
      WidgetTester tester,
    ) async {
      for (final double? button in <double?>[null, 0]) {
        await tester.pumpWidget(const SizedBox.shrink());
        player = FakeQueuePlayer(
          fakeTrack('Midnight Drive'),
          songs(<String>['Amber', 'Bridges']),
        );
        final RotorSettings settings = RotorSettings.inMemory()
          ..toggle(BoolSetting.pausesToSkip);
        addTearDown(settings.dispose);
        await start(tester, withLyrics: false, settings: settings);
        await pressCenter(tester);
        await turnWheel(tester, 1);
        player
          ..isPaused = false
          ..reportCurrent(position: const Duration(minutes: 1))
          ..reportsSkips = false;
        await tester.pump();
        await choose(tester);
        expect(player.isPaused, isTrue);
        if (button != null) {
          await tester.tapAt(wheelPoint(tester, button));
        }
        await tester.pump(UpNextJump.stepTimeout);
        await tester.pump();
        await settle(tester);
        await settle(tester);
        expect(player.isPaused, isFalse);
        await stop(tester);
      }
    });

    testWidgets('the experiment pauses first and plays at the end', (
      WidgetTester tester,
    ) async {
      final RotorSettings settings = RotorSettings.inMemory()
        ..toggle(BoolSetting.pausesToSkip);
      addTearDown(settings.dispose);
      await start(tester, withLyrics: false, settings: settings);
      await pressCenter(tester);
      await turnWheel(tester, 1);
      player
        ..isPaused = false
        ..reportCurrent(position: const Duration(minutes: 1));
      await tester.pump();
      await choose(tester);
      await settle(tester);
      expect(player.commands, <Object>[
        'playPause',
        'next',
        'next',
        'playPause',
      ]);
      expect(player.isPaused, isFalse);
      await stop(tester);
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
      await turnWheel(tester, 2);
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
      expect(title(tester), NowPlayingScreen.upNextTitle);
    }

    testWidgets('shows on the open page, and the highlight stays', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await turnWheel(tester, 2);
      await add(tester);
      expect(player.added, <String>['spotify:track:Copper']);
      expect(rows(tester), <String>[
        'Copper',
        'Amber',
        'Bridges',
        'Copper',
        'Dial Tone',
      ]);
      final ListScreenState list = tester.state(find.byType(ListScreen));
      expect(list.selectedIndex, 3);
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
