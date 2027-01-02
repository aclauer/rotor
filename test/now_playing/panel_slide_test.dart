import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/lyrics/lyrics_panel.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/artists_and_album_panel.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/now_playing/panel_tabs.dart';
import 'package:rotor/src/now_playing/up_next_panel.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_lyrics.dart';
import '../support/fake_queue.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

void main() {
  late FakeQueuePlayer player;
  late RotorSettings settings;

  setUp(() {
    settings = RotorSettings.inMemory();
    player = FakeQueuePlayer(fakeTrack('Midnight Drive'), <SpotifyTrack>[
      for (int i = 0; i < 20; i++) fakeTrack('Song $i'),
    ]);
  });

  Future<void> start(
    WidgetTester tester, {
    NowPlayingPanel saved = NowPlayingPanel.none,
    Phone phone = iPhone17Pro,
  }) async {
    usePhone(tester, phone);
    settings.setNowPlayingPanel(saved.value);
    player.reportCurrent(position: const Duration(minutes: 1));
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        playback: player,
        settings: settings,
        spotify: fakeSpotify(
          auth: FakeSpotifyAuth(loggedIn: true),
          queue: player,
        ),
        lyrics: LyricsLibrary(
          source: FakeLyricsSource(LyricsText(LyricsKind.synced, fakeLrc(5))),
        ),
        root: const NowPlayingSpec(),
      ),
    );
    await tester.pumpAndSettle();
  }

  NowPlayingPanel panel(WidgetTester tester) =>
      tester.state<NowPlayingScreenState>(find.byType(NowPlayingScreen)).panel;

  PanelTabs tabs(WidgetTester tester) =>
      tester.widget<PanelTabs>(find.byType(PanelTabs));

  /// Presses center, and draws the frames that begin the slide, in no time.
  Future<void> press(WidgetTester tester) async {
    await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
    await tester.pump();
    await tester.pump();
  }

  /// How far the panel [type] is to the right of its place.
  double left(WidgetTester tester, Type type) =>
      tester.getTopLeft(find.byType(type)).dx -
      tester.getTopLeft(find.byType(NowPlayingScreen)).dx;

  /// Lets one frame after another pass until [ScreenRoute.duration] is over,
  /// and looks at each.
  Future<void> eachFrame(WidgetTester tester, void Function() look) async {
    const Duration frame = Duration(milliseconds: 20);
    for (Duration at = frame; at < ScreenRoute.duration; at += frame) {
      await tester.pump(frame);
      look();
    }
    await tester.pump(frame * 2);
    await tester.pump();
  }

  testWidgets(
    'the next panel comes from the right, and the song stands still',
    (WidgetTester tester) async {
      await start(tester, saved: NowPlayingPanel.upNext);
      List<Rect> still() => <Rect>[
        tester.getRect(find.byType(TitleBar)),
        tester.getRect(find.byKey(NowPlayingScreen.artKey)),
        tester.getRect(find.text('Midnight Drive')),
        tester.getRect(find.byKey(NowPlayingScreen.progressKey)),
        tester.getRect(find.byType(PanelTabs)),
      ];
      final List<Rect> before = still();
      final double width = tester.getSize(find.byType(UpNextPanel)).width;

      await press(tester);
      expect(left(tester, ArtistsAndAlbumPanel), width);
      double last = width;
      await eachFrame(tester, () {
        final double now = left(tester, ArtistsAndAlbumPanel);
        expect(now, lessThan(last));
        expect(left(tester, UpNextPanel), moreOrLessEquals(now - width));
        expect(still(), before);
        last = now;
      });
      expect(left(tester, ArtistsAndAlbumPanel), 0);
      expect(find.byType(UpNextPanel), findsNothing);
      expect(still(), before);
    },
  );

  testWidgets('opening slides up as the cover resizes, closing goes back', (
    WidgetTester tester,
  ) async {
    await start(tester);
    (double, double, double) look() => (
      tester.getSize(find.byKey(NowPlayingScreen.artKey)).width,
      tester.getTopLeft(find.byType(PanelTabs)).dy,
      tester.getTopLeft(find.byKey(NowPlayingScreen.progressKey)).dy,
    );
    final (double, double, double) closed = look();

    // The cover gets larger on some phones, and smaller on others.
    late int coverGrows;
    Future<void> go({required int direction}) async {
      (double, double, double) last = look();
      await press(tester);
      // Nothing jumps as it begins.
      expect(look().$1, moreOrLessEquals(last.$1));
      expect(look().$2, moreOrLessEquals(last.$2));
      expect(look().$3, moreOrLessEquals(last.$3));
      await eachFrame(tester, () {
        final (double, double, double) now = look();
        expect((now.$1 - last.$1) * direction * coverGrows, greaterThan(0));
        expect((now.$2 - last.$2) * direction, lessThan(0));
        last = now;
      });
    }

    await pressCenter(tester);
    coverGrows = look().$1 > closed.$1 ? 1 : -1;
    expect(look().$1, isNot(closed.$1));
    for (int i = 1; i < NowPlayingPanel.values.length; i++) {
      await pressCenter(tester);
    }
    expect(look(), closed);
    await go(direction: 1);
    expect(panel(tester), NowPlayingPanel.upNext);
    await pressCenter(tester);
    await pressCenter(tester);
    expect(panel(tester), NowPlayingPanel.lyrics);
    await go(direction: -1);
    expect(panel(tester), NowPlayingPanel.none);
    expect(find.byType(LyricsPanel), findsNothing);
    expect(look(), closed);
  });

  testWidgets('quick presses count at once, and no slide waits for another', (
    WidgetTester tester,
  ) async {
    await start(tester);
    for (final NowPlayingPanel next in <NowPlayingPanel>[
      NowPlayingPanel.upNext,
      NowPlayingPanel.artistsAndAlbum,
      NowPlayingPanel.lyrics,
    ]) {
      await press(tester);
      expect(panel(tester), next);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(ScreenRoute.duration - const Duration(milliseconds: 40));
    await tester.pump();
    expect(left(tester, LyricsPanel), 0);
    expect(find.byType(UpNextPanel), findsNothing);
    expect(find.byType(ArtistsAndAlbumPanel), findsNothing);
    expect(tester.takeException(), isNull);

    // As many as there are choices end where they began.
    for (int i = 0; i < NowPlayingPanel.values.length; i++) {
      await press(tester);
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(panel(tester), NowPlayingPanel.lyrics);
    await tester.pumpAndSettle();
    expect(left(tester, LyricsPanel), 0);
  });

  testWidgets('the wheel moves in the chosen panel as it slides in', (
    WidgetTester tester,
  ) async {
    await start(tester, saved: NowPlayingPanel.upNext);
    await press(tester);
    await tester.pump(const Duration(milliseconds: 40));
    await turnWheel(tester, 1, settle: false);
    await tester.pump();
    expect(find.byType(UpNextPanel), findsOneWidget);
    final Iterable<String> highlighted = tester
        .widgetList<ListRow>(find.byType(ListRow))
        .where((ListRow row) => row.selected)
        .map((ListRow row) => row.item.title);
    expect(highlighted, <String>['Test Artist']);
    // Center opens that, rather than playing or switching anything.
    await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
    await tester.pump();
    expect(panel(tester), NowPlayingPanel.artistsAndAlbum);
    expect(player.commands, isEmpty);
    await tester.pumpAndSettle();
  });

  testWidgets('the list isn\'t read again, and keeps its rows on its way', (
    WidgetTester tester,
  ) async {
    await start(tester, saved: NowPlayingPanel.upNext);
    expect(player.reads, 1);
    await press(tester);
    await eachFrame(tester, () => expect(find.text('Song 0'), findsOneWidget));
    expect(player.reads, 1);
  });

  testWidgets('chosen again while it still slides out, a panel starts over', (
    WidgetTester tester,
  ) async {
    await start(tester, saved: NowPlayingPanel.upNext);
    final int reads = player.reads;
    for (int i = 0; i < NowPlayingPanel.values.length; i++) {
      await press(tester);
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(panel(tester), NowPlayingPanel.upNext);
    await tester.pumpAndSettle();
    expect(player.reads, reads + 1);
    expect(find.byType(UpNextPanel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the names never vanish at once, whenever center is pressed', (
    WidgetTester tester,
  ) async {
    // Breaks into other lines beside the larger cover.
    player.current = fakeTrack('Midnight Drive (Reprise)');
    double shown() {
      double most = 0;
      for (final Element text in find.text(player.current.name).evaluate()) {
        double opacity = 1;
        text.visitAncestorElements((Element ancestor) {
          if (ancestor.widget case final Opacity widget) {
            opacity *= widget.opacity;
          }
          return true;
        });
        most = math.max(most, opacity);
      }
      return most;
    }

    for (final int delay in <int>[20, 40, 60, 100, 160]) {
      for (final NowPlayingPanel from in <NowPlayingPanel>[
        NowPlayingPanel.none,
        NowPlayingPanel.lyrics,
      ]) {
        await tester.pumpWidget(const SizedBox.shrink());
        await start(tester, saved: from);
        double last = shown();
        expect(last, 1);
        for (int press = 0; press < 5; press++) {
          await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
          for (int at = 0; at <= delay; at += 10) {
            await tester.pump(Duration(milliseconds: at == 0 ? 0 : 10));
            final double now = shown();
            expect(
              (now - last).abs(),
              lessThan(0.45),
              reason: 'from $from, press $press every $delay ms, at $at',
            );
            last = now;
          }
        }
        await tester.pumpAndSettle();
        expect(shown(), 1);
      }
    }
  });

  testWidgets('with Reduce Motion, everything is there at once', (
    WidgetTester tester,
  ) async {
    for (final FakeAccessibilityFeatures features
        in <FakeAccessibilityFeatures>[
          const FakeAccessibilityFeatures(disableAnimations: true),
          const FakeAccessibilityFeatures(reduceMotion: true),
        ]) {
      tester.platformDispatcher.accessibilityFeaturesTestValue = features;
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await start(tester);
      await press(tester);
      final double top = tester.getTopLeft(find.byType(PanelTabs)).dy;
      expect(tabs(tester).emphasis, 1);
      await press(tester);
      expect(left(tester, ArtistsAndAlbumPanel), 0);
      expect(find.byType(UpNextPanel), findsNothing);
      expect(tester.getTopLeft(find.byType(PanelTabs)).dy, top);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byType(PanelTabs)).dy, top);
    }
  });

  group('the names', () {
    testWidgets('show under the line, with one under the current one', (
      WidgetTester tester,
    ) async {
      for (final Phone phone in <Phone>[iPhone17Pro, narrowPhone]) {
        await tester.pumpWidget(const SizedBox.shrink());
        await start(tester, phone: phone);
        for (final String name in <String>['Up Next', 'Album', 'Lyrics']) {
          await pressCenter(tester);
          final Rect text = tester.getRect(
            find.descendant(
              of: find.byType(PanelTabs),
              matching: find.text(name),
            ),
          );
          final Rect line = tester.getRect(find.byKey(PanelTabs.lineKey));
          expect(line.center.dx, moreOrLessEquals(text.center.dx, epsilon: 1));
          expect(tabs(tester).emphasis, 1);
        }
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('keep the line when one of them comes or goes', (
      WidgetTester tester,
    ) async {
      await start(tester, saved: NowPlayingPanel.lyrics);
      for (final bool isEpisode in <bool>[true, false]) {
        player.report(
          PlayerState(
            trackUri: 'spotify:${isEpisode ? 'episode' : 'track'}:next',
            trackName: 'Next',
            artistName: 'Test Artist',
            albumName: 'Night Routes',
            position: Duration.zero,
            duration: const Duration(minutes: 3),
            isPaused: true,
            isEpisode: isEpisode,
          ),
        );
        await tester.pump();
        expect(panel(tester), NowPlayingPanel.lyrics);
        expect(tabs(tester).names, hasLength(isEpisode ? 2 : 3));
        void inPlace() => expect(
          tester.getCenter(find.byKey(PanelTabs.lineKey)).dx,
          moreOrLessEquals(
            tester
                .getCenter(
                  find.descendant(
                    of: find.byType(PanelTabs),
                    matching: find.text('Lyrics'),
                  ),
                )
                .dx,
            epsilon: 1,
          ),
        );
        inPlace();
        await tester.pump();
        await eachFrame(tester, inPlace);
        await tester.pumpAndSettle();
      }
    });

    testWidgets('move along with the panels', (WidgetTester tester) async {
      await start(tester, saved: NowPlayingPanel.upNext);
      await press(tester);
      double last = tester.getCenter(find.byKey(PanelTabs.lineKey)).dx;
      await eachFrame(tester, () {
        final double now = tester.getCenter(find.byKey(PanelTabs.lineKey)).dx;
        expect(now, greaterThan(last));
        last = now;
      });
      expect(tabs(tester).position, 1);
    });

    testWidgets('are one thing for a screen reader', (
      WidgetTester tester,
    ) async {
      await start(tester, saved: NowPlayingPanel.upNext);
      expect(tabs(tester).label, '${NowPlayingPanel.upNext.label}, 1 of 3');
      await press(tester);
      // At once, not when the slide is over.
      expect(
        tabs(tester).label,
        '${NowPlayingPanel.artistsAndAlbum.label}, 2 of 3',
      );
      await tester.pumpAndSettle();
    });
  });
}
