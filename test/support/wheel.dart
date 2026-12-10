import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';

/// A point on the wheel's ring, [degrees] clockwise from the right, at 70%
/// of the radius: between the center button and the edge.
Offset wheelPoint(WidgetTester tester, double degrees) {
  final Rect wheel = tester.getRect(find.byType(ClickWheel));
  final double radians = degrees * math.pi / 180;
  return wheel.center +
      Offset(math.cos(radians), math.sin(radians)) * wheel.width / 2 * 0.7;
}

/// Turns a finger around the wheel by [steps] steps of 15°: positive is
/// clockwise. Moves 1° at a time, then lifts the finger and, unless
/// [settle] is false, lets the screen settle.
Future<void> turnWheel(
  WidgetTester tester,
  int steps, {
  bool settle = true,
}) async {
  // From the right side, so the turn starts in the Next quadrant, away from
  // MENU.
  const double start = 0;
  final TestGesture gesture = await tester.startGesture(
    wheelPoint(tester, start),
  );
  final int degrees = steps * 15;
  for (int i = 1; i <= degrees.abs(); i++) {
    await gesture.moveTo(wheelPoint(tester, start + i * degrees.sign * 1.0));
  }
  await gesture.up();
  if (settle) {
    await tester.pumpAndSettle();
  }
}

/// Turns a finger around the wheel by [steps] steps of 15° at
/// [stepsPerSecond] (24 is one turn per second): positive is clockwise.
/// Moves 5° at a time, letting time pass between moves, then lifts the
/// finger and lets the screen settle.
///
/// Unlike [turnWheel], whose moves all come at the same instant, the wheel
/// turns at a real speed, so a fast spin can accelerate.
Future<void> spinWheel(
  WidgetTester tester,
  int steps, {
  required double stepsPerSecond,
}) async {
  const double start = 0;
  const double increment = 5;
  final Duration gap = Duration(
    microseconds:
        (Duration.microsecondsPerSecond * increment / 15 / stepsPerSecond)
            .round(),
  );
  final TestGesture gesture = await tester.startGesture(
    wheelPoint(tester, start),
  );
  final int moves = (steps.abs() * 15 / increment).round();
  for (int i = 1; i <= moves; i++) {
    await tester.pump(gap);
    await gesture.moveTo(
      wheelPoint(tester, start + i * steps.sign * increment),
    );
  }
  await gesture.up();
  await tester.pumpAndSettle();
}

/// Taps MENU at the top of the ring and lets the screen settle.
Future<void> pressMenu(WidgetTester tester) async {
  await tester.tapAt(wheelPoint(tester, -90));
  await tester.pumpAndSettle();
}

/// Taps the center button and lets the screen settle.
Future<void> pressCenter(WidgetTester tester) async {
  await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));
  await tester.pumpAndSettle();
}

/// Holds the center button for [duration], long enough to count as a hold
/// by default, then lifts the finger and lets the screen settle.
Future<void> holdCenter(
  WidgetTester tester, {
  Duration duration = ClickWheel.defaultHoldDuration,
}) async {
  final TestGesture gesture = await tester.startGesture(
    tester.getCenter(find.byType(ClickWheel)),
  );
  await tester.pump(duration);
  await gesture.up();
  await tester.pumpAndSettle();
}
