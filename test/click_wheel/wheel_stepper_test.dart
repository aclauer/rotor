import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/wheel_stepper.dart';

/// Drives a [WheelStepper] with points on a circle, by angle in degrees.
class _Finger {
  _Finger(this.stepper);

  final WheelStepper stepper;
  final List<int> steps = <int>[];
  double angle = 0;

  int get total => steps.fold(0, (int sum, int step) => sum + step);

  void down(double degrees) {
    angle = degrees;
    stepper.start(_x(degrees), _y(degrees));
  }

  /// Moves to [degrees] in one sample.
  void jumpTo(double degrees) {
    angle = degrees;
    final int result = stepper.update(_x(degrees), _y(degrees));
    if (result != 0) {
      steps.add(result);
    }
  }

  /// Moves by [degrees] in samples of at most 1°.
  void turn(double degrees) {
    final int samples = degrees.abs().ceil();
    final double start = angle;
    for (int i = 1; i <= samples; i++) {
      jumpTo(start + degrees * i / samples);
    }
  }

  static double _x(double degrees) => 100 * math.cos(degrees * math.pi / 180);
  static double _y(double degrees) => 100 * math.sin(degrees * math.pi / 180);
}

void main() {
  group('wrapDegrees', () {
    test('keeps small angles', () {
      expect(WheelStepper.wrapDegrees(10), 10);
      expect(WheelStepper.wrapDegrees(-10), -10);
      expect(WheelStepper.wrapDegrees(180), 180);
    });

    test('wraps angles beyond half a turn', () {
      expect(WheelStepper.wrapDegrees(350), closeTo(-10, 1e-9));
      expect(WheelStepper.wrapDegrees(-350), closeTo(10, 1e-9));
      expect(WheelStepper.wrapDegrees(-180), 180);
      expect(WheelStepper.wrapDegrees(720 + 5), closeTo(5, 1e-9));
    });
  });

  group('angle to steps', () {
    test('no steps before the first threshold', () {
      final _Finger finger = _Finger(WheelStepper())..down(0);
      finger.turn(10);
      expect(finger.total, 0);
    });

    test('the first step fires at half a step plus the hysteresis', () {
      final _Finger finger = _Finger(WheelStepper())..down(0);
      finger.jumpTo(10.4);
      expect(finger.total, 0);
      finger.jumpTo(10.6);
      expect(finger.steps, <int>[1]);
    });

    test('later steps fire every degreesPerStep', () {
      final _Finger finger = _Finger(WheelStepper())..down(0);
      finger.jumpTo(11);
      expect(finger.total, 1);
      finger.jumpTo(25);
      expect(finger.total, 1);
      finger.jumpTo(26);
      expect(finger.total, 2);
      finger.jumpTo(41);
      expect(finger.total, 3);
    });

    test('clockwise is positive and counter-clockwise is negative', () {
      final _Finger clockwise = _Finger(WheelStepper())..down(0);
      clockwise.turn(90);
      expect(clockwise.total, 6);
      expect(clockwise.steps, everyElement(1));

      final _Finger counter = _Finger(WheelStepper())..down(0);
      counter.turn(-90);
      expect(counter.total, -6);
      expect(counter.steps, everyElement(-1));
    });

    test('a full turn gives 24 steps at 15° each', () {
      final _Finger finger = _Finger(WheelStepper())..down(0);
      finger.turn(360);
      expect(finger.total, 24);
      expect(finger.steps, everyElement(1));
    });

    test('degreesPerStep is configurable', () {
      final _Finger finger = _Finger(
        WheelStepper(degreesPerStep: 30, hysteresisDegrees: 0),
      )..down(0);
      finger.turn(360);
      expect(finger.total, 12);
    });

    test('a fast move between samples produces several steps', () {
      final _Finger finger = _Finger(WheelStepper())..down(0);
      finger.jumpTo(60);
      expect(finger.steps, <int>[4]);
    });

    test('the starting angle does not matter', () {
      for (final double start in <double>[0, 37, 90, 179, -120]) {
        final _Finger finger = _Finger(WheelStepper())..down(start);
        finger.turn(90);
        expect(finger.total, 6, reason: 'starting at $start°');
      }
    });

    test('update before start does nothing', () {
      final WheelStepper stepper = WheelStepper();
      expect(stepper.update(0, 100), 0);
      expect(stepper.isActive, isFalse);
    });

    test('update after end does nothing', () {
      final _Finger finger = _Finger(WheelStepper())..down(0);
      finger.stepper.end();
      finger.turn(90);
      expect(finger.total, 0);
    });

    test('start resets the count', () {
      final _Finger finger = _Finger(WheelStepper())..down(0);
      finger.turn(14);
      finger.down(14);
      finger.turn(10);
      expect(finger.total, 1);
    });
  });

  group('wrap-around at ±180°', () {
    test('crossing 180° clockwise keeps counting up', () {
      final _Finger finger = _Finger(WheelStepper())..down(150);
      finger.turn(60);
      expect(finger.total, 4);
      expect(finger.steps, everyElement(1));
    });

    test('crossing -180° counter-clockwise keeps counting down', () {
      final _Finger finger = _Finger(WheelStepper())..down(-150);
      finger.turn(-60);
      expect(finger.total, -4);
      expect(finger.steps, everyElement(-1));
    });

    test('several full turns keep counting', () {
      final _Finger finger = _Finger(WheelStepper())..down(0);
      finger.turn(3 * 360);
      expect(finger.total, 72);
    });
  });

  group('reversing direction', () {
    test('going back returns to the starting count', () {
      final _Finger finger = _Finger(WheelStepper())..down(0);
      finger.turn(90);
      expect(finger.total, 6);
      finger.turn(-90);
      expect(finger.total, 0);
      expect(finger.steps, <int>[1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1, -1]);
    });

    test('reversing right after a step takes twice the hysteresis', () {
      final _Finger finger = _Finger(WheelStepper())..down(0);
      finger.jumpTo(10.5);
      expect(finger.total, 1);
      finger.jumpTo(4.6);
      expect(finger.total, 1);
      finger.jumpTo(4.4);
      expect(finger.total, 0);
    });

    test('reversing before any step needs the same angle as forward', () {
      final _Finger finger = _Finger(WheelStepper())..down(0);
      finger.turn(8);
      finger.turn(-18.4);
      expect(finger.total, 0);
      finger.turn(-0.2);
      expect(finger.total, -1);
    });
  });

  group('jitter', () {
    test('wobbling on a step boundary does not tick repeatedly', () {
      final _Finger finger = _Finger(WheelStepper())..down(0);
      finger.jumpTo(10.5);
      expect(finger.steps, <int>[1]);
      for (int i = 0; i < 50; i++) {
        finger.jumpTo(i.isEven ? 5 : 12);
      }
      expect(finger.steps, <int>[1]);
    });

    test('wobbling at rest does not tick', () {
      final _Finger finger = _Finger(WheelStepper())..down(0);
      final math.Random random = math.Random(1);
      for (int i = 0; i < 500; i++) {
        finger.jumpTo(random.nextDouble() * 20 - 10);
      }
      expect(finger.steps, isEmpty);
    });

    test('without hysteresis, wobbling on a boundary ticks back and forth', () {
      final _Finger finger = _Finger(WheelStepper(hysteresisDegrees: 0))
        ..down(0);
      for (int i = 0; i < 4; i++) {
        finger.jumpTo(i.isEven ? 7.6 : 7.4);
      }
      expect(finger.steps, <int>[1, -1, 1, -1]);
    });
  });

  group('pause', () {
    test('skips the jump after a pause', () {
      final _Finger finger = _Finger(WheelStepper())..down(0);
      finger.turn(5);
      finger.stepper.pause();
      finger.jumpTo(120);
      expect(finger.total, 0);
      finger.turn(6);
      expect(finger.total, 1);
    });

    test('ignores the exact center', () {
      final WheelStepper stepper = WheelStepper()..start(100, 0);
      expect(stepper.update(0, 0), 0);
      expect(stepper.update(-100, 0), 0);
    });
  });
}
