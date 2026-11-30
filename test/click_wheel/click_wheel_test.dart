import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';

import '../support/fake_haptics.dart';

const double _size = 300;
const double _ringRadius = 100;

class _Harness {
  final FakeHaptics haptics = FakeHaptics();
  final List<int> steps = <int>[];
  final List<String> taps = <String>[];

  /// Whether onStep accepts steps, as a list would until it hits an end.
  bool acceptSteps = true;

  int get total => steps.fold(0, (int sum, int step) => sum + step);

  Widget build({Key? key, double degreesPerStep = 15}) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => taps.add('behind'),
            ),
          ),
          Center(
            child: SizedBox(
              width: _size,
              height: _size,
              child: ClickWheel(
                key: key,
                haptics: haptics,
                degreesPerStep: degreesPerStep,
                onStep: (int direction) {
                  steps.add(direction);
                  return acceptSteps;
                },
                onMenu: () => taps.add('menu'),
                onNext: () => taps.add('next'),
                onPlayPause: () => taps.add('playPause'),
                onPrevious: () => taps.add('previous'),
                onCenter: () => taps.add('center'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Offset _pointAt(Offset center, double degrees, [double radius = _ringRadius]) {
  final double radians = degrees * math.pi / 180;
  return center + Offset(math.cos(radians), math.sin(radians)) * radius;
}

/// Drags a finger around the ring from [from] by [by] degrees, 1° at a time.
Future<void> _turn(
  WidgetTester tester, {
  required double from,
  required double by,
  double radius = _ringRadius,
}) async {
  final Offset center = tester.getCenter(find.byType(ClickWheel));
  final TestGesture gesture = await tester.startGesture(
    _pointAt(center, from, radius),
  );
  final int samples = by.abs().ceil();
  for (int i = 1; i <= samples; i++) {
    await gesture.moveTo(_pointAt(center, from + by * i / samples, radius));
  }
  await gesture.up();
  await tester.pump();
}

void main() {
  group('turning the ring', () {
    testWidgets('a full clockwise turn gives 24 steps and 24 ticks', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());

      await _turn(tester, from: -90, by: 360);

      expect(harness.steps, hasLength(24));
      expect(harness.steps, everyElement(1));
      expect(harness.haptics.ticks, 24);
      expect(harness.taps, isEmpty);
    });

    testWidgets('a counter-clockwise turn gives negative steps', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());

      await _turn(tester, from: 0, by: -90);

      expect(harness.steps, <int>[-1, -1, -1, -1, -1, -1]);
      expect(harness.haptics.ticks, 6);
    });

    testWidgets('turning across the left side keeps counting', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());

      await _turn(tester, from: 150, by: 60);

      expect(harness.steps, <int>[1, 1, 1, 1]);
      expect(harness.haptics.ticks, 4);
    });

    testWidgets('turning back and forth plays one tick per step', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());
      final Offset center = tester.getCenter(find.byType(ClickWheel));

      final TestGesture gesture = await tester.startGesture(
        _pointAt(center, 0),
      );
      for (int degrees = 1; degrees <= 45; degrees++) {
        await gesture.moveTo(_pointAt(center, degrees.toDouble()));
      }
      for (int degrees = 44; degrees >= 0; degrees--) {
        await gesture.moveTo(_pointAt(center, degrees.toDouble()));
      }
      await gesture.up();

      expect(harness.steps, <int>[1, 1, 1, -1, -1, -1]);
      expect(harness.total, 0);
      expect(harness.haptics.ticks, 6);
    });

    testWidgets('a step that does nothing plays no tick', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness()..acceptSteps = false;
      await tester.pumpWidget(harness.build());

      await _turn(tester, from: 0, by: 90);

      expect(harness.steps, hasLength(6));
      expect(harness.haptics.ticks, 0);
    });

    testWidgets('degreesPerStep is passed to the stepper', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build(degreesPerStep: 30));

      await _turn(tester, from: 0, by: 360);

      expect(harness.steps, hasLength(12));
      expect(harness.haptics.ticks, 12);
    });

    testWidgets('a drag that slips outside the wheel keeps scrolling', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());
      final Offset center = tester.getCenter(find.byType(ClickWheel));

      final TestGesture gesture = await tester.startGesture(
        _pointAt(center, 0),
      );
      for (int degrees = 1; degrees <= 90; degrees++) {
        await gesture.moveTo(_pointAt(center, degrees.toDouble(), 180));
      }
      await gesture.up();

      expect(harness.steps, hasLength(6));
      expect(harness.taps, isEmpty);
    });

    testWidgets('a drag through the center does not jump', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());
      final Offset center = tester.getCenter(find.byType(ClickWheel));

      // Straight across the wheel, from the right to the left side.
      final TestGesture gesture = await tester.startGesture(
        _pointAt(center, 0),
      );
      for (int x = 99; x >= -100; x--) {
        await gesture.moveTo(center + Offset(x.toDouble(), 0.5));
      }
      await gesture.up();

      expect(harness.steps, isEmpty);
      expect(harness.haptics.ticks, 0);
    });

    testWidgets('a drag that starts on the center button does not scroll', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());

      await _turn(tester, from: 0, by: 180, radius: 30);

      expect(harness.steps, isEmpty);
      expect(harness.taps, isEmpty);
    });

    testWidgets('only the first finger scrolls', (WidgetTester tester) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());
      final Offset center = tester.getCenter(find.byType(ClickWheel));

      final TestGesture first = await tester.startGesture(_pointAt(center, 0));
      final TestGesture second = await tester.startGesture(
        _pointAt(center, 180),
      );
      for (int degrees = 1; degrees <= 90; degrees++) {
        await second.moveTo(_pointAt(center, 180 + degrees.toDouble()));
      }
      await second.up();
      await first.up();

      expect(harness.steps, isEmpty);
    });
  });

  group('buttons', () {
    for (final (String zone, double degrees) in <(String, double)>[
      ('menu', -90),
      ('next', 0),
      ('playPause', 90),
      ('previous', 180),
    ]) {
      testWidgets('tapping the $zone zone calls its callback', (
        WidgetTester tester,
      ) async {
        final _Harness harness = _Harness();
        await tester.pumpWidget(harness.build());
        final Offset center = tester.getCenter(find.byType(ClickWheel));

        await tester.tapAt(_pointAt(center, degrees, 120));

        expect(harness.taps, <String>[zone]);
        expect(harness.steps, isEmpty);
        expect(harness.haptics.ticks, 0);
      });
    }

    testWidgets('tapping the center button calls onCenter', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());

      await tester.tapAt(tester.getCenter(find.byType(ClickWheel)));

      expect(harness.taps, <String>['center']);
    });

    testWidgets('zone boundaries split the ring into quadrants', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());
      final Offset center = tester.getCenter(find.byType(ClickWheel));

      await tester.tapAt(_pointAt(center, -50));
      await tester.tapAt(_pointAt(center, -40));
      await tester.tapAt(_pointAt(center, 130));
      await tester.tapAt(_pointAt(center, 140));

      expect(harness.taps, <String>['menu', 'next', 'playPause', 'previous']);
    });

    testWidgets('a short wobble is still a tap', (WidgetTester tester) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());
      final Offset center = tester.getCenter(find.byType(ClickWheel));
      final Offset start = _pointAt(center, -90, 120);

      final TestGesture gesture = await tester.startGesture(start);
      await gesture.moveTo(start + const Offset(5, 0));
      await gesture.moveTo(start + const Offset(-5, 0));
      await gesture.up();

      expect(harness.taps, <String>['menu']);
      expect(harness.steps, isEmpty);
    });

    testWidgets('a drag is not a tap', (WidgetTester tester) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());

      await _turn(tester, from: -90, by: 12);

      expect(harness.steps, <int>[1]);
      expect(harness.taps, isEmpty);
    });

    testWidgets('a touch outside the circle passes through', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());
      final Rect wheel = tester.getRect(find.byType(ClickWheel));

      await tester.tapAt(wheel.topLeft + const Offset(10, 10));

      expect(harness.taps, <String>['behind']);
    });
  });

  testWidgets('shows a debug ring by default', (WidgetTester tester) async {
    await tester.pumpWidget(_Harness().build());

    expect(find.text('MENU'), findsOneWidget);
  });
}
