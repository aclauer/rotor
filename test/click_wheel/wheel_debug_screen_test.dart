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

  testWidgets('sizes the wheel to 2/3 of the width, low on the screen', (
    WidgetTester tester,
  ) async {
    // An iPhone 17 Pro: 402 x 874 pt, with a 34 pt home indicator area.
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.padding = const FakeViewPadding(top: 62 * 3, bottom: 34 * 3);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: WheelDebugScreen(),
      ),
    );

    final Rect wheel = tester.getRect(find.byType(ClickWheel));
    const double expected = (402 - 2 * 24) * kDebugWheelWidthFraction;
    expect(wheel.width, closeTo(expected, 0.01));
    expect(wheel.width, closeTo(236, 0.5));
    expect(wheel.height, wheel.width);
    expect(wheel.center.dx, closeTo(201, 0.01));
    expect(wheel.bottom, closeTo(874 - 34 - kDebugWheelBottomMargin, 0.01));
  });
}
