import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/wheel_acceleration.dart';

void main() {
  late DateTime now;
  late WheelAcceleration acceleration;

  setUp(() {
    now = DateTime(2026);
    acceleration = WheelAcceleration(now: () => now);
  });

  /// Steps [count] times in [direction] at [stepsPerSecond], returning the
  /// rows each step moved.
  List<int> spin(int count, double stepsPerSecond, {int direction = 1}) {
    final Duration gap = Duration(
      microseconds: (Duration.microsecondsPerSecond / stepsPerSecond).round(),
    );
    final List<int> rows = <int>[];
    for (int i = 0; i < count; i++) {
      rows.add(acceleration.step(direction));
      now = now.add(gap);
    }
    return rows;
  }

  test('slow turning moves one row per step', () {
    // One turn per second at 15° per step.
    expect(spin(48, 24), everyElement(1));
    expect(spin(48, 24, direction: -1), everyElement(1));
  });

  test('just below the first level never accelerates', () {
    expect(spin(100, 35), everyElement(1));
  });

  test('a fast spin climbs one level per step, up to the cap', () {
    final List<int> rows = spin(40, 100);
    // The first 100 ms of steps are too short to measure, then the rows
    // climb a level at a time and stop at the fastest level.
    expect(rows.take(10), everyElement(1));
    expect(rows.sublist(10, 13), <int>[2, 4, 8]);
    expect(rows.skip(13), everyElement(8));
  });

  test('the level follows the speed', () {
    expect(spin(30, 40).last, 2);
    expect(spin(30, 52).last, 4);
    expect(spin(30, 70).last, 8);
  });

  test('steps that come all at once never accelerate', () {
    for (int i = 0; i < 20; i++) {
      expect(acceleration.step(1), 1);
    }
  });

  test('a level is kept just below the speed that reached it', () {
    expect(spin(30, 40).last, 2);
    // Below 36 steps per second, but above 80% of it.
    expect(spin(30, 30), everyElement(2));
    expect(spin(30, 28).last, 1);
  });

  test('slowing down drops the rows per step', () {
    expect(spin(30, 100).last, 8);
    // 45 steps per second reaches 2 rows from below, but holds 4 from
    // above.
    expect(spin(30, 45).last, 4);
    expect(spin(30, 20).last, 1);
  });

  test('after a pause, the next step moves one row', () {
    expect(spin(30, 100).last, 8);
    now = now.add(const Duration(milliseconds: 200));
    expect(acceleration.step(1), 1);
  });

  test('reversing direction starts over at one row', () {
    expect(spin(30, 100).last, 8);
    final List<int> back = spin(30, 100, direction: -1);
    expect(back.take(10), everyElement(1));
    expect(back.last, 8);
    expect(acceleration.step(1), 1);
    expect(acceleration.rowsPerStep, 1);
  });

  test('reset goes back to one row per step', () {
    expect(spin(30, 100).last, 8);
    acceleration.reset();
    expect(acceleration.rowsPerStep, 1);
    expect(acceleration.step(1), 1);
  });

  test('with no levels, every step moves one row', () {
    acceleration = WheelAcceleration(
      config: WheelAccelerationConfig.off,
      now: () => now,
    );
    expect(spin(100, 200), everyElement(1));
  });

  test('takes the time from package:clock by default', () {
    withClock(Clock(() => now), () {
      acceleration = WheelAcceleration();
      expect(spin(30, 100).last, 8);
    });
  });
}
