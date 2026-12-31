import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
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

  /// What onCenterHold returns, or null for a wheel without it.
  bool? holdResult;

  /// What onMenuHold returns, or null for a wheel without it.
  bool? menuHoldResult;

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
                onCenterHold: holdResult == null
                    ? null
                    : () {
                        taps.add('hold');
                        return holdResult!;
                      },
                onMenuHold: menuHoldResult == null
                    ? null
                    : () {
                        taps.add('menuHold');
                        return menuHoldResult!;
                      },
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

    testWidgets('a small move near the inner edge is still a tap', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());
      final Offset center = tester.getCenter(find.byType(ClickWheel));
      final Offset start = _pointAt(center, 0, 60);

      // 12 pt straight down turns about 11° at this radius: past the first
      // step's angle, but inside the touch slop.
      final TestGesture gesture = await tester.startGesture(start);
      for (int y = 1; y <= 12; y++) {
        await gesture.moveTo(start + Offset(0, y.toDouble()));
      }
      await gesture.up();

      expect(harness.taps, <String>['next']);
      expect(harness.steps, isEmpty);
      expect(harness.haptics.ticks, 0);
    });

    testWidgets('steps owed inside the slop fire once the drag leaves it', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());

      // At a radius of 60, the slop ends after about 17°: one step is owed.
      await _turn(tester, from: 0, by: 20, radius: 60);

      expect(harness.steps, <int>[1]);
      expect(harness.haptics.ticks, 1);
      expect(harness.taps, isEmpty);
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

  group('gesture arena', () {
    Widget wheel(_Harness harness, {Widget? child}) => SizedBox(
      width: _size,
      height: _size,
      child: ClickWheel(
        haptics: harness.haptics,
        onStep: (int direction) {
          harness.steps.add(direction);
          return true;
        },
        onMenu: () => harness.taps.add('menu'),
        onCenter: () => harness.taps.add('center'),
        child: child,
      ),
    );

    testWidgets('a parent tap detector does not fire for wheel taps', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      int parentTaps = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: GestureDetector(
              onTap: () => parentTaps++,
              child: wheel(harness),
            ),
          ),
        ),
      );
      final Offset center = tester.getCenter(find.byType(ClickWheel));

      await tester.tapAt(_pointAt(center, -90, 120));
      await tester.tapAt(center);
      await _turn(tester, from: 0, by: 30);

      expect(harness.taps, <String>['menu', 'center']);
      expect(harness.steps, <int>[1, 1]);
      expect(parentTaps, 0);
    });

    testWidgets('an enclosing list does not scroll while the ring turns', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      final ScrollController controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ListView(
            controller: controller,
            children: <Widget>[
              Center(child: wheel(harness)),
              const SizedBox(height: 2000),
            ],
          ),
        ),
      );

      await _turn(tester, from: 0, by: -90);
      await _turn(tester, from: 180, by: 90);

      expect(controller.offset, 0);
      expect(harness.steps, <int>[
        ...List<int>.filled(6, -1),
        ...List<int>.filled(6, 1),
      ]);
      expect(harness.haptics.ticks, 12);
    });

    testWidgets('extra fingers do not reach parents or the list', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      final ScrollController controller = ScrollController();
      addTearDown(controller.dispose);
      int parentTaps = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: GestureDetector(
            onTap: () => parentTaps++,
            child: ListView(
              controller: controller,
              children: <Widget>[
                Center(child: wheel(harness)),
                const SizedBox(height: 2000),
              ],
            ),
          ),
        ),
      );
      final Offset center = tester.getCenter(find.byType(ClickWheel));

      // The first finger turns 60° clockwise while a second finger drags up
      // the left side of the ring and a third taps the top.
      final TestGesture first = await tester.startGesture(_pointAt(center, 0));
      final TestGesture second = await tester.startGesture(
        _pointAt(center, 180, 120),
      );
      for (int degrees = 1; degrees <= 60; degrees++) {
        await first.moveTo(_pointAt(center, degrees.toDouble()));
        await second.moveBy(const Offset(0, -2));
      }
      final TestGesture third = await tester.startGesture(
        _pointAt(center, -90, 120),
      );
      await third.up();
      await second.up();
      await first.up();
      await tester.pumpAndSettle();

      expect(controller.offset, 0);
      expect(parentTaps, 0);
      expect(harness.steps, <int>[1, 1, 1, 1]);
      expect(harness.haptics.ticks, 4);
      expect(harness.taps, isEmpty);

      // A new touch after all fingers lift works normally.
      await tester.tapAt(_pointAt(center, -90, 120));
      await _turn(tester, from: 0, by: -30);

      expect(harness.taps, <String>['menu']);
      expect(harness.steps, <int>[1, 1, 1, 1, -1, -1]);
      expect(controller.offset, 0);
      expect(parentTaps, 0);
    });

    testWidgets('a new touch drives the wheel after the first finger lifts', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());
      final Offset center = tester.getCenter(find.byType(ClickWheel));

      final TestGesture first = await tester.startGesture(_pointAt(center, 0));
      final TestGesture second = await tester.startGesture(
        _pointAt(center, 180),
      );
      // The first finger lifts without moving: a tap on the next zone.
      await first.up();
      expect(harness.taps, <String>['next']);

      // The second finger was never the primary, so it still does nothing.
      for (int degrees = 1; degrees <= 60; degrees++) {
        await second.moveTo(_pointAt(center, 180 + degrees.toDouble()));
      }
      expect(harness.steps, isEmpty);

      // A third finger becomes the primary while the second is still down.
      final TestGesture third = await tester.startGesture(_pointAt(center, 0));
      for (int degrees = 1; degrees <= 30; degrees++) {
        await third.moveTo(_pointAt(center, degrees.toDouble()));
      }
      await third.up();
      await second.up();

      expect(harness.steps, <int>[1, 1]);
      expect(harness.haptics.ticks, 2);
      expect(harness.taps, <String>['next']);
    });

    testWidgets('a cancelled touch stops stepping', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());
      final Offset center = tester.getCenter(find.byType(ClickWheel));

      final TestGesture gesture = await tester.startGesture(
        _pointAt(center, 0),
      );
      for (int degrees = 1; degrees <= 30; degrees++) {
        await gesture.moveTo(_pointAt(center, degrees.toDouble()));
      }
      expect(harness.steps, <int>[1, 1]);
      await gesture.cancel();

      expect(harness.steps, <int>[1, 1]);
      expect(harness.haptics.ticks, 2);
      expect(harness.taps, isEmpty);
    });

    testWidgets('losing the arena gives no steps, ticks or taps', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      // A child that claims every touch first, so the wheel is rejected.
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: wheel(
              harness,
              child: RawGestureDetector(
                behavior: HitTestBehavior.opaque,
                gestures: <Type, GestureRecognizerFactory<GestureRecognizer>>{
                  EagerGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                        EagerGestureRecognizer
                      >(EagerGestureRecognizer.new, (_) {}),
                },
              ),
            ),
          ),
        ),
      );
      final Offset center = tester.getCenter(find.byType(ClickWheel));

      await _turn(tester, from: 0, by: 90);
      await tester.tapAt(_pointAt(center, -90, 120));
      await tester.tapAt(center);

      expect(harness.steps, isEmpty);
      expect(harness.haptics.ticks, 0);
      expect(harness.taps, isEmpty);
    });
  });

  group('holding MENU', () {
    const Duration hold = ClickWheel.defaultHoldDuration;

    Future<TestGesture> pressDown(WidgetTester tester) => tester.startGesture(
      _pointAt(tester.getCenter(find.byType(ClickWheel)), -90),
    );

    testWidgets('calls onMenuHold, ticks once, and ends the touch', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness()..menuHoldResult = true;
      await tester.pumpWidget(harness.build());
      final Offset center = tester.getCenter(find.byType(ClickWheel));

      final TestGesture gesture = await pressDown(tester);
      await tester.pump(hold);
      expect(harness.taps, <String>['menuHold']);
      expect(harness.haptics.ticks, 1);

      // Neither turning nor letting go does anything more.
      for (int degrees = -90; degrees <= 90; degrees += 5) {
        await gesture.moveTo(_pointAt(center, degrees.toDouble()));
      }
      await gesture.up();
      expect(harness.steps, isEmpty);
      expect(harness.taps, <String>['menuHold']);
      expect(harness.haptics.ticks, 1);
    });

    testWidgets('a short press, or a hold nothing takes, is a press', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness()..menuHoldResult = false;
      await tester.pumpWidget(harness.build());

      TestGesture gesture = await pressDown(tester);
      await tester.pump(hold ~/ 2);
      await gesture.up();
      expect(harness.taps, <String>['menu']);

      harness.taps.clear();
      gesture = await pressDown(tester);
      await tester.pump(hold * 2);
      await gesture.up();
      expect(harness.taps, <String>['menuHold', 'menu']);
      expect(harness.haptics.ticks, 0);
    });

    testWidgets('a turn that starts on MENU is not a hold', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness()..menuHoldResult = true;
      await tester.pumpWidget(harness.build());
      final Offset center = tester.getCenter(find.byType(ClickWheel));

      final TestGesture gesture = await pressDown(tester);
      for (int degrees = -90; degrees <= -45; degrees += 5) {
        await gesture.moveTo(_pointAt(center, degrees.toDouble()));
      }
      await tester.pump(hold * 2);
      await gesture.up();

      expect(harness.taps, isEmpty);
      expect(harness.total, greaterThan(0));
    });

    testWidgets('a screen reader has it as a long press and as a named '
        'action', (WidgetTester tester) async {
      final SemanticsHandle semantics = tester.ensureSemantics();
      final _Harness harness = _Harness()..menuHoldResult = true;
      await tester.pumpWidget(harness.build());

      final FinderBase<SemanticsNode> menu = find.semantics.byLabel('Menu');
      tester.semantics.longPress(menu);
      expect(harness.taps, <String>['menuHold']);

      tester.semantics.customAction(
        menu,
        const CustomSemanticsAction(label: 'Main Menu'),
      );
      expect(harness.taps, <String>['menuHold', 'menuHold']);
      expect(harness.haptics.ticks, 0);
      semantics.dispose();
    });
  });

  group('holding the center button', () {
    const Duration hold = ClickWheel.defaultHoldDuration;

    Future<TestGesture> pressDown(WidgetTester tester) =>
        tester.startGesture(tester.getCenter(find.byType(ClickWheel)));

    testWidgets('calls onCenterHold, ticks once, and is not also a press', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness()..holdResult = true;
      await tester.pumpWidget(harness.build());

      final TestGesture gesture = await pressDown(tester);
      await tester.pump(hold - const Duration(milliseconds: 1));
      expect(harness.taps, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(harness.taps, <String>['hold']);
      expect(harness.haptics.ticks, 1);

      await tester.pump(const Duration(seconds: 2));
      await gesture.up();
      expect(harness.taps, <String>['hold']);
      expect(harness.haptics.ticks, 1);
    });

    testWidgets('a short press is a press, not a hold', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness()..holdResult = true;
      await tester.pumpWidget(harness.build());

      final TestGesture gesture = await pressDown(tester);
      await tester.pump(hold ~/ 2);
      await gesture.up();
      await tester.pump(hold * 2);

      expect(harness.taps, <String>['center']);
      expect(harness.haptics.ticks, 0);
    });

    testWidgets('a hold nothing takes is a press when the finger lifts', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness()..holdResult = false;
      await tester.pumpWidget(harness.build());

      final TestGesture gesture = await pressDown(tester);
      await tester.pump(hold * 2);
      expect(harness.taps, <String>['hold']);
      await gesture.up();

      expect(harness.taps, <String>['hold', 'center']);
      expect(harness.haptics.ticks, 0);
    });

    testWidgets('without onCenterHold, a long press is a press', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());

      final TestGesture gesture = await pressDown(tester);
      await tester.pump(hold * 2);
      await gesture.up();

      expect(harness.taps, <String>['center']);
    });

    testWidgets('a finger that slides off is neither a press nor a hold', (
      WidgetTester tester,
    ) async {
      final _Harness harness = _Harness()..holdResult = true;
      await tester.pumpWidget(harness.build());

      final TestGesture gesture = await pressDown(tester);
      await gesture.moveBy(const Offset(0, kTouchSlop + 5));
      await tester.pump(hold * 2);
      await gesture.up();

      expect(harness.taps, isEmpty);
    });

    testWidgets('holding the ring is not a hold', (WidgetTester tester) async {
      final _Harness harness = _Harness()..holdResult = true;
      await tester.pumpWidget(harness.build());

      final Offset center = tester.getCenter(find.byType(ClickWheel));
      final TestGesture gesture = await tester.startGesture(
        _pointAt(center, -90),
      );
      await tester.pump(hold * 2);
      await gesture.up();

      expect(harness.taps, <String>['menu']);
    });

    testWidgets('a screen reader long press on Select is a hold', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      final _Harness harness = _Harness()..holdResult = true;
      await tester.pumpWidget(harness.build());

      tester.semantics.longPress(find.semantics.byLabel('Select'));

      expect(harness.taps, <String>['hold']);
      expect(harness.haptics.ticks, 0);
      handle.dispose();
    });

    testWidgets('a screen reader long press that holds nothing is a press', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      final _Harness harness = _Harness()..holdResult = false;
      await tester.pumpWidget(harness.build());

      tester.semantics.longPress(find.semantics.byLabel('Select'));

      expect(harness.taps, <String>['hold', 'center']);
      expect(harness.haptics.ticks, 0);
      handle.dispose();
    });
  });

  testWidgets('shows a debug ring by default', (WidgetTester tester) async {
    await tester.pumpWidget(_Harness().build());

    expect(find.text('MENU'), findsOneWidget);
  });

  group('semantics', () {
    testWidgets('labels the five buttons and hides the look', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await tester.pumpWidget(_Harness().build());

      for (final String label in <String>[
        'Menu',
        'Previous',
        'Next',
        'Play/Pause',
        'Select',
      ]) {
        expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
      }
      // The debug ring's text labels are not read out twice.
      expect(find.bySemanticsLabel('MENU'), findsNothing);
      handle.dispose();
    });

    testWidgets('places each label over its button', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await tester.pumpWidget(_Harness().build());
      final Offset center = tester.getCenter(find.byType(ClickWheel));
      Offset at(String label) => tester.getCenter(find.bySemanticsLabel(label));

      // Ring middle: (150 + 150 * 0.38) / 2 = 103.5 from the center.
      expect(
        at('Menu'),
        offsetMoreOrLessEquals(center + const Offset(0, -103.5)),
      );
      expect(
        at('Next'),
        offsetMoreOrLessEquals(center + const Offset(103.5, 0)),
      );
      expect(
        at('Play/Pause'),
        offsetMoreOrLessEquals(center + const Offset(0, 103.5)),
      );
      expect(
        at('Previous'),
        offsetMoreOrLessEquals(center + const Offset(-103.5, 0)),
      );
      expect(at('Select'), offsetMoreOrLessEquals(center));
      handle.dispose();
    });

    testWidgets('a screen reader tap calls the button callback', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());

      for (final String label in <String>[
        'Menu',
        'Previous',
        'Next',
        'Play/Pause',
        'Select',
      ]) {
        tester.semantics.tap(find.semantics.byLabel(label));
      }

      expect(harness.taps, <String>[
        'menu',
        'previous',
        'next',
        'playPause',
        'center',
      ]);
      expect(harness.haptics.ticks, 0);
      handle.dispose();
    });

    testWidgets('the wheel is adjustable: increase and decrease step it', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());

      final SemanticsFinder wheel = find.semantics.byLabel('Click wheel');
      expect(
        wheel.evaluate().single.getSemanticsData().hasAction(
          SemanticsAction.increase,
        ),
        isTrue,
      );
      tester.semantics.increase(wheel);
      tester.semantics.increase(wheel);
      tester.semantics.decrease(wheel);

      expect(harness.steps, <int>[1, 1, -1]);
      // Like a screen reader tap, an adjustment plays no tick.
      expect(harness.haptics.ticks, 0);
      handle.dispose();
    });

    testWidgets('the wheel reads its value', (WidgetTester tester) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox.square(
              dimension: 300,
              child: ClickWheel(
                onStep: (int direction) => true,
                semanticsValue: const WheelSemanticsValue(
                  'Music',
                  increased: 'Podcasts',
                ),
              ),
            ),
          ),
        ),
      );

      SemanticsNode node() =>
          find.semantics.byLabel('Click wheel').evaluate().single;
      expect(node().value, 'Music');
      expect(node().increasedValue, 'Podcasts');
      // Nothing above: a decrease keeps the value.
      expect(node().decreasedValue, 'Music');

      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox.square(
              dimension: 300,
              child: ClickWheel(semanticsValue: WheelSemanticsValue('Music')),
            ),
          ),
        ),
      );
      // Without onStep, there is nothing to adjust.
      expect(node().value, 'Music');
      expect(
        node().getSemanticsData().hasAction(SemanticsAction.increase),
        isFalse,
      );
      handle.dispose();
    });

    testWidgets('touches over the labels still reach the wheel', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      final _Harness harness = _Harness();
      await tester.pumpWidget(harness.build());
      final Offset center = tester.getCenter(find.byType(ClickWheel));

      await tester.tapAt(center + const Offset(0, -103.5));
      await tester.tapAt(center);

      expect(harness.taps, <String>['menu', 'center']);
      handle.dispose();
    });
  });
}
