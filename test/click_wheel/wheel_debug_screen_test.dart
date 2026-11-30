import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/click_wheel/wheel_debug_screen.dart';

import '../support/fake_haptics.dart';

void main() {
  testWidgets('counts steps and shows the last button', (
    WidgetTester tester,
  ) async {
    final FakeHaptics haptics = FakeHaptics();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: WheelDebugScreen(haptics: haptics),
      ),
    );
    final Rect wheel = tester.getRect(find.byType(ClickWheel));
    final Offset center = wheel.center;
    final double radius = wheel.width * 0.35;
    Offset at(double degrees) =>
        center +
        Offset(
              math.cos(degrees * math.pi / 180),
              math.sin(degrees * math.pi / 180),
            ) *
            radius;

    final TestGesture gesture = await tester.startGesture(at(0));
    for (int degrees = 1; degrees <= 90; degrees++) {
      await gesture.moveTo(at(degrees.toDouble()));
    }
    await gesture.up();
    await tester.pump();

    expect(find.text('Steps: 6'), findsOneWidget);
    expect(haptics.ticks, 6);

    await tester.tapAt(at(-90));
    await tester.pump();

    expect(find.text('Button: MENU'), findsOneWidget);
  });
}
