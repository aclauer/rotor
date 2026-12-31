import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/wheel_acceleration.dart';
import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/settings/settings_store.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

import '../support/fake_haptics.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
import '../support/spotify.dart';
import '../support/wheel.dart';

/// A list of [count] songs, each with a length; every third opens a screen.
ListSpec songs(int count) => ListSpec(
  title: 'Songs',
  items: <ListItem>[
    for (int i = 1; i <= count; i++)
      ListItem(
        title: 'Song $i',
        detail: '${i % 5 + 2}:${(i * 7 % 60).toString().padLeft(2, '0')}',
        opens: i % 3 == 0 ? EmptySpec(title: 'Song $i') : null,
      ),
  ],
);

/// A source whose rows the test sets, recording what the screen requests.
class FakeListSource implements ListSource {
  final ValueNotifier<ListRows> _rows = ValueNotifier<ListRows>(
    ListRows.loading,
  );
  final List<int> requests = <int>[];
  bool disposed = false;

  set rows(ListRows rows) => _rows.value = rows;

  @override
  ListRows get value => _rows.value;

  @override
  void request(int count) => requests.add(count);

  @override
  void addListener(VoidCallback listener) => _rows.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _rows.removeListener(listener);

  @override
  void dispose() {
    disposed = true;
    _rows.dispose();
  }
}

/// A source that follows the [ListSource] contract and fails every load
/// after 10 ms, counting the loads it starts.
class FailingListSource implements ListSource {
  FailingListSource([List<ListItem> items = const <ListItem>[]])
    : _rows = ValueNotifier<ListRows>(ListRows(items: items, error: 'offline'));

  final ValueNotifier<ListRows> _rows;
  int loads = 0;
  Timer? _timer;

  @override
  ListRows get value => _rows.value;

  @override
  void request(int count) {
    final ListRows rows = _rows.value;
    if (rows.isLoading || count <= rows.items.length) {
      return;
    }
    loads++;
    _rows.value = ListRows(items: rows.items, isLoading: true);
    _timer = Timer(const Duration(milliseconds: 10), () {
      _rows.value = ListRows(items: rows.items, error: 'offline');
    });
  }

  @override
  void addListener(VoidCallback listener) => _rows.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _rows.removeListener(listener);

  @override
  void dispose() {
    _timer?.cancel();
    _rows.dispose();
  }
}

/// Lets a second pass, a frame at a time, with no input.
Future<void> _idleSecond(WidgetTester tester) async {
  for (int i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 17));
  }
}

/// Whether the status line is fully inside the rows' viewport.
bool _statusInView(WidgetTester tester) {
  final Finder status = find.byKey(ListScreen.statusKey);
  if (status.evaluate().isEmpty) {
    return false;
  }
  final Rect viewport = tester.getRect(find.byKey(ListScreen.rowsKey));
  final Rect line = tester.getRect(status);
  return line.top >= viewport.top - 0.001 &&
      line.bottom <= viewport.bottom + 0.001;
}

ListItem _item(String title) => ListItem(title: title);

int _selected(WidgetTester tester) =>
    tester.state<ListScreenState>(find.byType(ListScreen)).selectedIndex;

/// The rows' viewport and the highlighted row, in global coordinates.
(Rect, Rect) _viewportAndHighlight(WidgetTester tester) {
  final Rect viewport = tester.getRect(find.byKey(ListScreen.rowsKey));
  final Rect highlight = tester.getRect(
    find.byWidgetPredicate((Widget w) => w is ListRow && w.selected),
  );
  return (viewport, highlight);
}

/// A source that loads [items] in pages of [pageSize], each [delay] after
/// it's needed, as far as the screen asks, like the Spotify sources.
class PagedListSource implements ListSource {
  PagedListSource(
    this.items, {
    required this.delay,
    this.pageSize = 50,
    int initialPages = 1,
  }) : _rows = ValueNotifier<ListRows>(
         ListRows(items: items.take(initialPages * pageSize).toList()),
       );

  final List<ListItem> items;
  final Duration delay;
  final int pageSize;
  final List<int> requests = <int>[];
  final ValueNotifier<ListRows> _rows;
  int _wanted = 0;
  Timer? _timer;

  @override
  ListRows get value => _rows.value;

  @override
  void request(int count) {
    requests.add(count);
    if (count > _wanted) {
      _wanted = count;
    }
    _loadIfNeeded();
  }

  void _loadIfNeeded() {
    final int loaded = _rows.value.items.length;
    if (_timer != null || loaded >= _wanted || loaded >= items.length) {
      return;
    }
    // The timer is set first, since the screen can ask again from inside the
    // notification.
    _timer = Timer(delay, () {
      _timer = null;
      final int end = (loaded + pageSize).clamp(0, items.length);
      final bool more = end < _wanted && end < items.length;
      _rows.value = ListRows(items: items.sublist(0, end), isLoading: more);
      _loadIfNeeded();
    });
    if (!_rows.value.isLoading) {
      _rows.value = ListRows(items: _rows.value.items, isLoading: true);
    }
  }

  @override
  void addListener(VoidCallback listener) => _rows.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _rows.removeListener(listener);

  @override
  void dispose() {
    _timer?.cancel();
    _rows.dispose();
  }
}

/// Counts ticks and records the highlighted row at each one.
class _SelectionHaptics extends FakeHaptics {
  _SelectionHaptics(this.tester);

  final WidgetTester tester;
  final List<int> selections = <int>[];

  @override
  Future<void> tick() {
    selections.add(_selected(tester));
    return super.tick();
  }
}

final Matcher _strictlyIncreasing = predicate<List<int>>((List<int> rows) {
  for (int i = 1; i < rows.length; i++) {
    if (rows[i] <= rows[i - 1]) {
      return false;
    }
  }
  return true;
}, 'strictly increasing');

/// A bare list screen, without the device or a navigator.
Widget _bare(
  ListSpec spec, {
  Widget? artPanel,
  DeviceLayout layout = DeviceLayout.classic,
  RotorTheme theme = RotorTheme.classic,
  WheelRouter? router,
  WheelAccelerationConfig acceleration = const WheelAccelerationConfig(),
}) {
  final Widget screen = ListScreen(
    spec: spec,
    artPanel: artPanel,
    acceleration: acceleration,
  );
  return Directionality(
    textDirection: TextDirection.ltr,
    child: RotorThemeScope(
      theme: theme,
      child: DeviceLayoutScope(
        layout: layout,
        child: Center(
          child: SizedBox(
            width: 256,
            height: 196,
            child: router == null
                ? screen
                : WheelRouterScope(router: router, child: screen),
          ),
        ),
      ),
    ),
  );
}

