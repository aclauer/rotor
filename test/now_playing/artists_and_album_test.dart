import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/library/song_links.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/lyrics/lyrics_panel.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/artists_and_album_panel.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/now_playing/panel_rows.dart';
import 'package:rotor/src/now_playing/panel_tabs.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/hold_hint.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_art.dart';
import '../support/fake_haptics.dart';
import '../support/fake_lyrics.dart';
import '../support/fake_queue.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

/// A song as the player describes it: by its first artist's name only.
PlayerState _playing({
  String id = 'drive',
  String title = 'Midnight Drive',
  String album = 'Night Routes',
  String artist = 'The Placeholders',
  bool isEpisode = false,
  String? uri,
}) => PlayerState(
  trackUri: uri ?? 'spotify:${isEpisode ? 'episode' : 'track'}:$id',
  trackName: title,
  artistName: artist,
  albumName: album,
  imageRef: 'spotify:image:drive',
  position: const Duration(minutes: 1),
  duration: const Duration(minutes: 3),
  isPaused: true,
  isEpisode: isEpisode,
);

/// The same song as Spotify describes it.
SpotifyTrack _full({
  String id = 'drive',
  String album = 'Night Routes',
  List<String> guests = const <String>['Guest'],
}) => SpotifyTrack(
  id: id,
  uri: 'spotify:track:$id',
  name: 'Midnight Drive',
  duration: const Duration(minutes: 3),
  artists: <SpotifyArtist>[
    for (final String name in <String>['The Placeholders', ...guests])
      SpotifyArtist(id: name, uri: 'spotify:artist:$name', name: name),
  ],
  album: SpotifyAlbum(id: album, uri: 'spotify:album:$album', name: album),
);

/// A library whose answers about a song wait for [songGate], if set.
class _Library extends FakeSpotifyLibrary {
  Completer<void>? songGate;

  /// The IDs of the artists whose albums were asked for.
  final List<String> artistsAsked = <String>[];

  @override
  Future<SpotifyPage<SpotifyAlbum>> artistAlbums(
    SpotifyArtist artist,
    SpotifyAlbumGroup group,
  ) {
    artistsAsked.add(artist.id);
    return super.artistAlbums(artist, group);
  }

  /// The IDs of the songs asked for.
  final List<String> songsAsked = <String>[];

  @override
  Future<SpotifyTrack> track(String id) async {
    songsAsked.add(id);
    await songGate?.future;
    return super.track(id);
  }
}

