import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/menu/menu_tree.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

import '../support/fake_haptics.dart';
import '../support/phones.dart';
import '../support/wheel.dart';

/// Where Shuffle Songs is on the main menu.
final int _shuffleRow = MenuTree.mainItems.indexWhere(
  (ListItem item) => item.title == SpotifyMenus.shuffleSongsTitle,
);

Finder _row(String title) =>
    find.ancestor(of: find.text(title), matching: find.byType(ListRow)).first;

PlayMarkerPainter _painter(WidgetTester tester) =>
    tester.widget<CustomPaint>(find.byKey(ListRow.playMarkerKey)).painter!
        as PlayMarkerPainter;

void main() {
  Future<void> launch(WidgetTester tester) async {
    usePhone(tester, iPhone17Pro);
    await tester.pumpWidget(RotorApp(haptics: FakeHaptics()));
    await tester.pumpAndSettle();
  }

  testWidgets('only Shuffle Songs on the main menu has a play marker', (
    WidgetTester tester,
  ) async {
    await launch(tester);

    expect(find.byKey(ListRow.playMarkerKey), findsOneWidget);
    expect(
      find.descendant(
        of: _row(SpotifyMenus.shuffleSongsTitle),
        matching: find.byKey(ListRow.playMarkerKey),
      ),
      findsOneWidget,
    );
    final ListItem shuffle = MenuTree.mainItems[_shuffleRow];
    expect(shuffle.startsPlayback, isTrue);
    // The marker takes the chevron's place.
    expect(shuffle.showsChevron, isFalse);
  });

  testWidgets('the marker is drawn in the row text color', (
    WidgetTester tester,
  ) async {
    await launch(tester);
    expect(_painter(tester).color, RotorTheme.classic.listTextStyle.color);
    expect(_painter(tester).scale, 1);

    await turnWheel(tester, _shuffleRow);
    expect(_painter(tester).color, RotorTheme.classic.selectionForegroundColor);
  });

  testWidgets('the marker fits its box and ends clear of the edge', (
    WidgetTester tester,
  ) async {
    await launch(tester);
    final Finder marker = find.byKey(ListRow.playMarkerKey);
    final Size box = tester.getSize(marker);
    expect(box.width, ListRow.chevronWidth);

    final Rect drawn = PlayMarkerPainter.pathFor(box, 1).getBounds();
    expect((Offset.zero & box).intersect(drawn), drawn);
    expect(drawn.width, 6);
    expect(drawn.height, 8);
    expect(drawn.center.dy, box.height / 2);
    expect(
      tester.getRect(marker).right,
      lessThanOrEqualTo(
        tester.getRect(_row(SpotifyMenus.shuffleSongsTitle)).right,
      ),
    );
  });

  test('the marker grows with the row height and still fits', () {
    final double scale =
        RotorTheme.classic.largeText().listRowHeight /
        RotorTheme.classic.listRowHeight;
    final Size box = Size(
      ListRow.chevronWidth * scale,
      RotorTheme.classic.largeText().listRowHeight,
    );
    final Rect drawn = PlayMarkerPainter.pathFor(box, scale).getBounds();
    expect((Offset.zero & box).intersect(drawn), drawn);
    expect(drawn.width, closeTo(6 * scale, 1e-9));
  });

  test('repaints only when the color or scale changes', () {
    const PlayMarkerPainter painter = PlayMarkerPainter(
      color: Color(0xFF000000),
    );
    expect(
      painter.shouldRepaint(const PlayMarkerPainter(color: Color(0xFF000000))),
      isFalse,
    );
    expect(
      painter.shouldRepaint(const PlayMarkerPainter(color: Color(0xFFFFFFFF))),
      isTrue,
    );
    expect(
      painter.shouldRepaint(
        const PlayMarkerPainter(color: Color(0xFF000000), scale: 2),
      ),
      isTrue,
    );
  });
}
