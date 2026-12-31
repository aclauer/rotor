import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/clock_screen.dart';
import 'package:rotor/src/screens/empty_screen.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/stats/stats_menu.dart';

import '../support/fake_haptics.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

/// The title of the screen on top.
String _title(WidgetTester tester) =>
    tester.widget<TitleBar>(find.byType(TitleBar)).title;

/// The highlighted row of the list on top.
int _selected(WidgetTester tester) =>
    tester.state<ListScreenState>(find.byType(ListScreen)).selectedIndex;

/// The rows of the list on top, as drawn.
List<ListRow> _rows(WidgetTester tester) =>
    tester.widgetList<ListRow>(find.byType(ListRow)).toList();

/// The visible items of a fixed list.
List<ListItem> _visible(ListSpec spec) =>
    spec.items!.where((ListItem item) => !item.hidden).toList();

/// The rows [spec] shows when logged in to an empty library.
List<ListItem> _children(ListSpec spec) => identical(spec, MenuTree.music)
    ? MenuTree.musicItems
    : identical(spec, StatsMenu.stats)
    ? StatsMenu.items
    : spec.items == null
    ? const <ListItem>[]
    : _visible(spec);

/// Records the `SystemNavigator` calls: `pop` closes the app, and
/// `setFrameworkHandlesBack` tells Android whether a back gesture (including
/// the predictive one) goes to the app or closes it.
List<MethodCall> _recordSystemNavigator(WidgetTester tester) {
  final List<MethodCall> calls = <MethodCall>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (MethodCall call) async {
      if (call.method.startsWith('SystemNavigator.')) {
        calls.add(call);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return calls;
}

/// The `SystemNavigator.pop` calls in [calls].
Iterable<MethodCall> _pops(List<MethodCall> calls) =>
    calls.where((MethodCall call) => call.method == 'SystemNavigator.pop');

/// Whether the framework last told Android it handles the back gesture.
bool? _frameworkHandlesBack(List<MethodCall> calls) =>
    calls
            .lastWhere(
              (MethodCall call) =>
                  call.method == 'SystemNavigator.setFrameworkHandlesBack',
            )
            .arguments
        as bool?;

/// Sends the Android back gesture, as the platform does.
Future<void> _systemBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

/// A list whose second row opens an empty screen.
const ListSpec _withEmpty = ListSpec(
  title: 'Rotor',
  items: <ListItem>[
    ListItem(title: 'Clock', opens: ClockSpec()),
    ListItem(
      title: 'Empty',
      opens: EmptySpec(title: 'Empty'),
    ),
  ],
);

void main() {
  late FakeHaptics haptics;

  Future<void> start(WidgetTester tester, {ScreenSpec? root}) async {
    usePhone(tester, iPhone17Pro);
    haptics = FakeHaptics();
    await tester.pumpWidget(
      RotorApp(
        haptics: haptics,
        spotify: fakeSpotify(),
        root: root ?? MenuTree.main,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('holding MENU goes straight to the main menu', (
    WidgetTester tester,
  ) async {
    await start(tester);
    // Music → Songs, two screens deep.
    await pressCenter(tester);
    await turnWheel(tester, 4);
    await pressCenter(tester);
    expect(_title(tester), 'Songs');
    final int ticks = haptics.ticks;

    await holdMenu(tester);

    expect(_title(tester), 'Rotor');
    expect(haptics.ticks, ticks + 1);

    // On the main menu, it does nothing.
    await holdMenu(tester);
    expect(_title(tester), 'Rotor');
    expect(haptics.ticks, ticks + 1);
  });

  testWidgets('a held MENU slides only the top screen away', (
    WidgetTester tester,
  ) async {
    await start(tester);
    // Music, then Albums.
    await pressCenter(tester);
    await turnWheel(tester, 3);
    await pressCenter(tester);
    expect(_title(tester), 'Albums');

    final TestGesture gesture = await tester.startGesture(
      wheelPoint(tester, -90),
    );
    await tester.pump(ClickWheel.defaultHoldDuration);
    // Partway through the slide.
    await tester.pump(ScreenRoute.duration ~/ 2);
    expect(
      tester
          .widgetList<ListScreen>(find.byType(ListScreen))
          .map((ListScreen screen) => screen.spec.title),
      <String>['Rotor', 'Albums'],
    );
    final double top = tester.getTopLeft(find.byType(ListScreen).last).dx;
    final double main = tester.getTopLeft(find.byType(ListScreen).first).dx;
    expect(top, greaterThan(main));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byType(ListScreen), findsOneWidget);
    expect(_title(tester), 'Rotor');
  });

  testWidgets('a held MENU answers whatever waits for a closed screen', (
    WidgetTester tester,
  ) async {
    final List<bool?> answers = <bool?>[];
    late final ListSpec deeper;
    deeper = ListSpec(
      title: 'Question',
      items: <ListItem>[
        ListItem(
          title: 'Ask',
          onSelect: (BuildContext context) => unawaited(
            Navigator.of(context)
                .push(ScreenRoute<bool>(deeper))
                .then(answers.add),
          ),
        ),
      ],
    );
    await start(tester, root: deeper);
    for (int i = 0; i < 3; i++) {
      await pressCenter(tester);
    }

    await holdMenu(tester);

    // Two in between and the top one, all without an answer.
    expect(answers, <bool?>[null, null, null]);
    expect(find.byType(ListScreen), findsOneWidget);
  });

  testWidgets('a screen reader has Main Menu only away from it', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await start(tester);
    bool offered() => tester
        .getSemantics(find.bySemanticsLabel('Menu'))
        .getSemanticsData()
        .hasAction(SemanticsAction.customAction);

    expect(offered(), isFalse);
    await pressCenter(tester);
    expect(offered(), isTrue);
    await pressMenu(tester);
    expect(offered(), isFalse);
    semantics.dispose();
  });

  testWidgets('a title with a colon opens, and MENU goes back', (
    WidgetTester tester,
  ) async {
    // Titles are free text and may not be valid URLs, which route names
    // must be.
    const String podcast = "Leicester City: When You're Smiling";
    usePhone(tester, iPhone17Pro);
    haptics = FakeHaptics();
    await tester.pumpWidget(
      RotorApp(
        haptics: haptics,
        spotify: fakeSpotify(),
        root: const ListSpec(
          title: 'Podcasts',
          items: <ListItem>[
            ListItem(
              title: podcast,
              opens: ListSpec(
                title: podcast,
                items: <ListItem>[ListItem(title: 'Episode 1')],
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    await pressCenter(tester);
    expect(tester.takeException(), isNull);
    expect(_title(tester), podcast);
    expect(_rows(tester).single.item.title, 'Episode 1');

    await pressMenu(tester);
    expect(_title(tester), 'Podcasts');
  });

  testWidgets('the main menu lists the menu tree', (WidgetTester tester) async {
    await start(tester);

    expect(_title(tester), 'Rotor');
    expect(_rows(tester).map((ListRow row) => row.item.title), <String>[
      'Music',
      'Podcasts',
      'Stats',
      'Extras',
      'Settings',
      'Shuffle Songs',
    ]);
    // Now Playing shows only while a track is loaded.
    expect(find.text('Now Playing'), findsNothing);
    // Everything opens a screen; only Shuffle Songs, which plays, has no
    // chevron.
    expect(_rows(tester).map((ListRow row) => row.item.showsChevron), <bool>[
      true,
      true,
      true,
      true,
      true,
      false,
    ]);
    expect(_selected(tester), 0);
    expect(_rows(tester).first.selected, isTrue);
  });

  testWidgets('each step moves the highlight one row with one tick', (
    WidgetTester tester,
  ) async {
    await start(tester);

    await turnWheel(tester, 1);
    expect(_selected(tester), 1);
    expect(haptics.ticks, 1);

    // Clockwise moves down.
    await turnWheel(tester, 3);
    expect(_selected(tester), 4);
    expect(haptics.ticks, 4);
    expect(_rows(tester)[4].selected, isTrue);
    expect(_rows(tester).where((ListRow row) => row.selected), hasLength(1));

    // Counter-clockwise moves up.
    await turnWheel(tester, -2);
    expect(_selected(tester), 2);
    expect(haptics.ticks, 6);
  });

  testWidgets('no tick past the top or the bottom of a list', (
    WidgetTester tester,
  ) async {
    await start(tester);

    await turnWheel(tester, -3);
    expect(_selected(tester), 0);
    expect(haptics.ticks, 0);

    // Six rows: five steps reach the last, and the rest do nothing.
    await turnWheel(tester, 9);
    expect(_selected(tester), 5);
    expect(haptics.ticks, 5);

    await turnWheel(tester, 2);
    expect(_selected(tester), 5);
    expect(haptics.ticks, 5);
  });

  testWidgets('every menu opens with the center button and MENU goes back', (
    WidgetTester tester,
  ) async {
    await start(tester);
    // Now Playing doesn't show: nothing is loaded. Shuffle Songs plays
    // instead of opening a screen (see test/library/shuffle_songs_test.dart).
    final List<ListItem> main = MenuTree.mainItems
        .where(
          (ListItem item) =>
              item.opens != null && item.opens is! NowPlayingSpec,
        )
        .toList();

    for (int i = 0; i < main.length; i++) {
      expect(_title(tester), 'Rotor');
      await turnWheel(tester, i - _selected(tester));
      expect(_selected(tester), i);

      await pressCenter(tester);
      expect(_title(tester), main[i].title);

      final ScreenSpec opened = main[i].opens!;
      if (opened is ListSpec) {
        final List<ListItem> children = _children(opened);
        expect(
          _rows(tester).map((ListRow row) => row.item.title),
          children.map((ListItem item) => item.title),
        );
        for (int j = 0; j < children.length; j++) {
          await turnWheel(tester, j - _selected(tester));
          if (children[j].toggles != null) {
            // A setting: the center button changes it instead (see
            // test/settings/settings_screen_test.dart).
            continue;
          }
          await pressCenter(tester);
          expect(_title(tester), children[j].title);
          if (children[j].opens is ClockSpec) {
            expect(find.byType(ClockScreen), findsOneWidget);
          }

          await pressMenu(tester);
          expect(_title(tester), opened.title);
          // Coming back keeps the highlight where it was.
          expect(_selected(tester), j);
        }
      } else {
        expect(find.byType(EmptyScreen), findsOneWidget);
      }

      await pressMenu(tester);
      expect(_title(tester), 'Rotor');
      expect(_selected(tester), i);
    }
  });

  test('the menus match the tree', () {
    expect(MenuTree.mainItems.map((ListItem item) => item.title), <String>[
      'Music',
      'Podcasts',
      'Stats',
      'Extras',
      'Settings',
      'Shuffle Songs',
      'Now Playing',
    ]);
    expect(MenuTree.musicItems.map((ListItem item) => item.title), <String>[
      'Playlists',
      'Album of the Day',
      'Artists',
      'Albums',
      'Songs',
      'Liked Songs',
      'Search',
    ]);
    expect(MenuTree.extras.items!.map((ListItem item) => item.title), <String>[
      'Clock',
      'Stopwatch',
    ]);
    expect(
      MenuTree.settings.items!.map((ListItem item) => item.title),
      containsAllInOrder(<String>['Haptics', 'Click Sound']),
    );
    expect(MenuTree.mainItems.last.opens, isA<NowPlayingSpec>());
  });

  testWidgets('an empty screen ignores steps and the center button', (
    WidgetTester tester,
  ) async {
    await start(tester, root: _withEmpty);
    await turnWheel(tester, 1);
    await pressCenter(tester);
    expect(_title(tester), 'Empty');
    final int ticks = haptics.ticks;

    await turnWheel(tester, 3);
    await pressCenter(tester);

    expect(_title(tester), 'Empty');
    expect(haptics.ticks, ticks);
  });

  testWidgets('steps go only to the screen on top', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await pressCenter(tester);
    expect(_title(tester), 'Music');

    await turnWheel(tester, 2);
    await pressMenu(tester);

    // The main menu didn't move while Music was on top.
    expect(_selected(tester), 0);
  });

  testWidgets('steps during a slide go to the screen coming in', (
    WidgetTester tester,
  ) async {
    await start(tester);
    await pressCenter(tester);
    await turnWheel(tester, 1);
    expect(_title(tester), 'Music');
    expect(haptics.ticks, 1);

    // 80 ms into going back, both lists are on screen; a step moves the
    // main menu underneath, not Music sliding out.
    await tester.tapAt(wheelPoint(tester, -90));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(ListScreen), findsNWidgets(2));
    await turnWheel(tester, 5, settle: false);
    expect(haptics.ticks, 6);
    await tester.pumpAndSettle();
    expect(_title(tester), 'Rotor');
    expect(_selected(tester), 5);
  });

  testWidgets('steps while an empty screen slides in go to it', (
    WidgetTester tester,
  ) async {
    await start(tester, root: _withEmpty);
    await turnWheel(tester, 1);
    expect(haptics.ticks, 1);

    // 80 ms into opening the empty screen, it gets the steps: nothing moves
    // and nothing ticks.
    await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byType(EmptyScreen), findsOneWidget);
    expect(find.byType(ListScreen), findsOneWidget);
    await turnWheel(tester, -1, settle: false);
    expect(haptics.ticks, 1);
    await tester.pumpAndSettle();
    expect(_title(tester), 'Empty');

    await pressMenu(tester);
    expect(_selected(tester), 1);
  });

  testWidgets('MENU does nothing on the main menu', (
    WidgetTester tester,
  ) async {
    final List<MethodCall> calls = _recordSystemNavigator(tester);
    await start(tester);
    await turnWheel(tester, 2);

    await pressMenu(tester);

    expect(_title(tester), 'Rotor');
    expect(_selected(tester), 2);
    expect(_pops(calls), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the Android back gesture goes back like MENU',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (WidgetTester tester) async {
      final List<MethodCall> calls = _recordSystemNavigator(tester);
      // WidgetsApp tells Android who handles back only while resumed.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await start(tester);
      // The framework handles back even on the main menu, so the predictive
      // back gesture (Android 13+) doesn't close the app.
      expect(_frameworkHandlesBack(calls), isTrue);
      await pressCenter(tester);
      await turnWheel(tester, 2);
      await pressCenter(tester);
      expect(_title(tester), 'Artists');

      await _systemBack(tester);
      expect(_title(tester), 'Music');
      expect(_selected(tester), 2);

      await _systemBack(tester);
      expect(_title(tester), 'Rotor');

      // At the root, back doesn't close the app.
      await _systemBack(tester);
      expect(_title(tester), 'Rotor');
      expect(_pops(calls), isEmpty);
      expect(_frameworkHandlesBack(calls), isTrue);
    },
  );

  testWidgets('a screen reader adjusts the wheel to move the highlight', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await start(tester);
    final SemanticsFinder wheel = find.semantics.byLabel('Click wheel');
    SemanticsNode node() => wheel.evaluate().single;

    expect(node().value, 'Music');
    expect(node().increasedValue, 'Podcasts');

    tester.semantics.increase(wheel);
    await tester.pumpAndSettle();
    expect(_selected(tester), 1);
    expect(node().value, 'Podcasts');
    expect(node().decreasedValue, 'Music');

    tester.semantics.decrease(wheel);
    await tester.pumpAndSettle();
    expect(_selected(tester), 0);
    expect(haptics.ticks, 0);

    // The center button opens Music, and the wheel then reads its rows.
    tester.semantics.tap(find.semantics.byLabel('Select'));
    await tester.pumpAndSettle();
    expect(_title(tester), 'Music');
    expect(node().value, 'Playlists');

    tester.semantics.tap(find.semantics.byLabel('Menu'));
    await tester.pumpAndSettle();
    expect(_title(tester), 'Rotor');
    expect(node().value, 'Music');
    handle.dispose();
  });
}
