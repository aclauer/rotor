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
    expect(spin(100, 39), everyElement(1));
  });

  test('a fast spin climbs one level per step, up to the cap', () {
    final List<int> rows = spin(40, 100);
    // The first 100 ms of steps are too short to measure, then the rows
    // climb a level at a time and stop at the fastest level.
    expect(rows.take(10), everyElement(1));
    expect(rows.sublist(10, 12), <int>[2, 3]);
    expect(rows.skip(12), everyElement(3));
  });

  test('the level follows the speed', () {
    expect(spin(30, 30).last, 1);
    expect(spin(30, 50).last, 2);
    expect(spin(30, 80).last, 3);
  });

  test('steps that come all at once never accelerate', () {
    for (int i = 0; i < 20; i++) {
      expect(acceleration.step(1), 1);
    }
  });

  test('a level is kept just below the speed that reached it', () {
    expect(spin(30, 45).last, 2);
    // Below 40 steps per second, but above 80% of it.
    expect(spin(30, 34), everyElement(2));
    expect(spin(30, 28).last, 1);
  });

  test('slowing down drops the rows per step', () {
    expect(spin(30, 100).last, 3);
    // 52 steps per second reaches 2 rows from below, but holds 3 from
    // above.
    expect(spin(30, 52).last, 3);
    expect(spin(30, 20).last, 1);
  });

  test('52 steps per second from rest reaches 2 rows', () {
    expect(spin(30, 52).last, 2);
  });

  test('while disabled, it measures the speed but moves one row', () {
    final List<int> rows = <int>[];
    for (int i = 0; i < 30; i++) {
      rows.add(acceleration.step(1, enabled: false));
      now = now.add(const Duration(milliseconds: 10));
    }
    expect(rows, everyElement(1));
    expect(acceleration.isFast, isTrue);
    // Once enabled, it climbs a level at a time.
    expect(spin(4, 100), <int>[2, 3, 3, 3]);
  });

  test('isFast follows the speed', () {
    expect(acceleration.isFast, isFalse);
    spin(30, 24);
    expect(acceleration.isFast, isFalse);
    spin(30, 45);
    expect(acceleration.isFast, isTrue);
    acceleration.reset();
    expect(acceleration.isFast, isFalse);
  });

  test('after a pause, the next step moves one row', () {
    expect(spin(30, 100).last, 3);
    now = now.add(const Duration(milliseconds: 200));
    expect(acceleration.step(1), 1);
  });

  test('after a huge gap, the next step moves one row', () {
    expect(spin(30, 100).last, 3);
    now = now.add(const Duration(hours: 1));
    expect(acceleration.step(1), 1);
    // And a new fast spin accelerates again.
    expect(spin(30, 100).last, 3);
  });

  test('time going backwards starts over at one row', () {
    expect(spin(30, 100).last, 3);
    now = now.subtract(const Duration(seconds: 5));
    expect(acceleration.step(1), 1);
    // The spin carries on from the new time and accelerates again.
    final List<int> rows = spin(30, 100);
    expect(rows.take(10), everyElement(1));
    expect(rows.last, 3);
  });

  test('a direction of 0 is not a step', () {
    expect(spin(30, 100).last, 3);
    expect(acceleration.step(0), 1);
    expect(acceleration.rowsPerStep, 3);
    expect(spin(1, 100).single, 3);
  });

  test('a burst of steps in the middle of a spin keeps accelerating', () {
    expect(spin(30, 100).last, 3);
    // Several steps from one fast touch sample, at the same instant.
    for (int i = 0; i < 5; i++) {
      expect(acceleration.step(1), 3);
    }
    expect(spin(10, 100), everyElement(3));
  });

  test('a burst at a low level climbs at most one level per step', () {
    acceleration = WheelAcceleration(
      config: const WheelAccelerationConfig(
        levels: <WheelAccelerationLevel>[
          WheelAccelerationLevel(40, 2),
          WheelAccelerationLevel(60, 3),
          WheelAccelerationLevel(80, 4),
        ],
      ),
      now: () => now,
    );
    expect(spin(20, 45).last, 2);
    final List<int> rows = <int>[
      for (int i = 0; i < 8; i++) acceleration.step(1),
    ];
    // Each step climbs at most one level, and the burst ends at the cap.
    int before = 2;
    for (final int r in rows) {
      expect(r, anyOf(before, before + 1));
      before = r;
    }
    expect(rows.last, 4);
  });

  test('configs with the same numbers are equal', () {
    const WheelAccelerationConfig a = WheelAccelerationConfig();
    final WheelAccelerationConfig b = WheelAccelerationConfig(
      levels: List<WheelAccelerationLevel>.of(
        WheelAccelerationConfig.defaultLevels,
      ),
    );
    expect(b, a);
    expect(b.hashCode, a.hashCode);
    expect(
      const WheelAccelerationConfig(minRows: 50),
      isNot(const WheelAccelerationConfig()),
    );
    expect(WheelAccelerationConfig.off, isNot(a));
  });

  test('rejects a config whose levels are out of order', () {
    expect(
      () => WheelAcceleration(
        config: const WheelAccelerationConfig(
          levels: <WheelAccelerationLevel>[
            WheelAccelerationLevel(40, 4),
            WheelAccelerationLevel(30, 2),
          ],
        ),
      ),
      throwsAssertionError,
    );
    expect(
      () => WheelAcceleration(
        config: const WheelAccelerationConfig(
          minSpan: Duration(milliseconds: 200),
        ),
      ),
      throwsAssertionError,
    );
  });

  test('reversing direction starts over at one row', () {
    expect(spin(30, 100).last, 3);
    final List<int> back = spin(30, 100, direction: -1);
    expect(back.take(10), everyElement(1));
    expect(back.last, 3);
    expect(acceleration.step(1), 1);
    expect(acceleration.rowsPerStep, 1);
  });

  test('reset goes back to one row per step', () {
    expect(spin(30, 100).last, 3);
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
      expect(spin(30, 100).last, 3);
    });
  });
}
