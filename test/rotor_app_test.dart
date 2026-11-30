import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

void main() {
  testWidgets('RotorApp shows the placeholder screen with a click wheel', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const RotorApp());

    expect(find.byType(PlaceholderScreen), findsOneWidget);
    expect(find.byType(ClickWheel), findsOneWidget);
  });

  testWidgets('RotorApp provides the Classic theme by default', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const RotorApp());

    final BuildContext context = tester.element(find.byType(PlaceholderScreen));
    expect(RotorTheme.maybeOf(context), RotorTheme.classic);
    expect(
      DefaultTextStyle.of(context).style.fontFamily,
      RotorFonts.sourceSans3,
    );
  });

  testWidgets('RotorApp provides the theme it is given', (
    WidgetTester tester,
  ) async {
    const Color black = Color(0xFF000000);
    final RotorTheme dark = RotorTheme.classic.copyWith(
      screenBackground: black,
    );

    await tester.pumpWidget(RotorApp(theme: dark));

    final BuildContext context = tester.element(find.byType(PlaceholderScreen));
    expect(RotorTheme.of(context), dark);
    final ColoredBox box = tester.widget(
      find.descendant(
        of: find.byType(PlaceholderScreen),
        matching: find.byType(ColoredBox),
      ),
    );
    expect(box.color, black);
  });
}