void main() {
  late FakeQueuePlayer player;
  late _Library library;
  late FakeHaptics haptics;
  late RotorSettings settings;

  setUp(() {
    player = FakeQueuePlayer(fakeTrack('drive'), <SpotifyTrack>[]);
    library = _Library()..tracks['drive'] = _full();
    settings = RotorSettings.inMemory();
  });

  Future<void> start(
    WidgetTester tester, {
    PlayerState? playing,
    Phone phone = iPhone17Pro,
    double devicePixelRatio = 3,
    bool largeText = false,
    bool loggedIn = true,
    bool withQueue = true,
    bool withLyrics = true,
    ScreenSpec root = const NowPlayingSpec(),
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    haptics = FakeHaptics();
    settings.set(BoolSetting.largeText, largeText);
    player.report(playing ?? _playing());
    await tester.pumpWidget(
      RotorApp(
        haptics: haptics,
        playback: player,
        settings: settings,
        spotify: fakeSpotify(
          auth: FakeSpotifyAuth(loggedIn: loggedIn),
          library: library,
          queue: withQueue ? player : null,
        ),
        lyrics: withLyrics
            ? LyricsLibrary(
                source: FakeLyricsSource(
                  LyricsText(LyricsKind.synced, fakeLrc(5)),
                ),
              )
            : null,
        root: root,
      ),
    );
    await tester.pumpAndSettle();
  }

  NowPlayingPanel panel(WidgetTester tester) =>
      tester.state<NowPlayingScreenState>(find.byType(NowPlayingScreen)).panel;

  String title(WidgetTester tester) =>
      tester.widget<TitleBar>(find.byType(TitleBar).last).title;

  List<String> rows(WidgetTester tester) => <String>[
    for (final ListRow row in tester.widgetList<ListRow>(find.byType(ListRow)))
      '${row.item.title}, ${row.item.detail}',
  ];

  String? highlighted(WidgetTester tester) => tester
      .widgetList<ListRow>(find.byType(ListRow))
      .where((ListRow row) => row.selected)
      .firstOrNull
      ?.item
      .title;

  int lookups() => library.calls['track'] ?? 0;

  const List<String> atFirst = <String>[
    'The Placeholders, Artist',
    'Night Routes, Album',
  ];
  const List<String> all = <String>[
    'The Placeholders, Artist',
    'Guest, Artist',
    'Night Routes, Album',
  ];

  /// Starts with the panel open. Unless [settled] is false, all artists show.
  Future<void> open(
    WidgetTester tester, {
    bool settled = true,
    Phone phone = iPhone17Pro,
    bool largeText = false,
  }) async {
    settings.setNowPlayingPanel(NowPlayingPanel.artistsAndAlbum.value);
    await start(tester, phone: phone, largeText: largeText);
    expect(find.byType(ArtistsAndAlbumPanel), findsOneWidget);
    if (settled) {
      await tester.pump(ArtistsAndAlbumPanel.settleDelay);
      await tester.pump();
    }
  }

  /// Presses the center button without letting time pass.
  Future<void> press(WidgetTester tester) async {
    await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
    await tester.pump();
  }

  group('the choice', () {
    testWidgets('comes between Up Next and the lyrics', (
      WidgetTester tester,
    ) async {
      await start(tester);
      PanelTabs tabs() => tester.widget<PanelTabs>(find.byType(PanelTabs));
      final List<NowPlayingPanel> order = <NowPlayingPanel>[
        NowPlayingPanel.none,
        NowPlayingPanel.upNext,
        NowPlayingPanel.artistsAndAlbum,
        NowPlayingPanel.lyrics,
      ];
      for (int i = 0; i <= order.length; i++) {
        final int index = i % order.length;
        expect(panel(tester), order[index]);
        expect(tabs().names, hasLength(3));
        expect(tabs().emphasis, index == 0 ? 0 : 1);
        if (index > 0) {
          expect(tabs().position, index - 1);
        }
        expect(
          tabs().label,
          index == 0
              ? order[index].label
              : '${order[index].label}, $index of 3',
        );
        await pressCenter(tester);
      }
      // Going past asks nothing.
      expect(lookups(), 0);
    });

    testWidgets('is saved by name', (WidgetTester tester) async {
      settings.setNowPlayingPanel('artists_and_album');
      await start(tester);
      expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
    });

    testWidgets('comes after nothing without Up Next', (
      WidgetTester tester,
    ) async {
      await start(tester, withQueue: false);
      await press(tester);
      expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
      await press(tester);
      expect(panel(tester), NowPlayingPanel.lyrics);
    });

    testWidgets('is left out with nothing to go to', (
      WidgetTester tester,
    ) async {
      settings.setNowPlayingPanel(NowPlayingPanel.artistsAndAlbum.value);
      int tabs() =>
          tester.widget<PanelTabs>(find.byType(PanelTabs)).names.length;
      await start(tester, playing: _playing(isEpisode: true));
      expect((panel(tester), tabs()), (NowPlayingPanel.none, 2));

      player.report(_playing(uri: 'spotify:local:a:b:c:180'));
      await tester.pumpAndSettle();
      expect((panel(tester), tabs()), (NowPlayingPanel.none, 2));

      // It's back with the next song.
      player.report(_playing());
      await tester.pumpAndSettle();
      expect((panel(tester), tabs()), (NowPlayingPanel.artistsAndAlbum, 3));

      await tester.pumpWidget(const SizedBox.shrink());
      await start(tester, loggedIn: false);
      expect((panel(tester), tabs()), (NowPlayingPanel.none, 1));
    });
  });

  group('the rows', () {
    testWidgets('are what the player knows, and soon all artists', (
      WidgetTester tester,
    ) async {
      await open(tester, settled: false);
      expect(rows(tester), atFirst);
      expect(lookups(), 0);
      await tester.pump(ArtistsAndAlbumPanel.settleDelay);
      await tester.pump();
      expect(rows(tester), all);
      expect(lookups(), 1);
      expect(highlighted(tester), isNull);
    });

    testWidgets('keep the highlight on its row when more come', (
      WidgetTester tester,
    ) async {
      await open(tester, settled: false);
      await turnWheel(tester, 2, settle: false);
      await tester.pump();
      expect(highlighted(tester), 'Night Routes');
      await tester.pump(ArtistsAndAlbumPanel.settleDelay);
      await tester.pump();
      expect(rows(tester), all);
      expect(highlighted(tester), 'Night Routes');
      await tester.pumpAndSettle();
    });

    testWidgets('follow the song', (WidgetTester tester) async {
      await open(tester);
      await turnWheel(tester, 1);
      library.tracks['next'] = _full(
        id: 'next',
        album: 'Day Routes',
        guests: const <String>[],
      );
      player.report(_playing(id: 'next', album: 'Day Routes'));
      await tester.pump();
      expect(rows(tester), <String>[
        'The Placeholders, Artist',
        'Day Routes, Album',
      ]);
      expect(highlighted(tester), isNull);
      expect(lookups(), 1);
      await tester.pump(ArtistsAndAlbumPanel.settleDelay);
      expect(lookups(), 2);
      await tester.pumpAndSettle();
    });

    testWidgets('are kept for when the panel opens again', (
      WidgetTester tester,
    ) async {
      await open(tester);
      for (int i = 0; i < NowPlayingPanel.values.length; i++) {
        await press(tester);
      }
      expect(rows(tester), all);
      await tester.pump(ArtistsAndAlbumPanel.settleDelay * 2);
      expect(lookups(), 1);
    });

    testWidgets('without a name say why once the lookup fails', (
      WidgetTester tester,
    ) async {
      library.errors['track'] = const SpotifyApiFailed(500);
      settings.setNowPlayingPanel(NowPlayingPanel.artistsAndAlbum.value);
      await start(
        tester,
        playing: _playing(artist: '', album: ''),
      );
      expect(find.text(ListScreen.loadingMessage), findsOneWidget);
      await tester.pump(ArtistsAndAlbumPanel.settleDelay);
      await tester.pump();
      expect(find.text(ListScreen.loadingMessage), findsNothing);
      expect(find.text(const SpotifyApiFailed(500).message), findsOneWidget);
      await press(tester);
      expect(panel(tester), NowPlayingPanel.lyrics);
      await tester.pumpAndSettle();
    });

    testWidgets('of a late answer for the song before aren\'t shown', (
      WidgetTester tester,
    ) async {
      library.songGate = Completer<void>();
      await open(tester);
      player.report(_playing(id: 'next', album: 'Day Routes'));
      await tester.pump();
      library.songGate!.complete();
      await tester.pump();
      expect(rows(tester).last, 'Day Routes, Album');
      expect(rows(tester), hasLength(2));
      await tester.pumpAndSettle();
    });

    testWidgets('stay without an answer, and no error shows', (
      WidgetTester tester,
    ) async {
      library.errors['track'] = const SpotifyApiFailed(500);
      await open(tester);
      expect(lookups(), 1);
      expect(rows(tester), atFirst);
      expect(find.text(const SpotifyApiFailed(500).message), findsNothing);
    });

    testWidgets('aren\'t looked up while another screen is in front', (
      WidgetTester tester,
    ) async {
      await open(tester);
      expect(lookups(), 1);
      library.tracks['next'] = _full(id: 'next');
      await holdCenter(tester);
      player.report(_playing(id: 'next'));
      await tester.pump(const Duration(seconds: 5));
      expect(library.songsAsked, isNot(contains('next')));
      await pressMenu(tester);
      expect(rows(tester), atFirst);
      await tester.pump(ArtistsAndAlbumPanel.settleDelay);
      await tester.pump();
      expect(rows(tester), all);
    });

    testWidgets('a screen reader hears them', (WidgetTester tester) async {
      await open(tester);
      ClickWheel wheel() => tester.widget(find.byType(ClickWheel));
      expect(wheel().semanticsValue?.value, 'Artists and Album');
      wheel().onAdjust!(1);
      await tester.pumpAndSettle();
      expect(wheel().semanticsValue?.value, 'The Placeholders, Artist');
      expect(wheel().semanticsValue?.increased, 'Guest, Artist');
    });

    testWidgets('a screen reader hears them at once, also paused and without '
        'an answer', (WidgetTester tester) async {
      library.errors['track'] = const SpotifyApiFailed(500);
      ClickWheel wheel() => tester.widget(find.byType(ClickWheel));
      await start(tester);
      await press(tester);
      await press(tester);
      expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
      await tester.pumpAndSettle();
      expect(wheel().semanticsValue?.value, 'Artists and Album');
      expect(wheel().semanticsValue?.increased, 'The Placeholders, Artist');

      player.report(_playing(id: 'next', artist: 'Someone Else'));
      await tester.pumpAndSettle();
      expect(wheel().semanticsValue?.value, 'Artists and Album');
      expect(wheel().semanticsValue?.increased, 'Someone Else, Artist');
    });
  });

  testWidgets('a screen reader hears the song again once a panel is left, also '
      'paused', (WidgetTester tester) async {
    WheelSemanticsValue? value() =>
        tester.widget<ClickWheel>(find.byType(ClickWheel)).semanticsValue;
    const String time = '1:00 of 3:00';
    player.upcoming = <SpotifyTrack>[fakeTrack('Amber')];
    await start(tester);
    expect(value()?.value, time);
    for (final String heard in <String>[
      'Up Next, 1 song',
      'Artists and Album',
      // The lyrics follow the song, so the wheel is for that.
      time,
      time,
    ]) {
      await press(tester);
      await tester.pumpAndSettle();
      expect(value()?.value, heard);
    }

    // An episode has no artists or album, so the panel closes by itself.
    await press(tester);
    await press(tester);
    await tester.pumpAndSettle();
    expect(value()?.value, 'Artists and Album');
    player
      ..current = SpotifyTrack(
        id: 'drive',
        uri: 'spotify:episode:drive',
        name: 'Midnight Drive',
        duration: const Duration(minutes: 3),
        artists: const <SpotifyArtist>[],
        isEpisode: true,
      )
      ..report(_playing(isEpisode: true));
    await tester.pumpAndSettle();
    expect(panel(tester), NowPlayingPanel.none);
    expect(value()?.value, time);

    // From Up Next to the lyrics, as an episode has nothing between.
    await press(tester);
    await tester.pumpAndSettle();
    expect(value()?.value, 'Up Next, 1 song');
    await press(tester);
    await tester.pumpAndSettle();
    expect(panel(tester), NowPlayingPanel.lyrics);
    expect(value()?.value, time);
  });

  group('the center button', () {
    testWidgets('opens the highlighted artist or album, and MENU comes back', (
      WidgetTester tester,
    ) async {
      await open(tester);
      for (final (int turns, String name) in <(int, String)>[
        (1, 'The Placeholders'),
        (2, 'Guest'),
        (3, 'Night Routes'),
      ]) {
        await turnWheel(tester, turns);
        expect(highlighted(tester), name);
        await pressCenter(tester);
        expect(title(tester), name);
        if (turns < 3) {
          expect(find.text(SpotifyMenus.allAlbumsTitle), findsOneWidget);
        }
        await pressMenu(tester);
        expect(title(tester), NowPlayingScreen.title);
        expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
        await tester.pump(PanelRows.highlightDelay);
        await tester.pump(PanelRows.pressRest);
      }
      expect(lookups(), 1);
    });

    testWidgets('isn\'t hinted to be held while a row is highlighted', (
      WidgetTester tester,
    ) async {
      final Finder hint = find.text(HoldHint.text);
      await open(tester);
      await turnWheel(tester, 1);
      await tester.pump(HoldHint.rest);
      await tester.pump();
      expect(highlighted(tester), 'The Placeholders');
      expect(hint, findsNothing);
      await tester.pump(PanelRows.highlightDelay);
      await tester.pump(HoldHint.rest);
      await tester.pump();
      expect(highlighted(tester), isNull);
      expect(hint, findsOneWidget);
      await turnWheel(tester, 1);
    });

    testWidgets('switches the panel once the highlight has gone', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await turnWheel(tester, 1);
      expect(haptics.ticks, 1);
      await tester.pump(PanelRows.highlightDelay);
      expect(highlighted(tester), isNull);
      await press(tester);
      expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
      expect(title(tester), NowPlayingScreen.title);
      await tester.pump(PanelRows.pressRest);
      await press(tester);
      expect(panel(tester), NowPlayingPanel.lyrics);
      await tester.pumpAndSettle();
    });

    testWidgets('looks the song up first when it has to', (
      WidgetTester tester,
    ) async {
      library.songGate = Completer<void>();
      await open(tester, settled: false);
      await turnWheel(tester, 2, settle: false);
      await press(tester);
      await press(tester);
      expect(rows(tester).last, 'Night Routes, ${ListScreen.loadingMessage}');
      expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
      library.songGate!.complete();
      await tester.pumpAndSettle();
      expect(lookups(), 1);
      expect(title(tester), 'Night Routes');
    });

    testWidgets('opens what its row said, also after the song changed', (
      WidgetTester tester,
    ) async {
      library.songGate = Completer<void>();
      await open(tester, settled: false);
      await turnWheel(tester, 2, settle: false);
      await press(tester);
      player.report(_playing(id: 'next', album: 'Day Routes'));
      await tester.pump();
      expect(rows(tester).last, 'Day Routes, Album');
      library.songGate!.complete();
      await tester.pumpAndSettle();
      expect(title(tester), 'Night Routes');
    });

    testWidgets('does nothing when its row went during the press', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await turnWheel(tester, 3);
      final TestGesture finger = await tester.startGesture(
        tester.getCenter(find.byType(ClickWheel)),
      );
      player.report(_playing(id: 'next', album: 'Day Routes'));
      await tester.pump();
      await finger.up();
      await tester.pumpAndSettle();
      expect(title(tester), NowPlayingScreen.title);
      expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
    });

    testWidgets('a turn, a hold or MENU meanwhile calls it off', (
      WidgetTester tester,
    ) async {
      const ScreenSpec menu = ListSpec(
        title: 'Menu',
        items: <ListItem>[
          ListItem(title: 'Now Playing', opens: NowPlayingSpec()),
        ],
      );
      Future<void> hold() async {
        final TestGesture finger = await tester.startGesture(
          tester.getCenter(find.byType(ClickWheel)),
        );
        await tester.pump(ClickWheel.defaultHoldDuration);
        await finger.up();
      }

      for (final (String name, Future<void> Function() act, String after)
          in <(String, Future<void> Function(), String)>[
            (
              'turn',
              () => turnWheel(tester, -1, settle: false),
              NowPlayingScreen.title,
            ),
            ('hold', hold, 'Midnight Drive'),
            (
              'MENU',
              () => tester.tapAt(wheelPoint(tester, -90)),
              NowPlayingScreen.title,
            ),
          ]) {
        // The answer comes in the middle of the slide, and after it.
        for (final Duration wait in <Duration>[
          ScreenRoute.duration ~/ 2,
          ScreenRoute.duration * 2,
        ]) {
          await tester.pumpWidget(const SizedBox.shrink());
          library.songGate = Completer<void>();
          settings.setNowPlayingPanel(NowPlayingPanel.artistsAndAlbum.value);
          await start(tester, root: menu);
          await pressCenter(tester);
          await turnWheel(tester, 2, settle: false);
          await press(tester);
          expect(
            rows(tester).last,
            'Night Routes, ${ListScreen.loadingMessage}',
          );
          await act();
          await tester.pump();
          await tester.pump(wait);
          library.songGate!.complete();
          await tester.pumpAndSettle();
          expect(title(tester), after, reason: '$name, $wait');
          expect(find.text('Night Routes, Album'), findsNothing);
        }
      }
    });

    testWidgets('pressed again after that opens it once', (
      WidgetTester tester,
    ) async {
      library.songGate = Completer<void>();
      await open(tester, settled: false);
      await turnWheel(tester, 2, settle: false);
      await press(tester);
      await turnWheel(tester, -1, settle: false);
      await turnWheel(tester, 1, settle: false);
      await tester.pump();
      expect(rows(tester).last, 'Night Routes, Album');
      await press(tester);
      library.songGate!.complete();
      await tester.pumpAndSettle();
      expect(title(tester), 'Night Routes');
      expect(lookups(), 1);
      await pressMenu(tester);
      expect(title(tester), NowPlayingScreen.title);
    });

    testWidgets('shares a lookup that runs', (WidgetTester tester) async {
      library.songGate = Completer<void>();
      await open(tester);
      await turnWheel(tester, 1, settle: false);
      await press(tester);
      library.songGate!.complete();
      await tester.pumpAndSettle();
      expect(title(tester), 'The Placeholders');
      expect(lookups(), 1);
    });

    testWidgets('waits as long as Spotify asks', (WidgetTester tester) async {
      library.errors['track'] = const SpotifyRateLimited(
        retryAfter: Duration(seconds: 30),
      );
      await open(tester);
      expect(lookups(), 1);
      library.errors.clear();
      await turnWheel(tester, 2);
      await pressCenter(tester);
      expect(find.text(const SpotifyRateLimited().message), findsOneWidget);
      expect(title(tester), NowPlayingScreen.title);

      // Opening the panel again doesn't get around it.
      await tester.pump(const Duration(seconds: 5));
      for (int i = 0; i < NowPlayingPanel.values.length; i++) {
        await press(tester);
      }
      await tester.pump(ArtistsAndAlbumPanel.settleDelay);
      expect(lookups(), 1);

      await tester.pump(const Duration(seconds: 60));
      await turnWheel(tester, 2);
      await pressCenter(tester);
      expect(lookups(), 2);
      expect(title(tester), 'Night Routes');
    });

    testWidgets('waits again when Spotify asks again', (
      WidgetTester tester,
    ) async {
      library.errors['track'] = const SpotifyRateLimited(
        retryAfter: Duration(seconds: 30),
      );
      await open(tester);
      await tester.pump(const Duration(seconds: 60));
      for (int i = 0; i < 2; i++) {
        await turnWheel(tester, 2);
        await pressCenter(tester);
        expect(lookups(), 2);
        await tester.pump(const Duration(seconds: 5));
      }
    });

    testWidgets('opens a liked song\'s while Spotify wants no requests', (
      WidgetTester tester,
    ) async {
      library.savedTrackList.add(
        _full(id: 'liked', album: 'Day Routes', guests: <String>['Friend']),
      );
      library.errors['track'] = const SpotifyRateLimited(
        retryAfter: Duration(minutes: 10),
      );
      await open(tester);
      final RotorSpotify spotify = SpotifyScope.maybeOf(
        tester.element(find.byType(NowPlayingScreen)),
      )!;
      spotify.savedTracks.request(1);
      await tester.pumpAndSettle();
      expect(rows(tester), atFirst);

      player.report(_playing(id: 'liked', album: 'Day Routes'));
      await tester.pump();
      await tester.pump(ArtistsAndAlbumPanel.settleDelay);
      await tester.pump();
      expect(rows(tester), <String>[
        'The Placeholders, Artist',
        'Friend, Artist',
        'Day Routes, Album',
      ]);
      await turnWheel(tester, 3);
      await pressCenter(tester);
      expect(title(tester), 'Day Routes');
      expect(library.songsAsked, isNot(contains('liked')));
    });

    testWidgets('tells artists of the same name apart', (
      WidgetTester tester,
    ) async {
      library.tracks['drive'] = SpotifyTrack(
        id: 'drive',
        uri: 'spotify:track:drive',
        name: 'Midnight Drive',
        duration: const Duration(minutes: 3),
        artists: <SpotifyArtist>[
          for (final String id in <String>['one', 'two'])
            SpotifyArtist(
              id: id,
              uri: 'spotify:artist:$id',
              name: 'The Placeholders',
            ),
        ],
        album: _full().album,
      );
      await open(tester);
      await turnWheel(tester, 2);
      expect(
        tester
            .widgetList<ListRow>(find.byType(ListRow))
            .map((ListRow row) => row.selected),
        <bool>[false, true, false],
      );
      await pressCenter(tester);
      await turnWheel(tester, 2);
      await pressCenter(tester);
      await tester.pumpAndSettle();
      expect(library.artistsAsked, contains('two'));
      expect(library.artistsAsked, isNot(contains('one')));
    });

    testWidgets('says why it can\'t, and asks again', (
      WidgetTester tester,
    ) async {
      library.errors['track'] = const SpotifyApiFailed(500);
      await open(tester);
      await turnWheel(tester, 2);
      await pressCenter(tester);
      expect(title(tester), NowPlayingScreen.title);
      expect(find.text(const SpotifyApiFailed(500).message), findsOneWidget);
      expect(rows(tester), atFirst);
      expect(highlighted(tester), 'Night Routes');

      library.errors.clear();
      await pressCenter(tester);
      expect(title(tester), 'Night Routes');
      await pressMenu(tester);
      expect(find.text(const SpotifyApiFailed(500).message), findsNothing);
    });

    testWidgets('held opens the song\'s options, whatever is highlighted', (
      WidgetTester tester,
    ) async {
      await open(tester);
      for (final int turns in <int>[0, 1]) {
        await turnWheel(tester, turns);
        await holdCenter(tester);
        expect(title(tester), 'Midnight Drive');
        expect(find.text(SongLinks.albumTitle), findsOneWidget);
        expect(find.text(SongLinks.artistTitle), findsOneWidget);
        await pressMenu(tester);
      }
    });
  });

  group('the room', () {
    for (final Phone phone in <Phone>[narrowPhone, smallPhone, largePhone]) {
      for (final bool largeText in <bool>[false, true]) {
        testWidgets('is about a third, as for the others, on a '
            '${phone.name}, large text: $largeText', (
          WidgetTester tester,
        ) async {
          double cover() =>
              tester.getSize(find.byKey(NowPlayingScreen.artKey)).height;
          await open(tester, phone: phone, largeText: largeText);
          expect(tester.takeException(), isNull);
          final Rect screen = tester.getRect(find.byType(NowPlayingScreen));
          final double top = tester.getRect(find.byType(TitleBar)).bottom;
          final Rect panel = tester.getRect(find.byType(ArtistsAndAlbumPanel));
          final double row = tester.getSize(find.byType(ListRow).first).height;
          final double third = (screen.bottom - top) / 3;
          expect(panel.height, greaterThanOrEqualTo(2 * row));
          // Up to a part of a row more, to show whole ones.
          expect(
            screen.bottom - panel.top,
            lessThanOrEqualTo(third + row * 0.4),
          );
          expect(
            tester.getRect(find.byKey(NowPlayingScreen.elapsedKey)).bottom,
            lessThan(panel.top),
          );
          final double few = cover();

          // The lyrics' cover is no larger.
          await press(tester);
          await tester.pumpAndSettle();
          expect(find.byType(LyricsPanel), findsOneWidget);
          expect(few, greaterThanOrEqualTo(cover()));
          final double most = tester.getRect(find.byType(LyricsPanel)).top;

          // Many artists scroll.
          library.tracks['many'] = _full(
            id: 'many',
            guests: <String>[for (int i = 1; i < 12; i++) 'Guest $i'],
          );
          player.report(_playing(id: 'many'));
          await tester.pumpWidget(const SizedBox.shrink());
          settings.setNowPlayingPanel(NowPlayingPanel.artistsAndAlbum.value);
          await start(
            tester,
            playing: _playing(id: 'many'),
            phone: phone,
            largeText: largeText,
          );
          await tester.pump(ArtistsAndAlbumPanel.settleDelay);
          await tester.pumpAndSettle();
          final Rect full = tester.getRect(find.byType(ArtistsAndAlbumPanel));
          // No more than the lyrics take.
          expect(full.top, greaterThanOrEqualTo(most - 0.5));
          expect(rows(tester).length, lessThan(13));
          await turnWheel(tester, 13);
          expect(highlighted(tester), 'Night Routes');
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('golden', () {
    useThresholdGoldenComparator();

    for (final (Phone phone, String name) in <(Phone, String)>[
      (iPhone17Pro, 'iphone_17_pro_402x874'),
      (narrowPhone, 'narrow_320x568'),
    ]) {
      for (final (String kind, bool largeText) in <(String, bool)>[
        ('highlighted', false),
        ('large_text', true),
      ]) {
        testWidgets(
          'Artists and Album panel, $kind, on a ${phone.name}',
          skip: !kGoldensSupported,
          tags: kGoldenTag,
          (WidgetTester tester) async {
            settings.setNowPlayingPanel(NowPlayingPanel.artistsAndAlbum.value);
            await start(
              tester,
              phone: phone,
              devicePixelRatio: 2,
              largeText: largeText,
            );
            player.images['spotify:image:drive'] = await fakeArt(
              tester,
              ringRadius: 14 / 64,
              ringWidth: 2,
            );
            player.report(_playing(title: 'Midnight Drive (Reprise)'));
            await tester.pump(ArtistsAndAlbumPanel.settleDelay);
            await tester.pumpAndSettle();
            await decodeArt(tester);
            await turnWheel(tester, 2);
            await expectLater(
              find.byType(RotorApp),
              matchesGoldenFile('goldens/artists_and_album_${kind}_$name.png'),
            );
          },
        );
      }
    }
  });
}
