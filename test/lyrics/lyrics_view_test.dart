import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/lyrics/lyrics_view.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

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
  Duration position = Duration.zero,
  bool paused = true,
  bool isEpisode = false,
}) => PlayerState(
  trackUri: uri,
  trackName: title,
  artistName: 'The Placeholders',
  albumName: 'Night Routes',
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

  setUp(() {
    // Lines at 0:10, 0:15 and so on.
    source = FakeLyricsSource(LyricsText(LyricsKind.synced, fakeLrc(40)));
  });

  /// Starts the app on Now Playing with [player], and unless [open] is
  /// false, opens the lyrics.
  Future<void> start(
    WidgetTester tester, {
    PlayerState? player,
    Phone phone = iPhone17Pro,
    double devicePixelRatio = 3,
    bool largeText = false,
    bool open = true,
    bool withLyrics = true,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    playback = FakePlayback()..report(player ?? _playing());
    haptics = FakeHaptics();
    final RotorSettings settings = RotorSettings.inMemory();
    addTearDown(settings.dispose);
    if (largeText) {
      settings.toggle(BoolSetting.largeText);
    }
    await tester.pumpWidget(
      RotorApp(
        haptics: haptics,
        playback: playback,
        settings: settings,
        spotify: fakeSpotify(),
        lyrics: withLyrics ? LyricsLibrary(source: source) : null,
        root: const NowPlayingSpec(),
      ),
    );
    await tester.pump();
    if (open) {
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pump();
      await tester.pump();
      expect(find.byType(LyricsView), findsOneWidget);
    }
  }

  LyricsViewState view(WidgetTester tester) =>
      tester.state<LyricsViewState>(find.byType(LyricsView));

  String title(WidgetTester tester) =>
      tester.widget<TitleBar>(find.byType(TitleBar).last).title;

  /// The highlighted line, or null.
  String? highlighted(WidgetTester tester) {
    final Finder line = find.descendant(
      of: find.byKey(LyricsView.currentLineKey),
      matching: find.byType(Text),
    );
    return line.evaluate().isEmpty ? null : tester.widget<Text>(line).data;
  }

  Rect page(WidgetTester tester) => tester.getRect(find.byType(LyricsView));

  WheelSemanticsValue? wheelValue(WidgetTester tester) =>
      tester.widget<ClickWheel>(find.byType(ClickWheel)).semanticsValue;

  void report(PlayerState player) => playback.report(player);

  group('getting there and back', () {
    testWidgets('center opens the lyrics, and center or MENU leaves them', (
      WidgetTester tester,
    ) async {
      await start(tester);
      expect(title(tester), 'Midnight Drive');

      await pressCenter(tester);
      expect(find.byType(LyricsView), findsNothing);
      expect(title(tester), NowPlayingScreen.title);
      expect(find.byKey(NowPlayingScreen.progressKey), findsOneWidget);

      await pressCenter(tester);
      expect(find.byType(LyricsView), findsOneWidget);
      await pressMenu(tester);
      expect(find.byType(LyricsView), findsNothing);
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      expect(source.lookups, hasLength(1));
    });

    testWidgets('MENU leaves Now Playing only after the lyrics', (
      WidgetTester tester,
    ) async {
      usePhone(tester, iPhone17Pro);
      playback = FakePlayback()..report(_playing());
      await tester.pumpWidget(
        RotorApp(
          haptics: FakeHaptics(),
          playback: playback,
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
      expect(find.byType(LyricsView), findsOneWidget);

      await pressMenu(tester);
      expect(title(tester), NowPlayingScreen.title);
      await pressMenu(tester);
      expect(title(tester), 'Menu');
    });

    testWidgets('center ends a scrub before it opens the lyrics', (
      WidgetTester tester,
    ) async {
      await start(tester, open: false);
      await turnWheel(tester, 2, settle: false);
      expect(playback.seeks, isEmpty);

      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pump();
      expect(playback.seeks, <Duration>[const Duration(seconds: 10)]);
      expect(find.byType(LyricsView), findsNothing);

      // The lyrics follow the seek before Spotify reports it.
      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
      await tester.pump();
      await tester.pump();
      expect(highlighted(tester), 'Placeholder line 1');
      await tester.pump(NowPlayingScreen.seekSettle);
    });

    testWidgets('without lyrics to look up, center does nothing', (
      WidgetTester tester,
    ) async {
      await start(tester, open: false, withLyrics: false);
      await pressCenter(tester);
      expect(find.byType(LyricsView), findsNothing);
    });

    testWidgets('with nothing playing, center does nothing', (
      WidgetTester tester,
    ) async {
      await start(tester, open: false, player: _playing(uri: ''));
      await pressCenter(tester);
      expect(find.byType(LyricsView), findsNothing);
      expect(find.text(NowPlayingScreen.emptyMessage), findsOneWidget);
    });

    testWidgets('⏯ ⏮ ⏭ and holding work on the lyrics', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await tester.tapAt(wheelPoint(tester, 0));
      await tester.tapAt(wheelPoint(tester, 90));
      await tester.tapAt(wheelPoint(tester, 180));
      await tester.pump();
      expect(playback.commands, <Object>['next', 'playPause', 'previous']);

      await holdCenter(tester);
      expect(title(tester), 'Midnight Drive');
      expect(find.text('Get Info'), findsOneWidget);
      await pressMenu(tester);
      expect(find.byType(LyricsView), findsOneWidget);
    });
  });

  group('following the song', () {
    testWidgets('highlights the line being sung and keeps it in the middle', (
      WidgetTester tester,
    ) async {
      await start(tester, player: _playing(paused: false));
      expect(highlighted(tester), isNull);
      expect(view(tester).offset, 0);

      await tester.pump(const Duration(milliseconds: 9900));
      expect(highlighted(tester), isNull);
      await tester.pump(const Duration(milliseconds: 100));
      expect(highlighted(tester), 'Placeholder line 1');

      await tester.pump(const Duration(seconds: 100));
      await tester.pump(LyricsView.scrollDuration);
      await tester.pump();
      expect(highlighted(tester), 'Placeholder line 21');
      final Rect line = tester.getRect(find.byKey(LyricsView.currentLineKey));
      final double middle =
          (page(tester).bottom + tester.getRect(find.byType(TitleBar)).bottom) /
          2;
      expect(line.center.dy, moreOrLessEquals(middle, epsilon: 1));
      expect(line.width, page(tester).width);

      // A pause holds it.
      report(_playing(position: const Duration(seconds: 111)));
      await tester.pump(const Duration(seconds: 30));
      expect(highlighted(tester), 'Placeholder line 21');
    });

    testWidgets('follows a seek back and forth', (WidgetTester tester) async {
      await start(tester);
      for (final (int seconds, String line) in <(int, String)>[
        (205, 'Placeholder line 40'),
        (12, 'Placeholder line 1'),
        (100, 'Placeholder line 19'),
      ]) {
        report(_playing(position: Duration(seconds: seconds)));
        await tester.pumpAndSettle();
        expect(highlighted(tester), line);
        expect(find.byKey(LyricsView.currentLineKey), findsOneWidget);
      }
    });

    testWidgets('catches up after time without frames', (
      WidgetTester tester,
    ) async {
      await start(tester, player: _playing(paused: false));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.binding.delayed(const Duration(seconds: 61));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(highlighted(tester), 'Placeholder line 11');
      report(_playing());
      await tester.pumpAndSettle();
    });

    testWidgets('opens at the line being sung, with no scroll to it', (
      WidgetTester tester,
    ) async {
      await start(
        tester,
        player: _playing(position: const Duration(seconds: 100)),
      );
      expect(highlighted(tester), 'Placeholder line 19');
      final double offset = view(tester).offset;
      expect(offset, greaterThan(0));
      await tester.pumpAndSettle();
      expect(view(tester).offset, offset);
    });

    testWidgets('nothing is highlighted in a break', (
      WidgetTester tester,
    ) async {
      source.answer = const LyricsText(
        LyricsKind.synced,
        '[00:01.00]made\n[00:05.00]\n[00:09.00]up',
      );
      await start(tester, player: _playing(position: Duration.zero));
      report(_playing(position: const Duration(seconds: 6)));
      await tester.pumpAndSettle();
      expect(view(tester).currentLine, 1);
      expect(highlighted(tester), isNull);
    });
  });

  group('the wheel', () {
    testWidgets('scrolls with ticks, and the lines come back after a rest', (
      WidgetTester tester,
    ) async {
      await start(
        tester,
        player: _playing(position: const Duration(seconds: 100)),
      );
      final double followed = view(tester).offset;

      await turnWheel(tester, 6, settle: false);
      await tester.pump();
      expect(haptics.ticks, 6);
      expect(playback.seeks, isEmpty);
      expect(view(tester).offset, greaterThan(followed));
      expect(view(tester).isReading, isTrue);

      // Another turn starts the wait again.
      await tester.pump(LyricsView.returnDelay - const Duration(seconds: 1));
      await turnWheel(tester, -1, settle: false);
      await tester.pump(LyricsView.returnDelay - const Duration(seconds: 1));
      expect(view(tester).isReading, isTrue);

      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(view(tester).isReading, isFalse);
      expect(view(tester).offset, followed);
    });

    testWidgets('a new line leaves the scroll alone while reading', (
      WidgetTester tester,
    ) async {
      await start(tester);
      await turnWheel(tester, 8, settle: false);
      final double read = view(tester).offset;
      report(_playing(position: const Duration(seconds: 12)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(view(tester).currentLine, 0);
      expect(view(tester).offset, read);

      // The center button goes back at once.
      await pressCenter(tester);
      expect(find.byType(LyricsView), findsOneWidget);
      expect(view(tester).isReading, isFalse);
      expect(highlighted(tester), 'Placeholder line 1');
    });

    testWidgets('no tick past either end', (WidgetTester tester) async {
      await start(tester);
      await turnWheel(tester, -3, settle: false);
      expect(haptics.ticks, 0);
      expect(view(tester).isReading, isFalse);

      await turnWheel(tester, 400, settle: false);
      await tester.pump();
      final int ticks = haptics.ticks;
      expect(find.text(LyricsView.credit), findsOneWidget);
      await turnWheel(tester, 3, settle: false);
      expect(haptics.ticks, ticks);
      await tester.pump(LyricsView.returnDelay);
      await tester.pumpAndSettle();
    });

    testWidgets('lyrics without times only scroll by hand', (
      WidgetTester tester,
    ) async {
      source.answer = LyricsText(
        LyricsKind.plain,
        List<String>.generate(40, (int i) => 'Made-up line $i').join('\n'),
      );
      await start(tester, player: _playing(paused: false));
      await turnWheel(tester, 5, settle: false);
      final double read = view(tester).offset;
      expect(read, greaterThan(0));

      await tester.pump(const Duration(seconds: 60));
      expect(view(tester).offset, read);
      expect(highlighted(tester), isNull);
      report(_playing());
      await tester.pump();
      await pressCenter(tester);
      expect(find.byType(LyricsView), findsNothing);
    });
  });

  group('a new song', () {
    testWidgets('shows its own lyrics', (WidgetTester tester) async {
      source.answers['Paper Satellites'] = const LyricsText(
        LyricsKind.synced,
        '[00:00.50]Another made-up line\n[00:09.00]And one more',
      );
      await start(
        tester,
        player: _playing(position: const Duration(seconds: 100)),
      );
      await turnWheel(tester, 3, settle: false);

      report(
        _playing(
          uri: 'spotify:track:next',
          title: 'Paper Satellites',
          position: const Duration(seconds: 1),
        ),
      );
      await tester.pump();
      expect(title(tester), 'Paper Satellites');
      expect(find.text(LyricsView.loadingMessage), findsOneWidget);
      await tester.pump(LyricsView.settleDelay);
      await tester.pump();
      expect(highlighted(tester), 'Another made-up line');
      expect(view(tester).isReading, isFalse);
      expect(view(tester).offset, 0);

      // The first song again, which is kept.
      report(_playing(position: const Duration(seconds: 12)));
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
        report(_playing(uri: 'spotify:track:$i', title: 'Song $i'));
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.pump(LyricsView.settleDelay);
      expect(source.lookups, <String>['Midnight Drive', 'Song 5']);
    });

    testWidgets('a late answer for the old song is ignored', (
      WidgetTester tester,
    ) async {
      final Completer<void> gate = source.gate = Completer<void>();
      await start(tester);
      report(
        _playing(uri: 'spotify:episode:1', title: 'Episode', isEpisode: true),
      );
      await tester.pump();
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text(LyricsView.episodeMessage), findsOneWidget);
    });
  });

  group('without lines to show', () {
    testWidgets('says it is loading, then what it found', (
      WidgetTester tester,
    ) async {
      final Completer<void> gate = source.gate = Completer<void>();
      source.answer = const LyricsText(LyricsKind.none);
      await start(tester);
      expect(find.text(LyricsView.loadingMessage), findsOneWidget);
      await turnWheel(tester, 3);
      expect(haptics.ticks, 0);

      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text(LyricsView.noLyricsMessage), findsOneWidget);
      expect(wheelValue(tester)?.value, LyricsView.noLyricsMessage);
    });

    testWidgets('an instrumental song says so', (WidgetTester tester) async {
      source.answer = const LyricsText(LyricsKind.instrumental);
      await start(tester);
      expect(find.text(LyricsView.instrumentalMessage), findsOneWidget);
    });

    testWidgets('an episode is never looked up', (WidgetTester tester) async {
      await start(
        tester,
        player: _playing(uri: 'spotify:episode:1', isEpisode: true),
      );
      expect(find.text(LyricsView.episodeMessage), findsOneWidget);
      expect(source.lookups, isEmpty);

      // ⏭ skips within it, as on Now Playing.
      await tester.tapAt(wheelPoint(tester, 0));
      await tester.pump();
      expect(playback.commands, <Object>[const Duration(seconds: 30)]);
      await tester.pump(NowPlayingScreen.seekSettle);
    });

    testWidgets('center tries again after a failure', (
      WidgetTester tester,
    ) async {
      source.error = LyricsFailure.unreachable;
      await start(tester);
      expect(
        find.textContaining(LyricsFailure.unreachable.message),
        findsOneWidget,
      );
      expect(find.textContaining(LyricsView.retryMessage), findsOneWidget);
      await tester.pump(const Duration(minutes: 1));
      expect(source.lookups, hasLength(1));

      source.error = null;
      await pressCenter(tester);
      expect(source.lookups, hasLength(2));
      expect(find.text('Placeholder line 1'), findsOneWidget);
    });

    testWidgets('an unexpected error counts as a failure', (
      WidgetTester tester,
    ) async {
      source.error = StateError('unexpected');
      await start(tester);
      expect(find.textContaining(LyricsFailure.failed.message), findsOneWidget);
    });
  });

  group('layout', () {
    for (final bool largeText in <bool>[false, true]) {
      testWidgets(
        'long lines wrap in full on a narrow phone, large text: $largeText',
        (WidgetTester tester) async {
          source.answer = LyricsText(
            LyricsKind.synced,
            '[00:01.00]Short\n[00:05.00]$_long\n[00:09.00]Short again',
          );
          await start(tester, phone: narrowPhone, largeText: largeText);
          final double before = tester.getRect(find.text(_long)).top;

          report(_playing(position: const Duration(seconds: 6)));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(highlighted(tester), _long);
          final Rect row = tester.getRect(
            find.byKey(LyricsView.currentLineKey),
          );
          final Rect words = tester.getRect(find.text(_long));
          expect(words.top, greaterThanOrEqualTo(row.top));
          expect(words.bottom, lessThanOrEqualTo(row.bottom));
          expect(words.left, greaterThan(row.left));
          expect(words.right, lessThan(row.right));
          // Its first words are in view, however tall it is.
          expect(
            row.top,
            greaterThanOrEqualTo(
              tester.getRect(find.byType(TitleBar)).bottom - 0.5,
            ),
          );
          expect(before, greaterThan(row.top - 1));

          // The wheel reaches the end of the line, and the last one.
          await turnWheel(tester, 40, settle: false);
          await tester.pump();
          expect(find.text(LyricsView.credit), findsOneWidget);
          await tester.pump(LyricsView.returnDelay);
          await tester.pumpAndSettle();
        },
      );
    }

    testWidgets('the highlight moves no line', (WidgetTester tester) async {
      source.answer = LyricsText(
        LyricsKind.synced,
        '[00:01.00]${_long.substring(0, 80)}\n[00:05.00]Second',
      );
      await start(tester);
      final double top = tester.getRect(find.text('Second')).top;
      report(_playing(position: const Duration(seconds: 2)));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('Second')).top, top);
    });
  });

  group('a screen reader', () {
    testWidgets('hears nothing new as the lines change', (
      WidgetTester tester,
    ) async {
      await start(tester);
      for (final int seconds in <int>[12, 17, 60]) {
        report(_playing(position: Duration(seconds: seconds)));
        await tester.pumpAndSettle();
        expect(wheelValue(tester)?.value, LyricsView.followingValue);
      }
    });

    testWidgets('turns a line at a time and reads it, and stays there', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await start(
        tester,
        player: _playing(position: const Duration(seconds: 12)),
      );
      await tester.pumpAndSettle();
      final ClickWheel wheel = tester.widget(find.byType(ClickWheel));
      expect(wheelValue(tester)?.increased, 'Placeholder line 2');

      wheel.onAdjust!(1);
      await tester.pumpAndSettle();
      wheel.onAdjust!(1);
      await tester.pumpAndSettle();
      expect(wheelValue(tester)?.value, 'Placeholder line 3');
      expect(wheelValue(tester)?.decreased, 'Placeholder line 2');

      await tester.pump(LyricsView.returnDelay * 5);
      expect(wheelValue(tester)?.value, 'Placeholder line 3');
      await pressCenter(tester);
      expect(wheelValue(tester)?.value, LyricsView.followingValue);
      handle.dispose();
    });

    testWidgets('the first turn moves a line in lyrics without times', (
      WidgetTester tester,
    ) async {
      source.answer = const LyricsText(LyricsKind.plain, 'One\nTwo\n\nThree');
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
      expect(wheel.onAdjust!(1), isFalse);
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
      testWidgets('with $name, the lines jump', (WidgetTester tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue = features;
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await start(tester);
        report(_playing(position: const Duration(seconds: 100)));
        await tester.pump();
        final double offset = view(tester).offset;
        expect(offset, greaterThan(0));
        await tester.pump(LyricsView.scrollDuration);
        expect(view(tester).offset, offset);
      });
    }
  });

  group('golden', () {
    useThresholdGoldenComparator();

    testWidgets(
      'Classic lyrics on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await start(
          tester,
          devicePixelRatio: 2,
          player: _playing(position: const Duration(seconds: 62)),
        );
        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/lyrics_iphone_17_pro_402x874.png'),
        );
      },
    );

    testWidgets(
      'Classic lyrics in large text on a narrow phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        source.answer = const LyricsText(
          LyricsKind.synced,
          '[00:01.00]A short placeholder line\n'
          '[00:05.00]A placeholder line that is long enough to take up '
          'more than one row on a narrow phone\n'
          '[00:09.00]\n'
          '[00:12.00]Another placeholder line',
        );
        await start(
          tester,
          phone: narrowPhone,
          devicePixelRatio: 2,
          largeText: true,
          player: _playing(position: const Duration(seconds: 6)),
        );
        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/lyrics_large_text_narrow_320x568.png'),
        );
      },
    );

    testWidgets(
      'Classic lyrics that could not load on a small phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        source.error = LyricsFailure.unreachable;
        await start(tester, phone: smallPhone, devicePixelRatio: 2);
        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/lyrics_unreachable_small_375x667.png'),
        );
      },
    );
  });
}
