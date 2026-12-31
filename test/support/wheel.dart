import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';

/// A point on the wheel's ring, [degrees] clockwise from the right, at
/// [fraction] of the radius, 70% by default: between the center button and
/// the edge.
Offset wheelPoint(
  WidgetTester tester,
  double degrees, {
  double fraction = 0.7,
}) {
  final Rect wheel = tester.getRect(find.byType(ClickWheel));
  final double radians = degrees * math.pi / 180;
  return wheel.center +
      Offset(math.cos(radians), math.sin(radians)) * wheel.width / 2 * fraction;
}

/// Turns a finger around the wheel by [steps] steps of 15°: positive is
/// clockwise. Lifts the finger and, unless [settle] is false, lets the
/// screen settle.
///
/// The finger touches down near the inner edge of the ring and first
/// slides straight out, along one angle, past the touch slop: the wheel
/// doesn't step until a touch leaves the slop, and on a small wheel a turn
/// of a step or two can stay inside it. Sliding out doesn't change the
/// angle, so it doesn't step. The finger then turns 1° at a time, so every
/// step counts on any wheel size.
Future<void> turnWheel(
  WidgetTester tester,
  int steps, {
  bool settle = true,
}) async {
  // From the right side, so the turn starts in the Next quadrant, away from
  // MENU.
  const double start = 0;
  const double inner = 0.45;
  const double outer = 0.8;
  final TestGesture gesture = await tester.startGesture(
    wheelPoint(tester, start, fraction: inner),
  );
  for (int i = 1; i <= 7; i++) {
    await gesture.moveTo(
      wheelPoint(tester, start, fraction: inner + (outer - inner) * i / 7),
    );
  }
  final int degrees = steps * 15;
  for (int i = 1; i <= degrees.abs(); i++) {
    await gesture.moveTo(
      wheelPoint(tester, start + i * degrees.sign * 1.0, fraction: outer),
    );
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

/// Holds MENU long enough to count as a hold, then lifts the finger and lets
/// the screen settle.
Future<void> holdMenu(WidgetTester tester) async {
  final TestGesture gesture = await tester.startGesture(
    wheelPoint(tester, -90),
  );
  await tester.pump(ClickWheel.defaultHoldDuration);
  await gesture.up();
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
