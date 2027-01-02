import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/lyrics/lyrics_panel.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/now_playing/panel_tabs.dart';
import 'package:rotor/src/now_playing/scrolling_names.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/side_slide.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

import '../spotify/fakes.dart';
import '../support/fake_art.dart';
import '../support/fake_haptics.dart';
import '../support/fake_lyrics.dart';
import '../support/fake_playback.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

PlayerState _playing({
  String uri = 'spotify:track:drive',
  String title = 'Midnight Drive',
  String artist = 'The Placeholders',
  String album = 'Night Routes',
  Duration position = Duration.zero,
  bool paused = true,
  bool isEpisode = false,
}) => PlayerState(
  trackUri: uri,
  trackName: title,
  artistName: artist,
  albumName: album,
  imageRef: 'spotify:image:drive',
  position: position,
  duration: const Duration(minutes: 5),
  isPaused: paused,
  isEpisode: isEpisode,
);

/// A made-up line that takes many rows on any phone.
final String _long = List<String>.filled(30, 'placeholder').join(' ');

void main() {
  late FakePlayback playback;
  late FakeHaptics haptics;
  late FakeLyricsSource source;
  late RotorSettings settings;

  setUp(() {
    // Lines at 0:10, 0:15 and so on.
    source = FakeLyricsSource(LyricsText(LyricsKind.synced, fakeLrc(40)));
    settings = RotorSettings.inMemory();
  });

  /// Presses the center button until the lyrics are open.
  Future<void> showLyrics(WidgetTester tester) async {
    for (int i = 0; i < NowPlayingPanel.values.length; i++) {
      if (find.byType(LyricsPanel).evaluate().isNotEmpty) {
        break;
      }
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pump();
    }
    await tester.pump();
    await tester.pump();
    // Until it has slid in.
    await tester.pump(SideSlide.duration * 1.05);
    await tester.pump();
    expect(find.byType(LyricsPanel), findsOneWidget);
  }

  /// Starts the app on Now Playing with [player], with the lyrics open
  /// unless [open] is false.
  Future<void> start(
    WidgetTester tester, {
    PlayerState? player,
    Phone phone = iPhone17Pro,
    double devicePixelRatio = 3,
    bool largeText = false,
    bool open = true,
    bool withLyrics = true,
    bool loggedIn = true,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    playback = FakePlayback()..report(player ?? _playing());
    haptics = FakeHaptics();
    settings.set(BoolSetting.largeText, largeText);
    await tester.pumpWidget(
      RotorApp(
        haptics: haptics,
        playback: playback,
        settings: settings,
        spotify: fakeSpotify(auth: FakeSpotifyAuth(loggedIn: loggedIn)),
        lyrics: withLyrics ? LyricsLibrary(source: source) : null,
        root: const NowPlayingSpec(),
      ),
    );
    await tester.pump();
    if (open) {
      await showLyrics(tester);
    }
  }

  LyricsPanelState panel(WidgetTester tester) =>
      tester.state<LyricsPanelState>(find.byType(LyricsPanel));

  /// The highlighted line, or null.
  String? highlighted(WidgetTester tester) {
    final Finder line = find.descendant(
      of: find.byKey(LyricsPanel.currentLineKey),
      matching: find.byType(Text),
    );
    return line.evaluate().isEmpty ? null : tester.widget<Text>(line).data;
  }

  Rect panelRect(WidgetTester tester) =>
      tester.getRect(find.byType(LyricsPanel));

  /// The top of the panel, with its names.
  double panelTop(WidgetTester tester) =>
      tester.getRect(find.byType(PanelTabs)).top;

  /// The share of the screen below the title bar that is above the panel.
  double songShare(WidgetTester tester) {
    final double top = tester.getRect(find.byType(TitleBar)).bottom;
    final double bottom = tester.getRect(find.byType(NowPlayingScreen)).bottom;
    return (panelTop(tester) - top) / (bottom - top);
  }

  WheelSemanticsValue? wheelValue(WidgetTester tester) =>
      tester.widget<ClickWheel>(find.byType(ClickWheel)).semanticsValue;

  /// Checks that the song, its details and the bar all show, whole and above
  /// the panel.
  void expectTrackAbovePanel(WidgetTester tester) {
    expect(tester.takeException(), isNull);
    final double top = panelTop(tester);
    for (final Finder part in <Finder>[
      find.byKey(NowPlayingScreen.artKey),
      find.text('Midnight Drive'),
      find.text('The Placeholders'),
      find.text('Night Routes'),
      find.byKey(NowPlayingScreen.progressKey),
      find.byKey(NowPlayingScreen.elapsedKey),
      find.byKey(NowPlayingScreen.remainingKey),
    ]) {
      expect(part, findsOneWidget);
      expect(tester.getRect(part).bottom, lessThanOrEqualTo(top));
      expect(
        tester.getRect(part).top,
        greaterThanOrEqualTo(tester.getRect(find.byType(TitleBar)).bottom),
      );
    }
  }

  group('the panel', () {
    testWidgets('center opens and closes it, and the song stays in view', (
      WidgetTester tester,
    ) async {
      // Logged out, the lyrics are the only choice.
      await start(tester, open: false, loggedIn: false);
      PanelTabs tabs() => tester.widget<PanelTabs>(find.byType(PanelTabs));
      expect(tabs().names, <String>['Lyrics']);
      expect(tabs().emphasis, 0);
      expect(find.byType(LyricsPanel), findsNothing);
      expect(source.lookups, isEmpty);

      await pressCenter(tester);
      expect(tabs().emphasis, 1);
      expect(find.text(NowPlayingScreen.title), findsOneWidget);
      expectTrackAbovePanel(tester);

      await pressCenter(tester);
      expect(find.byType(LyricsPanel), findsNothing);
      expect(tabs().emphasis, 0);
    });

    testWidgets('stays open for the next song, and the next launch', (
      WidgetTester tester,
    ) async {
      await start(tester);
      playback.report(
        _playing(uri: 'spotify:track:next', title: 'Paper Satellites'),
      );
      await tester.pump();
      expect(find.byType(LyricsPanel), findsOneWidget);
      await tester.pump(LyricsPanel.settleDelay);

      await tester.pumpWidget(const SizedBox.shrink());
      await start(tester, open: false);
      expect(find.byType(LyricsPanel), findsOneWidget);
      await pressCenter(tester);
      await tester.pumpWidget(const SizedBox.shrink());
      await start(tester, open: false);
      expect(find.byType(LyricsPanel), findsNothing);
    });

    testWidgets('MENU leaves Now Playing at once, and it\'s open on return', (
      WidgetTester tester,
    ) async {
      usePhone(tester, iPhone17Pro);
      playback = FakePlayback()..report(_playing());
      await tester.pumpWidget(
        RotorApp(
          haptics: FakeHaptics(),
          playback: playback,
          settings: settings,
          lyrics: LyricsLibrary(source: source),
          root: const ListSpec(
            title: 'Menu',
            items: <ListItem>[
              ListItem(title: 'Now Playing', opens: NowPlayingSpec()),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await pressCenter(tester);
      await pressCenter(tester);
      expect(find.byType(LyricsPanel), findsOneWidget);
      await pressMenu(tester);
      expect(find.text('Menu'), findsOneWidget);
      await pressCenter(tester);
      expect(find.byType(LyricsPanel), findsOneWidget);
    });

    testWidgets('center ends a scrub before it switches the panel', (
      WidgetTester tester,
    ) async {
      await start(tester, open: false);
      await turnWheel(tester, 2, settle: false);
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pump();
      expect(playback.seeks, <Duration>[const Duration(seconds: 10)]);
      expect(find.byType(LyricsPanel), findsNothing);
      await tester.pump(NowPlayingScreen.seekSettle);
    });

    testWidgets('without lyrics to look up, or a song, there is none', (
      WidgetTester tester,
    ) async {
      await start(tester, open: false, withLyrics: false, loggedIn: false);
      expect(find.byType(PanelTabs), findsNothing);
      await pressCenter(tester);
      expect(find.byType(LyricsPanel), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await start(tester, open: false, player: _playing(uri: ''));
      await pressCenter(tester);
      expect(find.byType(LyricsPanel), findsNothing);
      expect(find.byType(PanelTabs), findsNothing);
      // A choice made before stays for when there is one.
      expect(settings.nowPlayingPanel, isNull);
    });

    testWidgets('⏯ ⏮ ⏭ and holding center work with it open', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await tester.tapAt(wheelPoint(tester, 0));
      await tester.tapAt(wheelPoint(tester, 90));
      await tester.tapAt(wheelPoint(tester, 180));
      await tester.pump();
      expect(playback.commands, <Object>['next', 'playPause', 'previous']);
      await holdCenter(tester);
      expect(find.text('Get Info'), findsOneWidget);
      await pressMenu(tester);
      expect(find.byType(LyricsPanel), findsOneWidget);
    });

    for (final Phone phone in <Phone>[narrowPhone, smallPhone, largePhone]) {
      for (final bool largeText in <bool>[false, true]) {
        testWidgets('fits a ${phone.name}, large text: $largeText', (
          WidgetTester tester,
        ) async {
          await start(
            tester,
            phone: phone,
            largeText: largeText,
            player: _playing(position: const Duration(seconds: 60)),
          );
          expectTrackAbovePanel(tester);
          // The line being sung, and most of another on each side.
          final Rect line = tester.getRect(
            find.byKey(LyricsPanel.currentLineKey),
          );
          final double most = line.height * 0.7;
          expect(line.top - panelRect(tester).top, greaterThan(most));
          expect(panelRect(tester).bottom - line.bottom, greaterThan(most));

          // The song takes about two thirds, with a cover that fills them.
          expect(songShare(tester), inInclusiveRange(0.6, 0.68));
          final Rect cover = tester.getRect(
            find.byKey(NowPlayingScreen.artKey),
          );
          final double top = tester.getRect(find.byType(TitleBar)).bottom;
          expect(
            panelTop(tester) - top - cover.height,
            lessThanOrEqualTo(64 + 24),
          );
        });
      }
    }

    testWidgets('long names wrap beside the large cover, and no further', (
      WidgetTester tester,
    ) async {
      const String artist = 'The Unhurried Placeholder Orchestra';
      const String album = 'Letters From the Far End of the Route';
      int linesOf(String text) {
        final RenderParagraph name = tester.renderObject(find.text(text));
        final double one = name.getMaxIntrinsicHeight(double.infinity);
        return (name.size.height / one).round();
      }

      for (final Phone phone in <Phone>[
        narrowPhone,
        smallPhone,
        iPhone17Pro,
        iPhone14ProMax,
      ]) {
        for (final bool largeText in <bool>[false, true]) {
          await tester.pumpWidget(const SizedBox.shrink());
          settings.setNowPlayingPanel(NowPlayingPanel.none.value);
          await start(
            tester,
            phone: phone,
            largeText: largeText,
            open: false,
            player: _playing(artist: artist, album: album),
          );
          expect((linesOf(artist), linesOf(album)), (1, 1));
          await showLyrics(tester);
          expect(tester.takeException(), isNull);
          final Rect cover = tester.getRect(
            find.byKey(NowPlayingScreen.artKey),
          );
          expect(
            tester.getRect(find.text('Midnight Drive')).top,
            greaterThanOrEqualTo(cover.top - 0.5),
          );
          expect(
            tester.getRect(find.text(album)).bottom,
            lessThanOrEqualTo(cover.bottom + 0.5),
          );
          expect(linesOf(artist), 2);
          if (phone == iPhone14ProMax) {
            expect(linesOf(album), 2);
          }
        }
      }
    });

    testWidgets('grows only as far as the song\'s longest line needs', (
      WidgetTester tester,
    ) async {
      final String wraps = List<String>.filled(7, 'placeholder').join(' ');
      source.answer = LyricsText(
        LyricsKind.synced,
        '[00:01.00]Short\n[00:05.00]$wraps\n[00:09.00]Short again',
      );
      await start(tester, phone: narrowPhone, largeText: true);
      final double height = panelRect(tester).height;
      expect(songShare(tester), lessThan(0.6));

      playback.report(_playing(position: const Duration(seconds: 6)));
      await tester.pumpAndSettle();
      expect(highlighted(tester), wraps);
      expect(panelRect(tester).height, height);
      final Rect line = tester.getRect(find.byKey(LyricsPanel.currentLineKey));
      expect(line.top - panelRect(tester).top, inInclusiveRange(9, 14));
      expect(panelRect(tester).bottom - line.bottom, inInclusiveRange(9, 14));
      expectTrackAbovePanel(tester);

      // The next song has only short lines.
      source.answer = LyricsText(LyricsKind.synced, fakeLrc(40));
      playback.report(_playing(uri: 'spotify:track:next'));
      await tester.pumpAndSettle();
      expect(songShare(tester), greaterThan(0.6));
      await tester.pump(LyricsPanel.settleDelay);
      await tester.pumpAndSettle();
      expect(songShare(tester), greaterThan(0.6));
    });
  });

  group('synced lyrics', () {
    void expectInMiddle(WidgetTester tester) => expect(
      tester.getRect(find.byKey(LyricsPanel.currentLineKey)).center.dy,
      moreOrLessEquals(panelRect(tester).center.dy, epsilon: 1),
    );

    testWidgets('keep the line being sung in the middle', (
      WidgetTester tester,
    ) async {
      await start(tester, player: _playing(paused: false));
      expect(highlighted(tester), isNull);
      await tester.pump(const Duration(milliseconds: 9690));
      expect(highlighted(tester), isNull);
      await tester.pump(const Duration(milliseconds: 100));
      expect(highlighted(tester), 'Placeholder line 1');
      await tester.pump(LyricsPanel.scrollDuration);
      await tester.pump();
      expectInMiddle(tester);

      // A pause holds it.
      playback.report(_playing(position: const Duration(seconds: 111)));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 30));
      expect(highlighted(tester), 'Placeholder line 21');
      expectInMiddle(tester);

      // The last one too.
      playback.report(_playing(position: const Duration(seconds: 290)));
      await tester.pumpAndSettle();
      expect(highlighted(tester), 'Placeholder line 40');
      expectInMiddle(tester);
    });

    testWidgets('long names stand still beside them, and only them', (
      WidgetTester tester,
    ) async {
      final String title = 'A Placeholder Title Without an End ' * 3;
      ScrollingNamesState names() =>
          tester.state<ScrollingNamesState>(find.byType(ScrollingNames));
      await start(tester, open: false, player: _playing(title: title));
      expect(names().isWaiting, isTrue);

      await showLyrics(tester);
      expect(panel(tester).follows(_playing()), isTrue);
      expect(names().isWaiting, isFalse);
      expect(tester.takeException(), isNull);

      // The next song's lyrics have no times.
      source.answer = LyricsText(LyricsKind.plain, _long);
      final PlayerState next = _playing(
        uri: 'spotify:track:next',
        title: title,
      );
      playback.report(next);
      await tester.pump();
      expect(names().isWaiting, isTrue);
      await tester.pump(LyricsPanel.settleDelay);
      await tester.pump();
      expect(find.text(LyricsPanel.unsyncedLabel), findsOneWidget);
      await tester.pump(ScrollingNames.startDelay);
      expect(names().scrolling, title);

      // Back to a song with times, and then without the panel.
      playback.report(_playing(title: title));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(panel(tester).follows(_playing()), isTrue);
      expect(names().scrolling, isNull);
      expect(names().isWaiting, isFalse);
      await pressCenter(tester);
      expect(names().isWaiting, isTrue);
    });

    testWidgets('the wheel scrubs, and the lines follow', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await turnWheel(tester, 4, settle: false);
      await tester.pump();
      expect(haptics.ticks, 4);
      expect(highlighted(tester), 'Placeholder line 3');
      expect(playback.seeks, isEmpty);
      await tester.pump(NowPlayingScreen.seekDelay);
      expect(playback.seeks, <Duration>[const Duration(seconds: 20)]);
      expect(find.byType(LyricsPanel), findsOneWidget);
      await tester.pump(NowPlayingScreen.seekSettle);
    });

    testWidgets('catch up after time without frames', (
      WidgetTester tester,
    ) async {
      await start(tester, player: _playing(paused: false));
      for (final AppLifecycleState state in <AppLifecycleState>[
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.binding.delayed(const Duration(seconds: 61));
      for (final AppLifecycleState state in <AppLifecycleState>[
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      await tester.pump(LyricsPanel.scrollDuration);
      await tester.pump();
      expect(highlighted(tester), 'Placeholder line 11');
      playback.report(_playing());
      await tester.pumpAndSettle();
    });

    testWidgets('gliding paints only the lines, and the time doesn\'t', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await tester.pumpAndSettle();
      final RenderObject lines = tester.renderObject(find.byType(LyricsPanel));
      final RenderObject screen = tester.renderObject(
        find.byType(NowPlayingScreen),
      );
      bool isIn(RenderObject parent, RenderObject object) {
        for (RenderObject? at = object; at != null; at = at.parent) {
          if (identical(at, parent)) {
            return true;
          }
        }
        return false;
      }

      /// Whether [frame] paints in the panel, and whether it paints any text of
      /// the screen outside it.
      Future<({bool panel, bool rest})> painted(Duration frame) async {
        final Set<RenderObject> objects = <RenderObject>{};
        debugOnProfilePaint = objects.add;
        await tester.pump(frame);
        debugOnProfilePaint = null;
        return (
          panel: objects.any((RenderObject object) => isIn(lines, object)),
          rest: objects.any(
            (RenderObject object) =>
                object is RenderParagraph &&
                isIn(screen, object) &&
                !isIn(lines, object),
          ),
        );
      }

      playback.report(_playing(position: const Duration(seconds: 100)));
      // The time changes too, in the first frame.
      expect(await painted(Duration.zero), (panel: true, rest: true));
      const Duration frame = Duration(milliseconds: 50);
      expect(await painted(frame), (panel: true, rest: false));
      expect(await painted(frame), (panel: true, rest: false));
      await tester.pumpAndSettle();

      // A second passes with no new line.
      playback.report(
        _playing(position: const Duration(seconds: 101), paused: false),
      );
      await tester.pump();
      await tester.pump(frame);
      expect(await painted(const Duration(seconds: 1)), (
        panel: false,
        rest: true,
      ));
      playback.report(_playing());
      await tester.pumpAndSettle();
    });

    testWidgets('open at the line being sung, with no movement', (
      WidgetTester tester,
    ) async {
      await start(
        tester,
        player: _playing(position: const Duration(seconds: 100)),
      );
      expect(highlighted(tester), 'Placeholder line 19');
      final double offset = panel(tester).offset;
      await tester.pumpAndSettle();
      expect(panel(tester).offset, offset);
      expectInMiddle(tester);
    });

    testWidgets('highlight nothing in a break', (WidgetTester tester) async {
      source.answer = const LyricsText(
        LyricsKind.synced,
        '[00:01.00]made\n[00:05.00]\n[00:09.00]up',
      );
      await start(tester, player: _playing(position: Duration.zero));
      playback.report(_playing(position: const Duration(seconds: 6)));
      await tester.pumpAndSettle();
      expect(panel(tester).currentLine, 1);
      expect(highlighted(tester), isNull);
    });

    for (final (String name, FakeAccessibilityFeatures features)
        in <(String, FakeAccessibilityFeatures)>[
          (
            'animations off',
            const FakeAccessibilityFeatures(disableAnimations: true),
          ),
          (
            'Reduce Motion on',
            const FakeAccessibilityFeatures(reduceMotion: true),
          ),
        ]) {
      testWidgets('with $name, the lines change without gliding', (
        WidgetTester tester,
      ) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue = features;
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await start(tester);
        playback.report(_playing(position: const Duration(seconds: 100)));
        await tester.pump();
        final double offset = panel(tester).offset;
        expect(highlighted(tester), 'Placeholder line 19');
        expectInMiddle(tester);
        await tester.pump(LyricsPanel.scrollDuration);
        expect(panel(tester).offset, offset);
      });
    }

    testWidgets('a long line shows from its start, and moves no other', (
      WidgetTester tester,
    ) async {
      source.answer = LyricsText(
        LyricsKind.synced,
        '[00:01.00]Short\n[00:05.00]$_long\n[00:09.00]Short again',
      );
      for (final bool largeText in <bool>[false, true]) {
        await tester.pumpWidget(const SizedBox.shrink());
        settings.setNowPlayingPanel(NowPlayingPanel.none.value);
        await start(tester, phone: narrowPhone, largeText: largeText);
        playback.report(_playing(position: const Duration(seconds: 6)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(highlighted(tester), _long);
        final Rect row = tester.getRect(find.byKey(LyricsPanel.currentLineKey));
        final Rect words = tester.getRect(find.text(_long));
        expect(row.top, moreOrLessEquals(panelRect(tester).top, epsilon: 1));
        expect(words.top, greaterThanOrEqualTo(row.top));
        expect(words.bottom, lessThanOrEqualTo(row.bottom));
        expect(words.left, greaterThan(row.left));
        expect(words.right, lessThan(row.right));
      }
    });
  });

  group('lyrics without times', () {
    testWidgets('say so, and the wheel scrolls them', (
      WidgetTester tester,
    ) async {
      source.answer = LyricsText(
        LyricsKind.plain,
        List<String>.generate(40, (int i) => 'Made-up line $i').join('\n'),
      );
      await start(tester);
      expect(find.text(LyricsPanel.unsyncedLabel), findsOneWidget);
      await turnWheel(tester, -2);
      expect(haptics.ticks, 0);
      await turnWheel(tester, 5);
      expect(haptics.ticks, 5);
      final double read = panel(tester).offset;
      expect(read, greaterThan(0));
      expect(highlighted(tester), isNull);

      await tester.pump(const Duration(seconds: 60));
      expect(panel(tester).offset, read);
      await turnWheel(tester, 200);
      expect(find.text(LyricsPanel.credit), findsOneWidget);
      expect(playback.seeks, isEmpty);

      // A new song starts at its top.
      playback.report(_playing(uri: 'spotify:track:next', title: 'Next'));
      await tester.pump();
      await tester.pump(LyricsPanel.settleDelay);
      await tester.pump();
      expect(panel(tester).offset, 0);
    });

    group('paused, scrolled lines are no longer read', () {
      const String time = '1:00 of 5:00';

      /// Starts with lines scrolled by the wheel, which reads one of them.
      Future<void> startScrolled(WidgetTester tester) async {
        source.answer = LyricsText(
          LyricsKind.plain,
          List<String>.generate(40, (int i) => 'Made-up line $i').join('\n'),
        );
        await start(
          tester,
          player: _playing(position: const Duration(minutes: 1)),
        );
        await turnWheel(tester, 5);
        expect(panel(tester).offset, greaterThan(0));
        expect(wheelValue(tester)?.value, startsWith('Made-up line'));
      }

      testWidgets('once an episode comes', (WidgetTester tester) async {
        await startScrolled(tester);
        playback.report(
          _playing(
            uri: 'spotify:episode:one',
            position: const Duration(minutes: 1),
            isEpisode: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(LyricsPanel.episodeMessage), findsOneWidget);
        expect(wheelValue(tester)?.value, time);
        // The change is reported once.
        expect(tester.binding.hasScheduledFrame, isFalse);
      });

      testWidgets('while the lyrics of the next song load', (
        WidgetTester tester,
      ) async {
        await startScrolled(tester);
        playback.report(
          _playing(
            uri: 'spotify:track:next',
            position: const Duration(minutes: 1),
          ),
        );
        // The panel, then the screen, then the wheel.
        for (int i = 0; i < 3; i++) {
          await tester.pump();
        }
        expect(find.text(LyricsPanel.loadingMessage), findsOneWidget);
        expect(wheelValue(tester)?.value, time);
        await tester.pump(LyricsPanel.settleDelay);
        await tester.pumpAndSettle();
      });

      testWidgets('once the panel closes', (WidgetTester tester) async {
        await startScrolled(tester);
        await pressCenter(tester);
        expect(find.byType(LyricsPanel), findsNothing);
        expect(wheelValue(tester)?.value, time);
      });

      testWidgets('and leaving as the song changes does no harm', (
        WidgetTester tester,
      ) async {
        await startScrolled(tester);
        playback.report(_playing(uri: 'spotify:track:next'));
        await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
        await tester.pumpAndSettle();
        expect(find.byType(LyricsPanel), findsNothing);
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('that fit whole leave the wheel to scrubbing', (
      WidgetTester tester,
    ) async {
      source.answer = const LyricsText(LyricsKind.plain, 'One\nTwo');
      await start(tester);
      await turnWheel(tester, 2, settle: false);
      await tester.pump(NowPlayingScreen.seekDelay);
      expect(playback.seeks, <Duration>[const Duration(seconds: 10)]);
      await tester.pump(NowPlayingScreen.seekSettle);
    });

    testWidgets('a screen reader moves a line at a time, from the first', (
      WidgetTester tester,
    ) async {
      source.answer = LyricsText(
        LyricsKind.plain,
        <String>[
          'One',
          'Two',
          '',
          'Three',
          ...List<String>.filled(30, 'x'),
        ].join('\n'),
      );
      await start(tester);
      await tester.pumpAndSettle();
      expect(wheelValue(tester)?.value, 'One');
      expect(wheelValue(tester)?.increased, 'Two');
      final ClickWheel wheel = tester.widget(find.byType(ClickWheel));
      expect(wheel.onAdjust!(1), isTrue);
      await tester.pumpAndSettle();
      expect(wheelValue(tester)?.value, 'Two');
      wheel.onAdjust!(1);
      await tester.pumpAndSettle();
      expect(wheelValue(tester)?.value, 'Three');
    });
  });

  group('lookups', () {
    testWidgets('a new song shows its own lyrics, looked up once', (
      WidgetTester tester,
    ) async {
      source.answers['Paper Satellites'] = const LyricsText(
        LyricsKind.synced,
        '[00:00.50]Another made-up line\n[00:09.00]And one more',
      );
      await start(
        tester,
        player: _playing(position: const Duration(seconds: 100)),
      );
      playback.report(
        _playing(
          uri: 'spotify:track:next',
          title: 'Paper Satellites',
          position: const Duration(seconds: 1),
        ),
      );
      await tester.pump();
      expect(find.text(LyricsPanel.loadingMessage), findsOneWidget);
      await tester.pump(LyricsPanel.settleDelay);
      await tester.pump();
      expect(highlighted(tester), 'Another made-up line');

      // The first song again, which is kept.
      playback.report(_playing(position: const Duration(seconds: 12)));
      await tester.pump();
      await tester.pump();
      expect(highlighted(tester), 'Placeholder line 1');
      expect(source.lookups, <String>['Midnight Drive', 'Paper Satellites']);
    });

    testWidgets('songs skipped past are not looked up', (
      WidgetTester tester,
    ) async {
      await start(tester);
      for (int i = 1; i <= 5; i++) {
        playback.report(_playing(uri: 'spotify:track:$i', title: 'Song $i'));
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.pump(LyricsPanel.settleDelay);
      expect(source.lookups, <String>['Midnight Drive', 'Song 5']);
    });

    testWidgets('wait while another screen is in front', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await holdCenter(tester);
      expect(find.text('Get Info'), findsOneWidget);
      playback.report(_playing(uri: 'spotify:track:next', title: 'Next'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(source.lookups, hasLength(1));

      await pressMenu(tester);
      await tester.pump();
      expect(source.lookups, <String>['Midnight Drive', 'Next']);
    });

    testWidgets('a late answer for the old song is ignored', (
      WidgetTester tester,
    ) async {
      final Completer<void> gate = source.gate = Completer<void>();
      await start(tester);
      expect(find.text(LyricsPanel.loadingMessage), findsOneWidget);
      playback.report(
        _playing(uri: 'spotify:episode:1', title: 'Episode', isEpisode: true),
      );
      await tester.pump();
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text(LyricsPanel.episodeMessage), findsOneWidget);
      expect(source.lookups, hasLength(1));
    });

    testWidgets('say when there are none, or no words', (
      WidgetTester tester,
    ) async {
      for (final (LyricsKind kind, String message) in <(LyricsKind, String)>[
        (LyricsKind.none, LyricsPanel.noLyricsMessage),
        (LyricsKind.instrumental, LyricsPanel.instrumentalMessage),
      ]) {
        await tester.pumpWidget(const SizedBox.shrink());
        settings.setNowPlayingPanel(NowPlayingPanel.none.value);
        source.answer = LyricsText(kind);
        await start(tester);
        expect(find.text(message), findsOneWidget);
        // The wheel scrubs as ever.
        await turnWheel(tester, 1);
        expect(haptics.ticks, 1);
        await tester.pump(NowPlayingScreen.seekSettle);
      }
    });

    testWidgets('that fail are tried once more, and when it opens again', (
      WidgetTester tester,
    ) async {
      source.error = LyricsFailure.unreachable;
      await start(tester);
      expect(find.text(LyricsFailure.unreachable.message), findsOneWidget);
      await tester.pump(LyricsPanel.retryDelay);
      await tester.pump();
      expect(source.lookups, hasLength(2));
      await tester.pump(const Duration(minutes: 5));
      expect(source.lookups, hasLength(2));

      source.error = null;
      await pressCenter(tester);
      await showLyrics(tester);
      expect(source.lookups, hasLength(3));
      expect(find.text('Placeholder line 1'), findsOneWidget);
    });

    testWidgets('an unexpected error counts as a failure', (
      WidgetTester tester,
    ) async {
      source.error = StateError('unexpected');
      await start(tester);
      expect(find.text(LyricsFailure.failed.message), findsOneWidget);
      await tester.pump(LyricsPanel.retryDelay);
    });
  });

  group('golden', () {
    useThresholdGoldenComparator();

    /// Made-up lines, some long enough to wrap.
    const String lrc =
        '[00:05.00]Placeholder words to start with\n'
        '[00:10.00]Another line that nobody wrote\n'
        '[00:15.00]This one is a good deal longer, so that it wraps on a '
        'narrow phone\n'
        '[00:20.00]A short one\n'
        '[00:25.00]\n'
        '[00:27.00]More made-up words after a break\n'
        '[00:32.00]And a few more to fill the panel\n'
        '[00:37.00]Nearly there\n'
        '[00:42.00]The last placeholder';

    Future<void> showArt(WidgetTester tester) async {
      playback.images['spotify:image:drive'] = await fakeArt(
        tester,
        ringRadius: 14 / 64,
        ringWidth: 2,
      );
      playback.report(_playing(position: const Duration(seconds: 21)));
      await tester.pumpAndSettle();
      await decodeArt(tester);
    }

    for (final (Phone phone, String name) in <(Phone, String)>[
      (iPhone17Pro, 'iphone_17_pro_402x874'),
      (narrowPhone, 'narrow_320x568'),
    ]) {
      for (final (String kind, bool largeText, bool open)
          in <(String, bool, bool)>[
            ('synced', false, true),
            ('large_text', true, true),
            ('closed', false, false),
          ]) {
        testWidgets(
          'Lyrics panel, $kind, on a ${phone.name}',
          skip: !kGoldensSupported,
          tags: kGoldenTag,
          (WidgetTester tester) async {
            source.answer = const LyricsText(LyricsKind.synced, lrc);
            await start(
              tester,
              phone: phone,
              devicePixelRatio: 2,
              largeText: largeText,
              open: open,
            );
            await showArt(tester);
            await expectLater(
              find.byType(RotorApp),
              matchesGoldenFile('goldens/lyrics_panel_${kind}_$name.png'),
            );
          },
        );
      }

      testWidgets(
        'Lyrics panel without times on a ${phone.name}',
        skip: !kGoldensSupported,
        tags: kGoldenTag,
        (WidgetTester tester) async {
          source.answer = LyricsText(
            LyricsKind.plain,
            lrc.replaceAll(RegExp(r'\[[^\]]*\]'), ''),
          );
          await start(tester, phone: phone, devicePixelRatio: 2);
          await showArt(tester);
          await expectLater(
            find.byType(RotorApp),
            matchesGoldenFile('goldens/lyrics_panel_unsynced_$name.png'),
          );
        },
      );
    }
  });
}
