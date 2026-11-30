import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/rotor_app.dart';

void main() {
  testWidgets('RotorApp shows the placeholder screen with a click wheel', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const RotorApp());

    expect(find.byType(PlaceholderScreen), findsOneWidget);
    expect(find.byType(ClickWheel), findsOneWidget);
  });
}
