import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

import '../support/fake_haptics.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';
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

/// A bare list screen, without the device or a navigator.
Widget _bare(
  ListSpec spec, {
  Widget? artPanel,
  DeviceLayout layout = DeviceLayout.classic,
  WheelRouter? router,
}) {
  final Widget screen = ListScreen(spec: spec, artPanel: artPanel);
  return Directionality(
    textDirection: TextDirection.ltr,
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
  );
}

void main() {
  testWidgets('a long list scrolls to keep the highlight in view', (
    WidgetTester tester,
  ) async {
    usePhone(tester, smallPhone);
    final FakeHaptics haptics = FakeHaptics();
    await tester.pumpWidget(RotorApp(root: songs(40), haptics: haptics));
    final double rowHeight = RotorTheme.classic.listRowHeight;

    final (Rect viewport, _) = _viewportAndHighlight(tester);
    // Only whole rows are shown.
    final double rows = viewport.height / rowHeight;
    expect(rows, rows.roundToDouble());
    expect(rows, lessThan(40));

    for (final int steps in <int>[5, 20, 14, -10, -29]) {
      await turnWheel(tester, steps);
      final (Rect viewport, Rect highlight) = _viewportAndHighlight(tester);
      expect(
        viewport.expandToInclude(highlight),
        viewport,
        reason: 'row ${_selected(tester)}',
      );
    }
    // 5 + 20 + 14 reaches row 39, the last; the rest of the way back up
    // reaches row 0 exactly.
    expect(_selected(tester), 0);
    expect(haptics.ticks, 39 + 39);

    // At the bottom, the last row sits at the bottom of the viewport.
    await turnWheel(tester, 45);
    final (Rect bottomViewport, Rect last) = _viewportAndHighlight(tester);
    expect(_selected(tester), 39);
    expect(last.bottom, closeTo(bottomViewport.bottom, 0.001));
  });

  testWidgets('rows come from an async source', (WidgetTester tester) async {
    final FakeListSource source = FakeListSource();
    final WheelRouter router = WheelRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(
      _bare(
        ListSpec.source(title: 'Playlists', source: () => source),
        router: router,
      ),
    );

    // Loading: no rows, and steps don't move or tick.
    expect(find.byType(ListRow), findsNothing);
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

    // Rows that disappear keep the highlight in range.
    source.rows = ListRows(items: <ListItem>[_item('A')]);
    await tester.pump();
    expect(_selected(tester), 0);

    source.rows = const ListRows(error: 'offline');
    await tester.pump();
    expect(find.text("Couldn't load this list"), findsOneWidget);
    expect(router.step(1), isFalse);

    await tester.pumpWidget(const SizedBox());
    expect(source.disposed, isTrue);
  });

  testWidgets('the art panel shows only when the layout allows it', (
    WidgetTester tester,
  ) async {
    const Widget art = ColoredBox(color: Color(0xFFD9547A));

    await tester.pumpWidget(_bare(songs(3), artPanel: art));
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
        songs(3),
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

  group('golden', () {
    useThresholdGoldenComparator();

    testWidgets(
      'Classic Music menu on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        usePhone(tester, iPhone17Pro, devicePixelRatio: 2);
        await tester.pumpWidget(RotorApp(haptics: FakeHaptics()));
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
  });
}
