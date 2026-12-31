import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/hold_hint.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/hold_hint_place.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

import '../spotify/fakes.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/fake_settings_store.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

const PlayerState _song = PlayerState(
  trackUri: 'spotify:track:drive',
  trackName: 'Midnight Drive',
  artistName: 'The Placeholders',
  albumName: 'Night Routes',
  position: Duration(minutes: 1),
  duration: Duration(minutes: 3),
  // Paused, so the screen settles.
  isPaused: true,
);

const PlayerState _episode = PlayerState(
  trackUri: 'spotify:episode:one',
  trackName: 'Episode One',
  artistName: 'A Show',
  albumName: 'A Show',
  position: Duration(minutes: 1),
  duration: Duration(minutes: 3),
  isPaused: true,
  isEpisode: true,
);

/// The hint shown, in either length, or null.
String? _hint(WidgetTester tester) {
  for (final String text in <String>[HoldHint.text, HoldHint.shortText]) {
    if (find.text(text).evaluate().isNotEmpty) {
      return text;
    }
  }
  return null;
}

void main() {
  late FakeSettingsStore store;
  late FakePlayback playback;
  late int holds;

  setUp(() {
    store = FakeSettingsStore();
    playback = FakePlayback();
    holds = 0;
  });

  /// Launches the app on [store], with a list whose first row has no
  /// options and whose other rows do, or with the main menu.
  Future<void> launch(
    WidgetTester tester, {
    Phone phone = iPhone17Pro,
    double devicePixelRatio = 3,
    bool list = true,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      RotorApp(
        haptics: FakeHaptics(),
        playback: playback,
        settings: RotorSettings(store),
        spotify: fakeSpotify(auth: FakeSpotifyAuth(loggedIn: true)),
        root: list
            ? ListSpec(
                title: 'Night Routes',
                items: <ListItem>[
                  const ListItem(title: 'Shuffle'),
                  for (final String title in <String>[
                    'Midnight Drive',
                    'Empty Platform',
                    'Last Bus',
                  ])
                    ListItem(
                      title: title,
                      detail: 'The Placeholders',
                      onHold: (_) => holds++,
                    ),
                ],
              )
            : MenuTree.main,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openNowPlaying(WidgetTester tester, PlayerState player) async {
    playback.report(player);
    await tester.pumpAndSettle();
    final List<String> rows = tester
        .widgetList<ListRow>(find.byType(ListRow))
        .map((ListRow row) => row.item.title)
        .toList();
    await turnWheel(tester, rows.indexOf(NowPlayingScreen.title));
    await pressCenter(tester);
    expect(
      tester.widget<TitleBar>(find.byType(TitleBar).last).title,
      NowPlayingScreen.title,
    );
  }

  group('in a list, the hint', () {
    testWidgets('shows once the wheel rests on a row with options, for a '
        'moment', (WidgetTester tester) async {
      await launch(tester);
      await tester.pump(HoldHint.rest * 2);
      expect(_hint(tester), isNull);

      await turnWheel(tester, 1);
      await tester.pump(HoldHint.rest - const Duration(milliseconds: 500));
      expect(_hint(tester), isNull);
      await tester.pump(const Duration(milliseconds: 500));
      expect(_hint(tester), HoldHint.text);
      expect(find.text('Night Routes'), findsNothing);

      await tester.pump(HoldHint.duration);
      expect(_hint(tester), isNull);
      expect(find.text('Night Routes'), findsOneWidget);
    });

    testWidgets('goes away with a turn, and shows once per launch', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await turnWheel(tester, 1);
      await tester.pump(HoldHint.rest);
      expect(_hint(tester), isNotNull);
      await tester.pump(HoldHint.countsAfter);

      await turnWheel(tester, 1);
      expect(_hint(tester), isNull);
      await tester.pump(HoldHint.rest);
      expect(_hint(tester), isNull);
    });

    testWidgets('does not count when it goes away at once', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      // Down and up again between two rows, more often than hints there are.
      for (int i = 0; i <= HoldHintPlace.maxHints; i++) {
        await turnWheel(tester, i.isEven ? 1 : -1);
        if (i.isOdd) {
          await turnWheel(tester, 1);
        }
        await tester.pump(HoldHint.rest);
        expect(_hint(tester), isNotNull);
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(store.strings, isEmpty);
    });

    testWidgets('shows in three launches at most', (WidgetTester tester) async {
      for (int i = 0; i < 4; i++) {
        await launch(tester);
        await turnWheel(tester, 1);
        await tester.pump(HoldHint.rest);
        expect(_hint(tester), i < HoldHintPlace.maxHints ? isNotNull : isNull);
        await tester.pump(HoldHint.countsAfter);
      }
    });

    testWidgets('never shows again once the button was held', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await turnWheel(tester, 1);
      await holdCenter(tester);
      expect(holds, 1);

      await launch(tester);
      await turnWheel(tester, 1);
      await tester.pump(HoldHint.rest);
      expect(_hint(tester), isNull);

      // Now Playing still has its own.
      await launch(tester, list: false);
      await openNowPlaying(tester, _song);
      await tester.pump(HoldHint.rest);
      expect(_hint(tester), HoldHint.text);
    });
  });

  group('on Now Playing, the hint', () {
    testWidgets('shows for a song, and the song stays in view', (
      WidgetTester tester,
    ) async {
      await launch(tester, list: false);
      await openNowPlaying(tester, _song);
      final Rect title = tester.getRect(find.text('Midnight Drive'));
      final Rect bar = tester.getRect(find.byKey(NowPlayingScreen.progressKey));

      await tester.pump(HoldHint.rest);
      expect(_hint(tester), HoldHint.text);
      expect(tester.getRect(find.text('Midnight Drive')), title);
      expect(tester.getRect(find.byKey(NowPlayingScreen.progressKey)), bar);
      expect(
        tester.getRect(find.text(HoldHint.text)).bottom,
        lessThan(title.top),
      );

      await tester.pump(HoldHint.duration);
      expect(_hint(tester), isNull);
    });

    testWidgets('stays away while the screen is dim', (
      WidgetTester tester,
    ) async {
      store.strings[BacklightTimer.key] = BacklightTimer.tenSeconds.value;
      await launch(tester, list: false);
      await openNowPlaying(tester, _episode);
      await tester.pump(BacklightTimer.tenSeconds.timeout!);

      // The next song starts on its own.
      playback.report(_song);
      await tester.pump(HoldHint.rest * 2);
      expect(_hint(tester), isNull);
    });

    testWidgets('never shows for an episode, which has no options', (
      WidgetTester tester,
    ) async {
      await launch(tester, list: false);
      await openNowPlaying(tester, _episode);
      await tester.pump(HoldHint.rest * 2);
      expect(_hint(tester), isNull);
    });

    testWidgets('never shows again once the button was held', (
      WidgetTester tester,
    ) async {
      await launch(tester, list: false);
      await openNowPlaying(tester, _song);
      await holdCenter(tester);

      await launch(tester, list: false);
      await openNowPlaying(tester, _song);
      await tester.pump(HoldHint.rest * 2);
      expect(_hint(tester), isNull);
    });
  });

  testWidgets('is lighter than a title, and readable on the title bar', (
    WidgetTester tester,
  ) async {
    await launch(tester);
    await turnWheel(tester, 1);
    TextStyle style(String text) => tester.widget<Text>(find.text(text)).style!;
    final TextStyle title = style('Night Routes');
    await tester.pump(HoldHint.rest);
    final TextStyle hint = style(HoldHint.text);

    expect(hint.fontSize, title.fontSize);
    expect(hint.fontWeight!.value, lessThan(title.fontWeight!.value));
    expect(hint.color, isNot(title.color));
    double contrast(Color a, Color b) {
      final double one = a.computeLuminance() + 0.05;
      final double two = b.computeLuminance() + 0.05;
      return one > two ? one / two : two / one;
    }

    for (final Color bar in RotorTheme.classic.titleBarGradient.colors) {
      expect(contrast(hint.color!, bar), greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('a screen reader reads the hint out', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await launch(tester);
    await turnWheel(tester, 1);
    await tester.pump(HoldHint.rest);

    expect(
      tester.getSemantics(find.text(HoldHint.text)),
      isSemantics(label: HoldHint.text, isLiveRegion: true),
    );
    semantics.dispose();
  });

  for (final Phone phone in <Phone>[narrowPhone, smallPhone, iPhone17Pro]) {
    for (final bool large in <bool>[false, true]) {
      testWidgets(
        'fits whole on a ${phone.name}${large ? ', Large Text' : ''}',
        (WidgetTester tester) async {
          store.values[BoolSetting.largeText.key] = large;
          await launch(tester, phone: phone);
          await turnWheel(tester, 1);
          await tester.pump(HoldHint.rest);

          final String hint = _hint(tester)!;
          final RenderBox text = tester.renderObject(find.text(hint));
          expect(
            text.getMaxIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(text.size.width + 0.5),
          );
        },
      );
    }
  }

  group('goldens', () {
    testWidgets(
      'the hint in a list on a small phone with Large Text',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        store.values[BoolSetting.largeText.key] = true;
        await launch(tester, phone: smallPhone, devicePixelRatio: 2);
        await turnWheel(tester, 1);
        await tester.pump(HoldHint.rest);
        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/hold_hint_list_small_375x667.png'),
        );
      },
    );

    testWidgets(
      'the hint on Now Playing on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        await launch(tester, devicePixelRatio: 2, list: false);
        await openNowPlaying(tester, _song);
        await tester.pump(HoldHint.rest);
        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile(
            'goldens/hold_hint_now_playing_iphone_17_pro_402x874.png',
          ),
        );
      },
    );
  });
}
