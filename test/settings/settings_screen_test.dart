import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

import '../support/fake_click_sound.dart';
import '../support/fake_haptics.dart';
import '../support/fake_settings_store.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/wheel.dart';

/// The title of the screen on top.
String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

/// The highlighted row of the list on top.
int _selected(WidgetTester tester) =>
    tester.state<ListScreenState>(find.byType(ListScreen)).selectedIndex;

/// The detail text drawn on the right of the row titled [title], or null.
/// A drawn check mark reads as [ListItem.checkMark].
String? _detail(WidgetTester tester, String title) {
  final Finder row = find.ancestor(
    of: find.text(title),
    matching: find.byType(ListRow),
  );
  if (find
      .descendant(of: row, matching: find.byKey(ListRow.checkMarkKey))
      .evaluate()
      .isNotEmpty) {
    return ListItem.checkMark;
  }
  final List<String> others = tester
      .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
      .map((Text text) => text.data!)
      .where((String text) => text != title)
      .toList();
  expect(others.length, lessThanOrEqualTo(1));
  return others.isEmpty ? null : others.single;
}

void main() {
  late FakeSettingsStore store;
  late FakeHaptics haptics;
  late FakeClickSound sound;

  setUp(() {
    store = FakeSettingsStore();
  });

  /// Launches the app on [store], as the phone does.
  Future<void> launch(
    WidgetTester tester, {
    Phone phone = iPhone17Pro,
    double devicePixelRatio = 3,
    bool settle = true,
  }) async {
    usePhone(tester, phone, devicePixelRatio: devicePixelRatio);
    haptics = FakeHaptics();
    sound = FakeClickSound();
    await tester.pumpWidget(
      RotorApp(
        haptics: haptics,
        clickSound: sound,
        settings: RotorSettings(store),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    }
  }

  /// Opens Settings from the main menu.
  Future<void> openSettings(WidgetTester tester) async {
    final int index = MenuTree.mainItems.indexWhere(
      (ListItem item) => item.title == 'Settings',
    );
    await turnWheel(tester, index - _selected(tester));
    await pressCenter(tester);
    expect(_title(tester), 'Settings');
  }

  /// Highlights the row titled [title] on the screen on top.
  Future<void> highlight(WidgetTester tester, String title) async {
    final int index = MenuTree.settings.items!
        .where((ListItem item) => !item.hidden)
        .toList()
        .indexWhere((ListItem item) => item.title == title);
    await turnWheel(tester, index - _selected(tester));
    expect(_selected(tester), index);
  }

  testWidgets('Settings lists Haptics, Click Sound and Background Updates, '
      'all On', (WidgetTester tester) async {
    await launch(tester);
    await openSettings(tester);

    expect(_detail(tester, 'Haptics'), 'On');
    expect(_detail(tester, 'Click Sound'), 'On');
    expect(_detail(tester, 'Background Updates'), 'On');
    // Toggles open nothing, so they have no chevron.
    for (final ListRow row in tester.widgetList<ListRow>(
      find.byType(ListRow),
    )) {
      if (row.item.toggles != null) {
        expect(row.item.showsChevron, isFalse);
      }
    }
  });

  testWidgets('the center button toggles Click Sound with one tick', (
    WidgetTester tester,
  ) async {
    await launch(tester);
    await openSettings(tester);
    await highlight(tester, 'Click Sound');
    final int ticks = haptics.ticks;
    final int plays = sound.plays;

    await pressCenter(tester);

    expect(_title(tester), 'Settings');
    expect(_detail(tester, 'Click Sound'), 'Off');
    expect(_detail(tester, 'Haptics'), 'On');
    expect(store.values['click_sound'], isFalse);
    // One tick, which follows the new value: haptics, but no click.
    expect(haptics.ticks, ticks + 1);
    expect(sound.plays, plays);

    await pressCenter(tester);

    expect(_detail(tester, 'Click Sound'), 'On');
    expect(store.values['click_sound'], isTrue);
    // Turning the sound on plays it.
    expect(haptics.ticks, ticks + 2);
    expect(sound.plays, plays + 1);
  });

  testWidgets('the center button toggles Haptics with one tick', (
    WidgetTester tester,
  ) async {
    await launch(tester);
    await openSettings(tester);
    await highlight(tester, 'Haptics');
    final int ticks = haptics.ticks;
    final int plays = sound.plays;

    await pressCenter(tester);

    expect(_detail(tester, 'Haptics'), 'Off');
    expect(store.values['haptics'], isFalse);
    expect(haptics.ticks, ticks);
    expect(sound.plays, plays + 1);

    await pressCenter(tester);

    expect(_detail(tester, 'Haptics'), 'On');
    expect(haptics.ticks, ticks + 1);
    expect(sound.plays, plays + 2);
  });

  testWidgets('settings persist after a relaunch', (WidgetTester tester) async {
    await launch(tester);
    await openSettings(tester);
    await highlight(tester, 'Haptics');
    await pressCenter(tester);
    await highlight(tester, 'Click Sound');
    await pressCenter(tester);

    // A new app on the same store, as after a relaunch.
    await tester.pumpWidget(const SizedBox());
    await launch(tester);
    await openSettings(tester);

    expect(_detail(tester, 'Haptics'), 'Off');
    expect(_detail(tester, 'Click Sound'), 'Off');

    // Turning the wheel now plays nothing.
    await pressMenu(tester);
    await turnWheel(tester, 1);
    expect(haptics.ticks, 0);
    expect(sound.plays, 0);
  });

  group('Large Text', () {
    /// The height of the highlighted row on the screen on top.
    double rowHeight(WidgetTester tester) => tester
        .getSize(
          find.byWidgetPredicate((Widget w) => w is ListRow && w.selected),
        )
        .height;

    testWidgets('is Off at first, with the Classic sizes', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await openSettings(tester);

      expect(_detail(tester, 'Large Text'), 'Off');
      expect(rowHeight(tester), RotorTheme.classic.listRowHeight);
    });

    testWidgets('the center button turns it on at once, with one tick', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await openSettings(tester);
      await highlight(tester, 'Large Text');
      final int ticks = haptics.ticks;

      await pressCenter(tester);

      expect(_title(tester), 'Settings');
      expect(_detail(tester, 'Large Text'), 'On');
      expect(store.values['large_text'], isTrue);
      expect(haptics.ticks, ticks + 1);
      // The screen on top grows at once, and the highlight stays.
      final RotorTheme large = RotorTheme.classic.largeText();
      expect(rowHeight(tester), large.listRowHeight);
      expect(
        tester.getSize(find.byType(TitleBar)).height,
        large.titleBarHeight,
      );
      expect(_selected(tester), 3);

      await pressCenter(tester);

      expect(_detail(tester, 'Large Text'), 'Off');
      expect(store.values['large_text'], isFalse);
      expect(rowHeight(tester), RotorTheme.classic.listRowHeight);
    });

    testWidgets('persists after a relaunch', (WidgetTester tester) async {
      await launch(tester);
      await openSettings(tester);
      await highlight(tester, 'Large Text');
      await pressCenter(tester);

      // A new app on the same store, as after a relaunch.
      await tester.pumpWidget(const SizedBox());
      await launch(tester, settle: false);

      // The main menu is large from the very first frame, not a frame later.
      final RotorTheme large = RotorTheme.classic.largeText();
      expect(rowHeight(tester), large.listRowHeight);
      expect(
        tester.getSize(find.byType(TitleBar)).height,
        large.titleBarHeight,
      );
      await tester.pumpAndSettle();
      await openSettings(tester);
      expect(_detail(tester, 'Large Text'), 'On');
    });
  });

  group('the click sound', () {
    testWidgets('plays exactly once per step that moves', (
      WidgetTester tester,
    ) async {
      await launch(tester);

      await turnWheel(tester, 1);
      expect(sound.plays, 1);
      await turnWheel(tester, 3);
      expect(sound.plays, 4);
      await turnWheel(tester, -2);
      expect(sound.plays, 6);
      // The haptic tick plays at the same moments.
      expect(haptics.ticks, 6);
    });

    testWidgets('never plays for a step that is refused', (
      WidgetTester tester,
    ) async {
      await launch(tester);

      // The highlight is on the first row: there's nothing above it.
      await turnWheel(tester, -3);
      expect(_selected(tester), 0);
      expect(sound.plays, 0);

      // Six visible rows, so five steps move and the rest are refused.
      await turnWheel(tester, 9);
      expect(sound.plays, 5);
      expect(haptics.ticks, 5);

      // Taps on the ring never click.
      await pressMenu(tester);
      expect(sound.plays, 5);
    });

    testWidgets('never plays while the setting is off', (
      WidgetTester tester,
    ) async {
      store.values['click_sound'] = false;
      await launch(tester);

      await turnWheel(tester, 3);

      expect(_selected(tester), 3);
      expect(sound.plays, 0);
      expect(haptics.ticks, 3);
    });

    testWidgets('stops and starts with the setting, between steps', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await openSettings(tester);
      await highlight(tester, 'Click Sound');
      final int before = sound.plays;

      await pressCenter(tester); // Off: no click.
      await turnWheel(tester, -1);
      expect(sound.plays, before);

      await highlight(tester, 'Click Sound');
      expect(sound.plays, before);
      await pressCenter(tester); // On: one click.
      await turnWheel(tester, -1);
      expect(sound.plays, before + 2);
    });
  });

  testWidgets('a screen reader hears the setting with the row', (
    WidgetTester tester,
  ) async {
    await launch(tester);
    await openSettings(tester);
    await highlight(tester, 'Haptics');

    expect(
      tester.widget<ClickWheel>(find.byType(ClickWheel)).semanticsValue,
      const WheelSemanticsValue(
        'Haptics, On',
        increased: 'Click Sound, On',
        decreased: 'About',
      ),
    );
  });

  /// Highlights the row titled [title] on the screen on top and presses
  /// the center button.
  Future<void> choose(WidgetTester tester, String title) async {
    final List<String> titles = tester
        .widgetList<ListRow>(find.byType(ListRow))
        .map((ListRow row) => row.item.title)
        .toList();
    await turnWheel(tester, titles.indexOf(title) - _selected(tester));
    await pressCenter(tester);
  }

  group('Sorting', () {
    /// Opens Settings → Sorting.
    Future<void> openSorting(WidgetTester tester) async {
      await openSettings(tester);
      await choose(tester, 'Sorting');
      expect(_title(tester), 'Sorting');
    }

    testWidgets('lists Songs, Albums and Podcasts with their orders', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await openSorting(tester);

      expect(
        tester
            .widgetList<ListRow>(find.byType(ListRow))
            .map((ListRow row) => row.item.title),
        <String>['Songs', 'Albums', 'Podcasts'],
      );
      expect(_detail(tester, 'Songs'), 'Title');
      expect(_detail(tester, 'Albums'), 'Date Added');
      expect(_detail(tester, 'Podcasts'), 'Date Added');
      for (final ListRow row in tester.widgetList<ListRow>(
        find.byType(ListRow),
      )) {
        expect(row.item.showsChevron, isTrue);
      }
    });

    testWidgets('each list offers its orders with the current one checked', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await openSorting(tester);

      await choose(tester, 'Songs');
      expect(_title(tester), 'Songs');
      expect(_detail(tester, 'Title'), ListItem.checkMark);
      expect(_detail(tester, 'Date Added'), isNull);
      expect(_detail(tester, 'Release Date'), isNull);
      expect(_detail(tester, 'Artist'), isNull);
      for (final ListRow row in tester.widgetList<ListRow>(
        find.byType(ListRow),
      )) {
        expect(row.item.showsChevron, isFalse);
      }

      await pressMenu(tester);
      await choose(tester, 'Podcasts');
      expect(
        tester
            .widgetList<ListRow>(find.byType(ListRow))
            .map((ListRow row) => row.item.title),
        <String>['Title', 'Date Added', 'Publisher'],
      );
      expect(_detail(tester, 'Date Added'), ListItem.checkMark);
    });

    testWidgets('a choice list opens on the current choice', (
      WidgetTester tester,
    ) async {
      store.strings['sort_songs'] = 'release_date';
      await launch(tester);
      await openSorting(tester);
      await choose(tester, 'Songs');

      expect(_title(tester), 'Songs');
      expect(_selected(tester), 2);
      expect(_detail(tester, 'Release Date'), ListItem.checkMark);

      // Pressing the center button at once keeps the order.
      await pressCenter(tester);
      expect(store.strings['sort_songs'], 'release_date');
      expect(_detail(tester, 'Release Date'), ListItem.checkMark);

      // Other lists still open on their first row.
      await pressMenu(tester);
      expect(_title(tester), 'Sorting');
      expect(_selected(tester), 0);
    });

    testWidgets('the check mark is drawn in the row text color', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await openSorting(tester);
      await choose(tester, 'Songs');

      // No font glyph: one drawn check, on the current choice.
      expect(find.text(ListItem.checkMark), findsNothing);
      expect(find.byKey(ListRow.checkMarkKey), findsOneWidget);
      CheckMarkPainter painter() =>
          tester.widget<CustomPaint>(find.byKey(ListRow.checkMarkKey)).painter!
              as CheckMarkPainter;
      // Highlighted, it takes the highlight's text color.
      expect(_selected(tester), 0);
      expect(painter().color, RotorTheme.classic.selectionForegroundColor);

      await turnWheel(tester, 1);
      expect(painter().color, RotorTheme.classic.listTextStyle.color);
      expect(painter().scale, 1);
    });

    testWidgets('the center button picks an order at once, with one tick', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await openSorting(tester);
      await choose(tester, 'Albums');
      await turnWheel(tester, 3 - _selected(tester));
      final int ticks = haptics.ticks;

      await pressCenter(tester);

      expect(_title(tester), 'Albums');
      expect(_detail(tester, 'Artist'), ListItem.checkMark);
      expect(_detail(tester, 'Date Added'), isNull);
      expect(haptics.ticks, ticks + 1);
      expect(store.strings['sort_albums'], 'artist');

      await pressMenu(tester);
      expect(_detail(tester, 'Albums'), 'Artist');
    });

    testWidgets('a screen reader hears which order is chosen', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await openSorting(tester);

      expect(
        tester.widget<ClickWheel>(find.byType(ClickWheel)).semanticsValue,
        const WheelSemanticsValue(
          'Songs, Title',
          increased: 'Albums, Date Added',
        ),
      );

      await choose(tester, 'Songs');

      expect(
        tester.widget<ClickWheel>(find.byType(ClickWheel)).semanticsValue,
        const WheelSemanticsValue('Title, Selected', increased: 'Date Added'),
      );
    });

    testWidgets('a screen reader hears the current order as checked', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      await launch(tester);
      await openSorting(tester);
      await choose(tester, 'Songs');

      Object node(String title) => tester.getSemantics(
        find
            .ancestor(of: find.text(title), matching: find.byType(ListRow))
            .first,
      );
      expect(
        node('Title'),
        isSemantics(hasCheckedState: true, isChecked: true),
      );
      expect(node('Artist'), isSemantics(hasCheckedState: false));
      semantics.dispose();
    });

    testWidgets('with Large Text, the check grows and fits its box', (
      WidgetTester tester,
    ) async {
      store.values['large_text'] = true;
      await launch(tester);
      await openSorting(tester);
      await choose(tester, 'Songs');

      final Finder check = find.byKey(ListRow.checkMarkKey);
      final CheckMarkPainter painter =
          tester.widget<CustomPaint>(check).painter! as CheckMarkPainter;
      final RotorTheme large = RotorTheme.classic.largeText();
      expect(
        painter.scale,
        large.listRowHeight / RotorTheme.classic.listRowHeight,
      );
      final Size box = tester.getSize(check);
      expect(box.width, ListRow.chevronWidth * painter.scale);
      // The stroke, half its width either side of the path, stays inside.
      final Rect drawn = CheckMarkPainter.pathFor(
        box,
        painter.scale,
      ).getBounds().inflate(painter.strokeWidth / 2);
      expect((Offset.zero & box).intersect(drawn), drawn);
      // And it ends clear of the row's right edge, like the chevron.
      final Rect row = tester.getRect(
        find
            .ancestor(of: find.text('Title'), matching: find.byType(ListRow))
            .first,
      );
      expect(tester.getRect(check).right, lessThanOrEqualTo(row.right));
    });

    testWidgets('orders persist after a relaunch', (WidgetTester tester) async {
      await launch(tester);
      await openSorting(tester);
      await choose(tester, 'Songs');
      await choose(tester, 'Release Date');

      await tester.pumpWidget(const SizedBox());
      await launch(tester);
      await openSorting(tester);

      expect(_detail(tester, 'Songs'), 'Release Date');
      await choose(tester, 'Songs');
      expect(_detail(tester, 'Release Date'), ListItem.checkMark);
      expect(_detail(tester, 'Title'), isNull);
    });
  });

  group('Podcast speed', () {
    /// Opens Settings → Podcasts → Speed.
    Future<void> openSpeed(WidgetTester tester) async {
      await openSettings(tester);
      await choose(tester, 'Podcasts');
      expect(_title(tester), 'Podcasts');
      await choose(tester, 'Speed');
      expect(_title(tester), 'Speed');
    }

    testWidgets('Settings → Podcasts shows Speed with the current speed', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await openSettings(tester);
      expect(_detail(tester, 'Podcasts'), isNull);
      await choose(tester, 'Podcasts');

      expect(
        tester
            .widgetList<ListRow>(find.byType(ListRow))
            .map((ListRow row) => row.item.title),
        <String>['Speed'],
      );
      expect(_detail(tester, 'Speed'), "Spotify's Setting");
      expect(
        tester.widget<ListRow>(find.byType(ListRow)).item.showsChevron,
        isTrue,
      );
    });

    for (final Phone phone in <Phone>[narrowPhone, smallPhone, iPhone17Pro]) {
      for (final bool largeText in <bool>[false, true]) {
        testWidgets('${phone.name}${largeText ? ' with Large Text' : ''}: '
            'every speed shows whole in its row and in the choices', (
          WidgetTester tester,
        ) async {
          void expectWhole() {
            for (final RenderParagraph text
                in tester.renderObjectList<RenderParagraph>(
                  find.descendant(
                    of: find.byType(ListRow),
                    matching: find.byType(RichText),
                  ),
                )) {
              expect(
                text.didExceedMaxLines,
                isFalse,
                reason: text.text.toPlainText(),
              );
            }
          }

          usePhone(tester, phone);
          final RotorSettings settings = RotorSettings(store)
            ..set(BoolSetting.largeText, largeText);
          await tester.pumpWidget(
            RotorApp(
              root: MenuTree.podcastSettings,
              haptics: FakeHaptics(),
              settings: settings,
            ),
          );
          for (final PodcastSpeed speed in PodcastSpeed.values) {
            settings.setPodcastSpeed(speed);
            await tester.pumpAndSettle();
            expectWhole();
          }

          settings.setPodcastSpeed(PodcastSpeed.spotify);
          await tester.pumpAndSettle();
          // Screen readers hear the full name whichever shows.
          expect(find.bySemanticsLabel(RegExp("Spotify's Setting")), findsOne);
          await pressCenter(tester);
          expect(find.text("Spotify's Setting"), findsOneWidget);
          expectWhole();
        });
      }
    }

    testWidgets('lists the speeds with Spotify checked and highlighted', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await openSpeed(tester);

      expect(
        tester
            .widgetList<ListRow>(find.byType(ListRow))
            .map((ListRow row) => row.item.title),
        <String>[
          "Spotify's Setting",
          '0.5×',
          '0.8×',
          '1×',
          '1.2×',
          '1.5×',
          '2×',
        ],
      );
      expect(_detail(tester, "Spotify's Setting"), ListItem.checkMark);
      expect(_detail(tester, '1×'), isNull);
      expect(_detail(tester, '2×'), isNull);
      expect(_selected(tester), 0);
      for (final ListRow row in tester.widgetList<ListRow>(
        find.byType(ListRow),
      )) {
        expect(row.item.showsChevron, isFalse);
      }
    });

    testWidgets('the center button picks a speed at once, with one tick', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await openSpeed(tester);
      await turnWheel(tester, 5 - _selected(tester));
      final int ticks = haptics.ticks;

      await pressCenter(tester);

      expect(_title(tester), 'Speed');
      expect(_detail(tester, '1.5×'), ListItem.checkMark);
      expect(_detail(tester, "Spotify's Setting"), isNull);
      expect(haptics.ticks, ticks + 1);
      expect(store.strings['podcast_speed'], '1.5');

      await pressMenu(tester);
      expect(_detail(tester, 'Speed'), '1.5×');

      // Spotify again leaves the speed to Spotify.
      await choose(tester, 'Speed');
      await choose(tester, "Spotify's Setting");
      expect(_detail(tester, "Spotify's Setting"), ListItem.checkMark);
      expect(store.strings['podcast_speed'], 'spotify');
    });

    testWidgets('the speed persists and the list opens on it', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await openSpeed(tester);
      await choose(tester, '2×');

      await tester.pumpWidget(const SizedBox());
      await launch(tester);
      await openSettings(tester);
      await choose(tester, 'Podcasts');
      expect(_detail(tester, 'Speed'), '2×');
      await choose(tester, 'Speed');

      expect(_selected(tester), 6);
      expect(_detail(tester, '2×'), ListItem.checkMark);
      expect(_detail(tester, "Spotify's Setting"), isNull);
    });

    testWidgets('a screen reader hears which speed is chosen', (
      WidgetTester tester,
    ) async {
      await launch(tester);
      await openSpeed(tester);

      expect(
        tester.widget<ClickWheel>(find.byType(ClickWheel)).semanticsValue,
        const WheelSemanticsValue(
          "Spotify's Setting, Selected",
          increased: '0.5×',
        ),
      );
    });
  });

  group('golden', () {
    useThresholdGoldenComparator();

    testWidgets(
      'Classic Settings menu on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      // With every row.
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (WidgetTester tester) async {
        store.values['click_sound'] = false;
        await launch(tester, devicePixelRatio: 2);
        await openSettings(tester);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/settings_iphone_17_pro_402x874.png'),
        );
      },
    );

    testWidgets(
      'Classic Settings menu with Large Text on a narrow phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        store.values['large_text'] = true;
        await launch(tester, phone: narrowPhone, devicePixelRatio: 2);
        await openSettings(tester);
        await highlight(tester, 'Large Text');

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/settings_large_text_narrow_320x568.png'),
        );
      },
    );

    testWidgets(
      'Classic Sorting choices for Songs on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        store.strings['sort_songs'] = 'artist';
        await launch(tester, devicePixelRatio: 2);
        await openSettings(tester);
        await highlight(tester, 'Sorting');
        await pressCenter(tester);
        await pressCenter(tester);
        expect(_title(tester), 'Songs');

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/sort_songs_iphone_17_pro_402x874.png'),
        );
      },
    );
  });
}