/// The drawn text [text].
RenderParagraph _paragraph(WidgetTester tester, String text) =>
    tester.renderObject<RenderParagraph>(
      find.descendant(of: find.text(text), matching: find.byType(RichText)),
    );

/// Settings with Large Text on.
RotorSettings _largeText() =>
    RotorSettings(MemorySettingsStore(<String, bool>{'large_text': true}));

void main() {
  for (final Phone phone in <Phone>[...allSizes, iPhone14ProMax]) {
    for (final bool largeText in <bool>[false, true]) {
      testWidgets(
        '${phone.name}${largeText ? ' with Large Text' : ''}: the last row '
        'stays clear of the screen corners',
        (WidgetTester tester) async {
          usePhone(tester, phone);
          await tester.pumpWidget(
            RotorApp(
              root: songs(60),
              haptics: FakeHaptics(),
              settings: largeText ? _largeText() : null,
            ),
          );
          await tester.pumpAndSettle();
          final RotorTheme theme = largeText
              ? RotorTheme.classic.largeText()
              : RotorTheme.classic;
          final double rowHeight = theme.listRowHeight;
          // The space the rows can take: down to the bottom of the screen.
          final Rect area = tester.getRect(
            find
                .ancestor(
                  of: find.byKey(ListScreen.rowsKey),
                  matching: find.byType(Align),
                )
                .first,
          );

          // Scrolled to the end, the highlighted last row is the lowest.
          await turnWheel(tester, 62);
          final (Rect viewport, Rect last) = _viewportAndHighlight(tester);
          expect(_selected(tester), 59);
          expect(last.bottom, closeTo(viewport.bottom, 0.001));
          // Clear of the rounded corners...
          expect(
            last.bottom,
            lessThanOrEqualTo(area.bottom - theme.screenRadius + 0.001),
          );
          // ...with as many whole rows as fit above them.
          expect(
            viewport.height + rowHeight,
            greaterThan(area.height - theme.screenRadius),
          );
        },
      );
    }
  }

  for (final Phone phone in allSizes) {
    testWidgets('${phone.name}: a long list keeps the highlight in view', (
      WidgetTester tester,
    ) async {
      usePhone(tester, phone);
      final FakeHaptics haptics = FakeHaptics();
      await tester.pumpWidget(RotorApp(root: songs(60), haptics: haptics));
      final double rowHeight = RotorTheme.classic.listRowHeight;

      final (Rect viewport, _) = _viewportAndHighlight(tester);
      // Only whole rows are shown.
      final double rows = viewport.height / rowHeight;
      expect(rows, rows.roundToDouble());
      expect(rows, lessThan(60));

      for (final int steps in <int>[5, 20, 14, -10, -29]) {
        await turnWheel(tester, steps);
        final (Rect viewport, Rect highlight) = _viewportAndHighlight(tester);
        expect(
          viewport.expandToInclude(highlight),
          viewport,
          reason: 'row ${_selected(tester)}',
        );
      }
      // Down to row 39, then exactly back up to row 0.
      expect(_selected(tester), 0);
      expect(haptics.ticks, 39 + 39);

      // At the bottom, the last row sits at the bottom of the viewport.
      await turnWheel(tester, 62);
      final (Rect bottomViewport, Rect last) = _viewportAndHighlight(tester);
      expect(_selected(tester), 59);
      expect(last.bottom, closeTo(bottomViewport.bottom, 0.001));
      expect(haptics.ticks, 78 + 59);
    });
  }

  group('acceleration', () {
    testWidgets('a fast spin through a long list moves several rows per step', (
      WidgetTester tester,
    ) async {
      usePhone(tester, iPhone17Pro);
      final FakeHaptics haptics = FakeHaptics();
      await tester.pumpWidget(RotorApp(root: songs(300), haptics: haptics));

      // One turn at three turns per second.
      await spinWheel(tester, 24, stepsPerSecond: 72);
      expect(_selected(tester), greaterThan(24));
      // Still one tick per step.
      expect(haptics.ticks, 24);
      final (Rect viewport, Rect highlight) = _viewportAndHighlight(tester);
      expect(viewport.expandToInclude(highlight), viewport);
    });

    testWidgets('a slow turn moves one row per step', (
      WidgetTester tester,
    ) async {
      usePhone(tester, iPhone17Pro);
      final FakeHaptics haptics = FakeHaptics();
      await tester.pumpWidget(RotorApp(root: songs(300), haptics: haptics));

      // Two turns at one turn per second.
      await spinWheel(tester, 48, stepsPerSecond: 24);
      expect(_selected(tester), 48);
      expect(haptics.ticks, 48);
      await spinWheel(tester, -20, stepsPerSecond: 24);
      expect(_selected(tester), 28);
      expect(haptics.ticks, 68);
    });

    testWidgets('a fast spin stops on the last row with one tick', (
      WidgetTester tester,
    ) async {
      usePhone(tester, iPhone17Pro);
      final _SelectionHaptics haptics = _SelectionHaptics(tester);
      await tester.pumpWidget(RotorApp(root: songs(300), haptics: haptics));

      await spinWheel(tester, 120, stepsPerSecond: 72);
      expect(_selected(tester), 299);
      final (Rect viewport, Rect last) = _viewportAndHighlight(tester);
      expect(last.bottom, closeTo(viewport.bottom, 0.001));
      // Every tick moved the highlight down, the last one onto the last row;
      // the steps after it were silent.
      expect(haptics.ticks, 106);
      expect(haptics.selections, _strictlyIncreasing);
      expect(haptics.selections.where((int row) => row == 299), hasLength(1));

      await spinWheel(tester, 24, stepsPerSecond: 72);
      expect(haptics.ticks, 106);
      // Back up, slowly, one row per step.
      await spinWheel(tester, -3, stepsPerSecond: 24);
      expect(_selected(tester), 296);
    });

    testWidgets('a fast spin up stops on the first row with one tick', (
      WidgetTester tester,
    ) async {
      usePhone(tester, iPhone17Pro);
      final _SelectionHaptics haptics = _SelectionHaptics(tester);
      await tester.pumpWidget(RotorApp(root: songs(300), haptics: haptics));
      await spinWheel(tester, 40, stepsPerSecond: 20);
      expect(_selected(tester), 40);
      haptics.selections.clear();

      await spinWheel(tester, -48, stepsPerSecond: 72);
      expect(_selected(tester), 0);
      expect(haptics.selections, hasLength(19));
      expect(haptics.selections.reversed.toList(), _strictlyIncreasing);
      expect(haptics.selections.where((int row) => row == 0), hasLength(1));
      // The step onto the first row moved several rows at once.
      expect(haptics.selections[haptics.selections.length - 2], greaterThan(1));
    });

    testWidgets('only lists over 100 rows accelerate', (
      WidgetTester tester,
    ) async {
      usePhone(tester, iPhone17Pro);
      await tester.pumpWidget(
        RotorApp(root: songs(100), haptics: FakeHaptics()),
      );
      await spinWheel(tester, 48, stepsPerSecond: 72);
      expect(_selected(tester), 48);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        RotorApp(root: songs(101), haptics: FakeHaptics()),
      );
      await spinWheel(tester, 48, stepsPerSecond: 72);
      expect(_selected(tester), greaterThan(48));
    });

    testWidgets('only lists over two screenfuls accelerate', (
      WidgetTester tester,
    ) async {
      const WheelAccelerationConfig config = WheelAccelerationConfig(
        minRows: 0,
      );
      final WheelRouter router = WheelRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(_bare(songs(1), router: router));
      final int screen =
          (tester.getSize(find.byKey(ListScreen.rowsKey)).height /
                  RotorTheme.classic.listRowHeight)
              .round();

      Future<int> fastSteps(int rows) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          _bare(songs(rows), router: router, acceleration: config),
        );
        for (int i = 0; i < 2 * screen - 1; i++) {
          router.step(1);
          await tester.pump(const Duration(milliseconds: 10));
        }
        return _selected(tester);
      }

      expect(await fastSteps(2 * screen), 2 * screen - 1);
      expect(await fastSteps(2 * screen + 50), greaterThan(2 * screen - 1));
    });

    testWidgets('the main menu never accelerates', (WidgetTester tester) async {
      usePhone(tester, iPhone17Pro);
      final FakeHaptics haptics = FakeHaptics();
      await tester.pumpWidget(RotorApp(haptics: haptics));
      final int last =
          // Without a track, Now Playing doesn't show.
          MenuTree.mainItems
              .where((ListItem i) => !i.hidden && i.opens is! NowPlayingSpec)
              .length -
          1;

      await spinWheel(tester, 24, stepsPerSecond: 72);
      expect(_selected(tester), last);
      expect(haptics.ticks, last);
      await spinWheel(tester, -24, stepsPerSecond: 72);
      expect(_selected(tester), 0);
      expect(haptics.ticks, 2 * last);
    });

    testWidgets('screen reader adjustments move one row each', (
      WidgetTester tester,
    ) async {
      usePhone(tester, iPhone17Pro);
      final SemanticsHandle handle = tester.ensureSemantics();
      final FakeHaptics haptics = FakeHaptics();
      await tester.pumpWidget(RotorApp(root: songs(300), haptics: haptics));
      final SemanticsFinder wheel = find.semantics.byLabel('Click wheel');

      for (int i = 0; i < 30; i++) {
        tester.semantics.increase(wheel);
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(_selected(tester), 30);
      // A fast spin right after starts from one row per step.
      await spinWheel(tester, 6, stepsPerSecond: 72);
      expect(_selected(tester), 36);
      for (int i = 0; i < 10; i++) {
        tester.semantics.decrease(wheel);
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(_selected(tester), 26);
      expect(haptics.ticks, 6);
      handle.dispose();
    });

    testWidgets('a fast spin keeps going through a list loaded in pages', (
      WidgetTester tester,
    ) async {
      final WheelRouter router = WheelRouter();
      addTearDown(router.dispose);
      final List<ListItem> items = songs(300).items!;

      // 80 steps at 72 steps per second, returning the steps that moved.
      Future<int> spin(ListSpec spec, WheelAccelerationConfig config) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          _bare(spec, router: router, acceleration: config),
        );
        await tester.pumpAndSettle();
        int moved = 0;
        for (int i = 0; i < 80; i++) {
          if (router.step(1)) {
            moved++;
          }
          await tester.pump(const Duration(microseconds: 13889));
        }
        return moved;
      }

      // Three pages are in when the spin starts, so the list accelerates
      // from the start; the spin passes two more page boundaries.
      PagedListSource paged() => PagedListSource(
        items,
        initialPages: 3,
        delay: const Duration(milliseconds: 50),
      );
      ListSpec spec(PagedListSource source) =>
          ListSpec.source(title: 'Songs', source: (_) => source);

      expect(await spin(songs(300), const WheelAccelerationConfig()), 80);
      final int allLoaded = _selected(tester);
      expect(allLoaded, greaterThan(200));

      final PagedListSource source = paged();
      expect(await spin(spec(source), const WheelAccelerationConfig()), 80);
      expect(_selected(tester), allLoaded);
      // The screen asked further ahead as the rows per step grew.
      expect(source.requests.reduce(math.max), greaterThan(250));

      // Asking only a screenful ahead, the spin stops on the last loaded
      // row at each page boundary.
      expect(
        await spin(
          spec(paged()),
          const WheelAccelerationConfig(lookaheadSteps: 0),
        ),
        lessThan(80),
      );
      expect(_selected(tester), lessThan(allLoaded));
    });

    testWidgets('a list that becomes long mid-spin climbs a level at a time', (
      WidgetTester tester,
    ) async {
      final WheelRouter router = WheelRouter();
      addTearDown(router.dispose);
      final PagedListSource source = PagedListSource(<ListItem>[
        for (int i = 1; i <= 2000; i++) ListItem(title: 'Song $i'),
      ], delay: const Duration(milliseconds: 50));
      await tester.pumpWidget(
        _bare(
          ListSpec.source(title: 'Songs', source: (_) => source),
          router: router,
        ),
      );
      await tester.pumpAndSettle();
      expect(source.value.items, hasLength(50));

      // 72 steps per second, recording how far each step moved.
      final List<int> moves = <int>[];
      for (int i = 0; i < 60; i++) {
        final int before = _selected(tester);
        router.step(1);
        moves.add(_selected(tester) - before);
        await tester.pump(const Duration(microseconds: 13889));
      }
      // The list passed 100 loaded rows during the spin, loaded early
      // because the wheel was fast; only then did the rows per step climb,
      // one level at a time.
      final int first = moves.indexWhere((int m) => m > 1);
      expect(first, greaterThan(0));
      expect(moves.take(first), everyElement(1));
      expect(moves.sublist(first, first + 4), <int>[2, 3, 3, 3]);
      expect(source.requests.reduce(math.max), greaterThan(250));
    });
  });

  testWidgets('rows come from an async source', (WidgetTester tester) async {
    final FakeListSource source = FakeListSource();
    final WheelRouter router = WheelRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(
      _bare(
        ListSpec.source(title: 'Playlists', source: (_) => source),
        router: router,
      ),
    );

    // Loading: no rows, only the Loading… line in the first row's place,
    // and steps don't move or tick.
    expect(find.byType(ListRow), findsNothing);
    expect(find.text(ListScreen.loadingMessage), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(ListScreen.statusKey)).dy -
          tester.getTopLeft(find.byKey(ListScreen.rowsKey)).dy,
      lessThan(RotorTheme.classic.listRowHeight),
    );
    expect(router.step(1), isFalse);
    expect(source.requests, isNotEmpty);

    source.rows = ListRows(
      items: <ListItem>[_item('A'), _item('B')],
      isLoading: true,
    );
    await tester.pump();
    expect(find.text('A'), findsOneWidget);
    expect(router.step(1), isTrue);
    expect(router.step(1), isFalse);
    expect(_selected(tester), 1);
    // Each move asks for a screenful past the highlight.
    expect(source.requests.last, greaterThan(1));

    // More are loading: a line says so after the last row.
    expect(find.text(ListScreen.loadingMessage), findsOneWidget);

    // Rows that disappear keep the highlight in range.
    source.rows = ListRows(items: <ListItem>[_item('A')]);
    await tester.pump();
    expect(_selected(tester), 0);
    expect(find.byKey(ListScreen.statusKey), findsNothing);

    source.rows = const ListRows(error: 'offline');
    await tester.pump();
    expect(find.text(ListRows.defaultErrorMessage), findsOneWidget);
    expect(router.step(1), isFalse);

    await tester.pumpWidget(const SizedBox());
    expect(source.disposed, isTrue);
  });

  testWidgets('a turn at the last loaded row asks for more without a tick', (
    WidgetTester tester,
  ) async {
    final FakeListSource source = FakeListSource();
    final WheelRouter router = WheelRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(
      _bare(
        ListSpec.source(title: 'Songs', source: (_) => source),
        router: router,
      ),
    );
    source.rows = ListRows(
      items: <ListItem>[_item('A'), _item('B')],
      isLoading: true,
    );
    await tester.pump();
    expect(router.step(1), isTrue);
    source.requests.clear();

    // The highlight can't move past B yet, so the step is refused, but it
    // asks for more rows than are loaded.
    expect(router.step(1), isFalse);
    expect(_selected(tester), 1);
    expect(source.requests.single, greaterThan(2));

    // Once they arrive, the next turn moves on.
    source.rows = ListRows(
      items: <ListItem>[_item('A'), _item('B'), _item('C')],
    );
    await tester.pump();
    expect(router.step(1), isTrue);
    expect(_selected(tester), 2);

    // A complete list asks for nothing more at its end.
    source.requests.clear();
    expect(router.step(1), isFalse);
    expect(source.requests, isEmpty);
  });

  testWidgets('an error after some rows keeps them, and a turn retries', (
    WidgetTester tester,
  ) async {
    final FakeListSource source = FakeListSource();
    final WheelRouter router = WheelRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(
      _bare(
        ListSpec.source(title: 'Songs', source: (_) => source),
        router: router,
      ),
    );
    source.rows = ListRows(
      items: <ListItem>[_item('A'), _item('B')],
      error: 'timeout',
    );
    await tester.pump();

    expect(find.text('A'), findsOneWidget);
    expect(find.text('B'), findsOneWidget);
    final Rect lastRow = tester.getRect(find.byType(ListRow).last);
    final Rect status = tester.getRect(find.byKey(ListScreen.statusKey));
    expect(find.text(ListRows.defaultErrorMessage), findsOneWidget);
    expect(status.top, greaterThanOrEqualTo(lastRow.bottom));

    // The error line can't be highlighted; a turn past B retries.
    expect(router.step(1), isTrue);
    source.requests.clear();
    expect(router.step(1), isFalse);
    expect(_selected(tester), 1);
    expect(source.requests.single, greaterThan(2));
  });

  testWidgets('a source can set the error message', (
    WidgetTester tester,
  ) async {
    final FakeListSource source = FakeListSource();
    await tester.pumpWidget(
      _bare(ListSpec.source(title: 'Mix', source: (_) => source)),
    );

    source.rows = const ListRows(
      error: 'forbidden',
      errorMessage: "This playlist can't be opened",
    );
    await tester.pump();

    expect(find.text("This playlist can't be opened"), findsOneWidget);
    expect(find.text(ListRows.defaultErrorMessage), findsNothing);
  });

  group('the center button after an error', () {
    Future<(FailingListSource, WheelRouter)> pumpFailing(
      WidgetTester tester, {
      List<ListItem> items = const <ListItem>[],
    }) async {
      final FailingListSource source = FailingListSource(items);
      final WheelRouter router = WheelRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(
        _bare(
          ListSpec.source(title: 'Offline', source: (_) => source),
          router: router,
        ),
      );
      return (source, router);
    }

    testWidgets('tries again on every press, and the screen says so', (
      WidgetTester tester,
    ) async {
      final (FailingListSource source, WheelRouter router) = await pumpFailing(
        tester,
      );
      expect(find.text(ListScreen.retryHint), findsOneWidget);
      expect(
        router.semanticsValue?.value,
        '${ListRows.defaultErrorMessage}. ${ListScreen.retryHint}',
      );

      for (int press = 1; press <= 2; press++) {
        router.select();
        await tester.pump();
        expect(source.loads, press);
        expect(find.text(ListScreen.loadingMessage), findsOneWidget);
        expect(find.text(ListScreen.retryHint), findsNothing);
        // Another press while it loads asks for nothing more.
        router.select();
        expect(source.loads, press);

        await _idleSecond(tester);
        expect(find.text(ListScreen.retryHint), findsOneWidget);
      }
    });

    testWidgets('selects the row on a list that has rows', (
      WidgetTester tester,
    ) async {
      int selects = 0;
      final (FailingListSource source, WheelRouter router) = await pumpFailing(
        tester,
        items: <ListItem>[ListItem(title: 'A', onSelect: (_) => selects++)],
      );
      expect(find.text(ListScreen.retryHint), findsNothing);

      router.select();

      expect(selects, 1);
      expect(source.loads, 0);
    });

    test('is offered by the kind of error', () {
      for (final Object error in <Object>[
        const SpotifyApiUnreachable('offline'),
        const SpotifyApiFailed(500),
        const SpotifyUnexpectedResponse(),
        const SpotifyAuthFailed('offline'),
      ]) {
        expect(ListRows(error: error).canRetry, isTrue, reason: '$error');
      }
      for (final Object error in <Object>[
        const SpotifyQuotaExceeded(),
        const SpotifyRateLimited(),
        const SpotifyApiUnauthorized(),
        const SpotifyApiForbidden(),
        const SpotifyPremiumRequired(),
        const SpotifyPermissionMissing(),
        const SpotifyPlaylistNotReadable(),
        const SpotifyApiNotFound(),
        const SpotifySessionExpired(),
        const SpotifyNotLoggedIn(),
        StateError('not set up'),
      ]) {
        expect(ListRows(error: error).canRetry, isFalse, reason: '$error');
      }
      expect(const ListRows().canRetry, isFalse);
    });

    for (final Exception error in <Exception>[
      const SpotifyQuotaExceeded(),
      const SpotifyApiUnauthorized(),
    ]) {
      testWidgets('does nothing after ${error.runtimeType}', (
        WidgetTester tester,
      ) async {
        final FakeListSource source = FakeListSource();
        final WheelRouter router = WheelRouter();
        addTearDown(router.dispose);
        await tester.pumpWidget(
          _bare(
            ListSpec.source(title: 'Mix', source: (_) => source),
            router: router,
          ),
        );
        source.rows = ListRows(error: error);
        await tester.pump();
        source.requests.clear();

        expect(find.byKey(ListScreen.statusKey), findsOneWidget);
        expect(find.text(ListScreen.retryHint), findsNothing);
        router.select();
        expect(source.requests, isEmpty);
      });
    }

    testWidgets('is offered after a rate limit once the wait is over', (
      WidgetTester tester,
    ) async {
      final FakeListSource source = FakeListSource();
      final WheelRouter router = WheelRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(
        _bare(
          ListSpec.source(title: 'Busy', source: (_) => source),
          router: router,
        ),
      );
      const SpotifyRateLimited error = SpotifyRateLimited(
        retryAfter: Duration(seconds: 30),
      );
      source.rows = const ListRows(error: error);
      await tester.pump();
      source.requests.clear();

      await tester.pump(const Duration(seconds: 29));
      expect(find.text(ListScreen.retryHint), findsNothing);
      router.select();
      expect(source.requests, isEmpty);

      await tester.pump(const Duration(seconds: 1));
      expect(find.text(ListScreen.retryHint), findsOneWidget);
      router.select();
      expect(source.requests, hasLength(1));

      // It fails the same way again: a new wait.
      source.rows = ListRows.loading;
      await tester.pump();
      source.rows = const ListRows(error: error);
      await tester.pump();
      expect(find.text(ListScreen.retryHint), findsNothing);
    });

    testWidgets('shows Loading… briefly when the source ignores it', (
      WidgetTester tester,
    ) async {
      final FakeListSource source = FakeListSource();
      final WheelRouter router = WheelRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(
        _bare(
          ListSpec.source(title: 'Offline', source: (_) => source),
          router: router,
        ),
      );
      source.rows = const ListRows(error: 'offline');
      await tester.pump();
      source.requests.clear();

      router
        ..select()
        ..select();
      await tester.pump();
      expect(source.requests, hasLength(1));
      expect(find.text(ListScreen.loadingMessage), findsOneWidget);
      expect(find.text(ListScreen.retryHint), findsNothing);

      await tester.pump(RetryOffer.briefly);
      expect(find.text(ListScreen.loadingMessage), findsNothing);
      expect(find.text(ListScreen.retryHint), findsOneWidget);
    });

    testWidgets('its hint fits with Large Text and a long message', (
      WidgetTester tester,
    ) async {
      final FakeListSource source = FakeListSource();
      await tester.pumpWidget(
        _bare(
          ListSpec.source(title: 'Offline', source: (_) => source),
          theme: RotorTheme.classic.largeText(),
        ),
      );
      source.rows = const ListRows(
        error: 'offline',
        errorMessage:
            'Spotify refused the request (HTTP 403). The account may not be '
            'allowed to use this app.',
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.byKey(ListScreen.retryHintKey)).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(ListScreen)).bottom),
      );
    });
  });

  for (final int loaded in <int>[0, 3]) {
    testWidgets(
      'a failing source with $loaded rows is retried only by a turn',
      (WidgetTester tester) async {
        final FailingListSource source = FailingListSource(<ListItem>[
          for (int i = 0; i < loaded; i++) _item('Row $i'),
        ]);
        final WheelRouter router = WheelRouter();
        addTearDown(router.dispose);
        await tester.pumpWidget(
          _bare(
            ListSpec.source(title: 'Offline', source: (_) => source),
            router: router,
          ),
        );

        // It starts failed: nothing asks it to load while the screen is idle.
        await _idleSecond(tester);
        expect(source.loads, 0);

        // Moving the highlight doesn't retry either.
        for (int i = 0; i < loaded - 1; i++) {
          expect(router.step(1), isTrue);
        }
        expect(router.step(-1), loaded > 1);
        await _idleSecond(tester);
        expect(source.loads, 0);

        // A full turn past the end retries once, with no tick.
        for (int i = 0; i < loaded; i++) {
          router.step(1);
        }
        for (int i = 0; i < 24; i++) {
          expect(router.step(1), isFalse);
        }
        expect(source.loads, 1);
        await _idleSecond(tester);
        expect(source.loads, 1);

        // That retry failed again: the next turn may retry once more.
        for (int i = 0; i < 24; i++) {
          router.step(1);
        }
        await _idleSecond(tester);
        expect(source.loads, 2);
      },
    );
  }

  for (final (String name, ListRows Function(List<ListItem>) end)
      in <(String, ListRows Function(List<ListItem>))>[
        (
          'an error',
          (List<ListItem> items) => ListRows(items: items, error: 'offline'),
        ),
        (
          'loading',
          (List<ListItem> items) => ListRows(items: items, isLoading: true),
        ),
      ]) {
    testWidgets('a long list ending in $name shows its status line', (
      WidgetTester tester,
    ) async {
      final FakeListSource source = FakeListSource();
      final WheelRouter router = WheelRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(
        _bare(
          ListSpec.source(title: 'Songs', source: (_) => source),
          router: router,
        ),
      );
      final List<ListItem> items = <ListItem>[
        for (int i = 0; i < 30; i++) _item('Song $i'),
      ];

      // Reaching the last row brings the status line into view with it.
      source.rows = end(items);
      await tester.pump();
      for (int i = 0; i < 29; i++) {
        expect(router.step(1), isTrue);
      }
      await tester.pump();
      expect(_selected(tester), 29);
      expect(_statusInView(tester), isTrue);

      // A status line that appears while the last row is highlighted
      // scrolls into view too.
      source.rows = ListRows(items: items);
      await tester.pump();
      expect(find.byKey(ListScreen.statusKey), findsNothing);
      source.rows = end(items);
      await tester.pump();
      await tester.pump();
      expect(_statusInView(tester), isTrue);
      final (Rect viewport, Rect highlight) = _viewportAndHighlight(tester);
      expect(viewport.expandToInclude(highlight), viewport);
    });
  }

  testWidgets('a new spec starts the screen over with a new source', (
    WidgetTester tester,
  ) async {
    final FakeListSource first = FakeListSource();
    final WheelRouter router = WheelRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(
      _bare(
        ListSpec.source(title: 'Old', source: (_) => first),
        router: router,
      ),
    );
    first.rows = ListRows(items: <ListItem>[_item('A'), _item('B')]);
    await tester.pump();
    expect(router.step(1), isTrue);

    // As after a hot reload that edited the menu.
    await tester.pumpWidget(_bare(songs(3), router: router));

    expect(tester.takeException(), isNull);
    expect(first.disposed, isTrue);
    expect(find.text('Song 1'), findsOneWidget);
    expect(find.text('A'), findsNothing);
    expect(_selected(tester), 0);
    expect(router.step(1), isTrue);
  });

  test('an error stops loading', () {
    expect(
      () => ListRows(isLoading: true, error: Object()),
      throwsAssertionError,
    );
    expect(() => ListRows(errorMessage: 'x'), throwsAssertionError);
  });

  for (final (String name, List<ListItem> items) in <(String, List<ListItem>)>[
    ('no items', <ListItem>[]),
    (
      'only hidden items',
      <ListItem>[const ListItem(title: 'Now Playing', hidden: true)],
    ),
  ]) {
    testWidgets('a fixed list with $name does nothing', (
      WidgetTester tester,
    ) async {
      final WheelRouter router = WheelRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(
        _bare(
          ListSpec(title: 'Empty', items: items),
          router: router,
        ),
      );

      expect(find.byType(ListRow), findsNothing);
      expect(find.byKey(ListScreen.statusKey), findsNothing);
      expect(router.step(1), isFalse);
      expect(router.step(-1), isFalse);
      router.select();
      await tester.pump();
      expect(router.semanticsValue, isNull);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the art panel shows only when the layout allows it', (
    WidgetTester tester,
  ) async {
    const Widget art = ColoredBox(color: Color(0xFFD9547A));
    // One spec, since a list screen shows the same spec for its life.
    final ListSpec spec = songs(3);

    await tester.pumpWidget(_bare(spec, artPanel: art));
    final Rect panel = tester.getRect(find.byKey(ListScreen.artPanelKey));
    expect(panel.width, closeTo(256 * ListScreen.artPanelFraction, 0.001));
    expect(
      panel.right,
      closeTo(tester.getRect(find.byType(ListScreen)).right, 0.001),
    );
    // The highlight fills only the rows' part of the width.
    final Rect row = tester.getRect(find.byType(ListRow).first);
    expect(row.right, closeTo(panel.left, 0.001));

    await tester.pumpWidget(
      _bare(
        spec,
        artPanel: art,
        layout: DeviceLayout.classic.copyWith(showsArtPanel: false),
      ),
    );
    expect(find.byKey(ListScreen.artPanelKey), findsNothing);
    expect(tester.getRect(find.byType(ListRow).first).width, 256);
  });

  testWidgets('rows show detail text and chevrons', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_bare(songs(3)));

    expect(find.text('Song 1'), findsOneWidget);
    expect(find.text('3:07'), findsOneWidget);
    final List<ListRow> rows = tester
        .widgetList<ListRow>(find.byType(ListRow))
        .toList();
    expect(rows.map((ListRow r) => r.item.showsChevron), <bool>[
      false,
      false,
      true,
    ]);
    expect(
      find.byWidgetPredicate(
        (Widget w) => w is CustomPaint && w.painter is ChevronPainter,
      ),
      findsOneWidget,
    );
  });

  testWidgets('long detail text ends with an ellipsis', (
    WidgetTester tester,
  ) async {
    final String artists = List<String>.filled(12, 'Long Artist').join(', ');
    await tester.pumpWidget(
      _bare(
        ListSpec(
          title: 'Songs',
          items: <ListItem>[ListItem(title: 'Song', detail: artists)],
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    // The detail takes the space the short title leaves free, and no more:
    // the title shows whole.
    final Rect row = tester.getRect(find.byType(ListRow));
    final RenderParagraph detail = _paragraph(tester, artists);
    expect(detail.didExceedMaxLines, isTrue);
    expect(
      detail.size.width,
      greaterThan(row.width * ListRow.detailMaxFraction),
    );
    expect(_paragraph(tester, 'Song').didExceedMaxLines, isFalse);
  });

  testWidgets('a long title keeps its room beside a long detail', (
    WidgetTester tester,
  ) async {
    final String title = List<String>.filled(12, 'Long Title').join(' ');
    final String artists = List<String>.filled(12, 'Long Artist').join(', ');
    await tester.pumpWidget(
      _bare(
        ListSpec(
          title: 'Songs',
          items: <ListItem>[ListItem(title: title, detail: artists)],
        ),
      ),
    );

    final Rect row = tester.getRect(find.byType(ListRow));
    expect(
      _paragraph(tester, artists).size.width,
      closeTo(row.width * ListRow.detailMaxFraction, 1),
    );
    expect(
      _paragraph(tester, title).size.width,
      closeTo(
        row.width * (1 - ListRow.detailMaxFraction) -
            2 * ListRow.padding -
            ListRow.detailGap,
        1,
      ),
    );
  });

  testWidgets('a title that comes first gets its room before a long detail', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    final String artists = List<String>.filled(12, 'Long Artist').join(', ');
    Future<void> show(String title, String detail) => tester.pumpWidget(
      _bare(
        ListSpec(
          title: 'Album',
          items: <ListItem>[
            ListItem(title: title, detail: detail, titleFirst: true),
          ],
        ),
      ),
    );

    // The detail gets what is left.
    await show('Song', artists);
    expect(_paragraph(tester, 'Song').didExceedMaxLines, isFalse);
    expect(_paragraph(tester, artists).didExceedMaxLines, isTrue);

    // Too little is left: the title gets it all.
    final String title = List<String>.filled(12, 'Long Title').join(' ');
    await show(title, artists);
    expect(find.text(artists), findsNothing);
    expect(
      _paragraph(tester, title).size.width,
      closeTo(
        tester.getSize(find.byType(ListRow)).width - 2 * ListRow.padding,
        1,
      ),
    );
    expect(find.bySemanticsLabel('$title, $artists'), findsOneWidget);

    // A short detail always shows.
    await show(title, 'Abba');
    expect(_paragraph(tester, 'Abba').didExceedMaxLines, isFalse);
    semantics.dispose();
  });

  for (final bool largeText in <bool>[false, true]) {
    testWidgets('narrow phone${largeText ? ' with Large Text' : ''}: an '
        'album\'s long titles win over names, not over lengths', (
      WidgetTester tester,
    ) async {
      usePhone(tester, narrowPhone);
      const String title = 'A Very Long Song Title That Does Not Fit Here';
      const String artists = 'An Artist, A Guest With A Long Name';
      await tester.pumpWidget(
        RotorApp(
          root: const ListSpec(
            title: 'Album',
            items: <ListItem>[
              ListItem(
                title: title,
                detail: artists,
                titleFirst: true,
                explicit: true,
              ),
              ListItem(title: title, detail: '1:02:03', explicit: true),
              ListItem(
                title: 'Hi',
                detail: artists,
                titleFirst: true,
                explicit: true,
              ),
            ],
          ),
          haptics: FakeHaptics(),
          settings: largeText ? _largeText() : null,
        ),
      );

      expect(tester.takeException(), isNull);
      double titleWidth(int row) =>
          tester.getSize(find.text(title).at(row)).width;
      expect(titleWidth(0), greaterThan(titleWidth(1)));
      expect(_paragraph(tester, '1:02:03').didExceedMaxLines, isFalse);
      // Only the short title leaves room for the names.
      expect(find.text(artists), findsOneWidget);
      expect(_paragraph(tester, 'Hi').didExceedMaxLines, isFalse);
      final Finder badges = find.byKey(ListRow.explicitBadgeKey);
      expect(badges, findsNWidgets(3));
      for (int row = 0; row < 3; row++) {
        final Rect rowRect = tester.getRect(find.byType(ListRow).at(row));
        expect(
          tester.getRect(badges.at(row)).right,
          lessThanOrEqualTo(rowRect.right - ListRow.padding),
        );
      }
    });
  }

  testWidgets('text written from right to left loses its end, in its place', (
    WidgetTester tester,
  ) async {
    const String short = 'ليلة';
    final String long = List<String>.filled(12, 'مصابيح').join(' ');
    await tester.pumpWidget(
      _bare(
        ListSpec(
          title: 'Songs',
          items: <ListItem>[
            ListItem(title: long, detail: '3:07'),
            const ListItem(title: short, detail: '3:07'),
            const ListItem(title: 'Song', detail: '3:07'),
          ],
        ),
      ),
    );

    final RenderParagraph cut = _paragraph(tester, long);
    expect(cut.didExceedMaxLines, isTrue);
    expect(cut.textDirection, TextDirection.rtl);
    // It starts at the right edge of its room.
    final Rect start = cut
        .getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 1),
        )
        .single
        .toRect();
    expect(start.right, closeTo(cut.size.width, 1));
    final double left = tester.getTopLeft(find.text('Song')).dx;
    expect(tester.getTopLeft(find.text(short)).dx, left);
    expect(tester.getTopLeft(find.text(long)).dx, left);
  });

  testWidgets('mixed text goes by its first letter, in titles and details', (
    WidgetTester tester,
  ) async {
    const Map<String, TextDirection> texts = <String, TextDirection>{
      'Habibi (حبيبي)': TextDirection.ltr,
      'ليلة (Live at Cairo Opera House)': TextDirection.rtl,
      'Album · فرقة المصابيح': TextDirection.ltr,
    };
    for (final MapEntry<String, TextDirection>(key: text, value: direction)
        in texts.entries) {
      await tester.pumpWidget(
        _bare(
          ListSpec(
            title: 'Songs',
            items: <ListItem>[
              ListItem(title: text),
              ListItem(title: 'Song', detail: text),
            ],
          ),
        ),
      );
      expect(find.text(text), findsNWidgets(2));
      for (final Text shown in tester.widgetList<Text>(find.text(text))) {
        expect(shown.textDirection, direction, reason: text);
      }
    }
  });

  testWidgets('a label and value row shrinks to show both whole, or not at '
      'all when that is not enough', (WidgetTester tester) async {
    usePhone(tester, narrowPhone);
    final String tooLong = List<String>.filled(12, 'Long Value').join(' ');
    await tester.pumpWidget(
      RotorApp(
        root: ListSpec(
          title: 'Info',
          items: <ListItem>[
            const ListItem(
              title: 'Last Played',
              detail: 'Yesterday 10:14 PM',
              shrinksToFit: true,
            ),
            ListItem(title: 'Album', detail: tooLong, shrinksToFit: true),
            const ListItem(title: 'Year', detail: '2004', shrinksToFit: true),
          ],
        ),
        haptics: FakeHaptics(),
        settings: _largeText(),
      ),
    );

    double scaleOf(String text) => _paragraph(tester, text).textScaler.scale(1);
    for (final String text in <String>['Last Played', 'Yesterday 10:14 PM']) {
      expect(_paragraph(tester, text).didExceedMaxLines, isFalse);
      expect(scaleOf(text), lessThan(1));
      expect(scaleOf(text), greaterThanOrEqualTo(ListRow.minTextScale));
    }
    expect(_paragraph(tester, tooLong).didExceedMaxLines, isTrue);
    expect(scaleOf(tooLong), 1);
    expect(_paragraph(tester, 'Album').didExceedMaxLines, isFalse);
    expect(scaleOf('2004'), 1);
  });

  testWidgets('a short title stays whole with bold text on', (
    WidgetTester tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(boldText: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final String artists = List<String>.filled(12, 'Long Artist').join(', ');
    await tester.pumpWidget(
      RotorApp(
        root: ListSpec(
          title: 'Songs',
          items: <ListItem>[ListItem(title: 'Last Played', detail: artists)],
        ),
        haptics: FakeHaptics(),
      ),
    );

    expect(_paragraph(tester, 'Last Played').didExceedMaxLines, isFalse);
    expect(_paragraph(tester, artists).didExceedMaxLines, isTrue);
  });

  testWidgets('the center button runs a row\'s onSelect', (
    WidgetTester tester,
  ) async {
    final WheelRouter router = WheelRouter();
    addTearDown(router.dispose);
    final List<BuildContext> selected = <BuildContext>[];
    final ListItem logIn = ListItem(
      title: 'Log In',
      opens: const EmptySpec(title: 'Not opened'),
      onSelect: selected.add,
    );
    expect(logIn.showsChevron, isFalse);
    await tester.pumpWidget(
      _bare(
        ListSpec(title: 'Spotify', items: <ListItem>[logIn]),
        router: router,
      ),
    );

    router.select();
    await tester.pump();

    expect(selected, hasLength(1));
    // The list screen's own context, which can reach the navigator.
    expect(selected.single.widget, isA<ListScreen>());
  });

  group('Large Text', () {
    final RotorTheme large = RotorTheme.classic.largeText();

    testWidgets('narrow phone: whole rows, and the highlight stays in view', (
      WidgetTester tester,
    ) async {
      usePhone(tester, narrowPhone);
      final FakeHaptics haptics = FakeHaptics();
      await tester.pumpWidget(
        RotorApp(root: songs(60), haptics: haptics, settings: _largeText()),
      );

      final (Rect viewport, Rect first) = _viewportAndHighlight(tester);
      expect(first.height, large.listRowHeight);
      expect(
        tester.widget<Text>(find.text('Song 1')).style!.fontSize,
        large.listSelectedTextStyle.fontSize,
      );
      // Only whole rows are shown: 9 of 28 pt at 320 x 568, where the
      // Classic sizes show 10 of 24 pt.
      expect(viewport.height, 9 * large.listRowHeight);

      for (final int steps in <int>[5, 20, 14, -10, -29]) {
        await turnWheel(tester, steps);
        final (Rect viewport, Rect highlight) = _viewportAndHighlight(tester);
        expect(
          viewport.expandToInclude(highlight),
          viewport,
          reason: 'row ${_selected(tester)}',
        );
      }
      expect(_selected(tester), 0);
      expect(haptics.ticks, 39 + 39);

      await turnWheel(tester, 62);
      final (Rect bottomViewport, Rect last) = _viewportAndHighlight(tester);
      expect(_selected(tester), 59);
      expect(last.bottom, closeTo(bottomViewport.bottom, 0.001));
    });

    // One phone fits fewer rows than the screen's first guess; on the
    // other, the Classic list fits exactly the guess, so the first layout
    // changes nothing.
    for (final (Phone phone, int count, int down, bool fitsGuess)
        in <(Phone, int, int, bool)>[
          (narrowPhone, 60, 30, false),
          (largePhone, 80, 40, true),
        ]) {
      testWidgets(
        '${phone.name}: turning it on with a scrolled list keeps whole rows',
        (WidgetTester tester) async {
          usePhone(tester, phone);
          final RotorSettings settings = RotorSettings.inMemory();
          addTearDown(settings.dispose);
          await tester.pumpWidget(
            RotorApp(
              root: songs(count),
              haptics: FakeHaptics(),
              settings: settings,
            ),
          );
          final (Rect firstViewport, _) = _viewportAndHighlight(tester);
          final int firstRows =
              firstViewport.height ~/ RotorTheme.classic.listRowHeight;
          if (fitsGuess) {
            expect(firstRows, ListScreen.guessedVisibleRows);
          } else {
            expect(firstRows, lessThan(ListScreen.guessedVisibleRows));
          }
          ScrollPosition position() => tester
              .state<ScrollableState>(
                find.descendant(
                  of: find.byKey(ListScreen.rowsKey),
                  matching: find.byType(Scrollable),
                ),
              )
              .position;
          await turnWheel(tester, down);
          await turnWheel(tester, 19 - down);
          expect(_selected(tester), 19);
          // Row 19 is at the top of the Classic list.
          expect(position().pixels, 19 * RotorTheme.classic.listRowHeight);

          settings.set(BoolSetting.largeText, true);
          await tester.pumpAndSettle();

          // The same row is at the top, whole, and so is the highlight.
          expect(position().pixels, 19 * large.listRowHeight);
          final (Rect viewport, Rect highlight) = _viewportAndHighlight(tester);
          expect(highlight.top, closeTo(viewport.top, 0.001));
          final double rows = viewport.height / large.listRowHeight;
          expect(rows, rows.roundToDouble());

          // And back.
          settings.set(BoolSetting.largeText, false);
          await tester.pumpAndSettle();
          expect(position().pixels, 19 * RotorTheme.classic.listRowHeight);
          expect(_selected(tester), 19);
        },
      );
    }

    testWidgets('narrow phone: long titles and details end with an ellipsis', (
      WidgetTester tester,
    ) async {
      usePhone(tester, narrowPhone);
      const String title = 'A Very Long Song Title That Does Not Fit Here';
      const String detail = 'An Artist With A Name Far Too Long';
      await tester.pumpWidget(
        RotorApp(
          root: const ListSpec(
            title: 'A Very Long Screen Title For The Title Bar',
            items: <ListItem>[
              ListItem(title: title, detail: detail),
              ListItem(title: title, detail: detail),
            ],
          ),
          haptics: FakeHaptics(),
          settings: _largeText(),
        ),
      );

      for (final int row in <int>[0, 1]) {
        final Finder inRow = find.descendant(
          of: find.byType(ListRow).at(row),
          matching: find.byType(RichText),
        );
        final List<RenderParagraph> texts = tester
            .renderObjectList<RenderParagraph>(inRow)
            .toList();
        expect(texts, hasLength(2));
        for (final RenderParagraph text in texts) {
          expect(text.didExceedMaxLines, isTrue);
          expect(text.size.height, lessThan(large.listRowHeight));
        }
        final double rowWidth = tester
            .getSize(find.byType(ListRow).at(row))
            .width;
        expect(
          texts.last.size.width,
          lessThanOrEqualTo(rowWidth * ListRow.detailMaxFraction + 0.001),
        );
      }
      // The title bar ellipsizes too, and nothing overflows.
      expect(tester.takeException(), isNull);
    });

    testWidgets('the rows and the highlight fill the space beside the art', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        _bare(songs(30), artPanel: const SizedBox.expand(), theme: large),
      );

      final (Rect viewport, Rect highlight) = _viewportAndHighlight(tester);
      final Rect panel = tester.getRect(find.byKey(ListScreen.artPanelKey));
      expect(highlight.height, large.listRowHeight);
      expect(highlight.right, closeTo(panel.left, 0.001));
      expect(panel.width, closeTo(256 * ListScreen.artPanelFraction, 0.001));
      final double rows = viewport.height / large.listRowHeight;
      expect(rows, rows.roundToDouble());
    });
  });

  group('golden', () {
    useThresholdGoldenComparator();

    testWidgets(
      'Classic Music menu on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        usePhone(tester, iPhone17Pro, devicePixelRatio: 2);
        await tester.pumpWidget(
          RotorApp(haptics: FakeHaptics(), spotify: fakeSpotify()),
        );
        await tester.pumpAndSettle();
        await pressCenter(tester);
        await turnWheel(tester, 2);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/list_music_iphone_17_pro_402x874.png'),
        );
      },
    );

    testWidgets(
      'Classic long list scrolled down on a small phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        usePhone(tester, smallPhone, devicePixelRatio: 2);
        await tester.pumpWidget(
          RotorApp(root: songs(40), haptics: FakeHaptics()),
        );
        await turnWheel(tester, 20);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/list_scrolled_small_375x667.png'),
        );
      },
    );

    testWidgets(
      'Classic long list with Large Text on a narrow phone',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        usePhone(tester, narrowPhone, devicePixelRatio: 2);
        await tester.pumpWidget(
          RotorApp(
            root: songs(40),
            haptics: FakeHaptics(),
            settings: _largeText(),
          ),
        );
        await turnWheel(tester, 20);

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/list_large_text_narrow_320x568.png'),
        );
      },
    );
  });
}
