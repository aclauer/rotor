import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/device_layout.dart';

import '../support/phones.dart';

void main() {
  const DeviceLayout layout = DeviceLayout.classic;

  test('an iPhone 17 Pro gets the 236 pt wheel, 28 pt above the safe area', () {
    final DeviceGeometry g = layout.resolve(
      iPhone17Pro.size,
      iPhone17Pro.padding,
    );

    expect(g.letterboxed, isFalse);
    expect(g.body, Offset.zero & iPhone17Pro.size);
    expect(g.wheel.width, closeTo((402 - 2 * 24) * 2 / 3, 0.001));
    expect(g.wheel.width, closeTo(236, 0.5));
    expect(g.wheel.height, g.wheel.width);
    expect(g.wheel.center.dx, closeTo(201, 0.001));
    expect(g.wheel.bottom, closeTo(874 - 34 - 28, 0.001));
    expect(g.screen.left, 24);
    expect(g.screen.right, 402 - 24);
    expect(g.screen.top, 62 + 12);
    expect(g.screen.bottom, closeTo(g.wheel.top - 32, 0.001));
  });

  for (final Phone phone in allSizes) {
    test('${phone.name}: the parts fit without overlapping', () {
      final DeviceGeometry g = layout.resolve(phone.size, phone.padding);
      final Rect safe = phone.padding.deflateRect(Offset.zero & phone.size);

      expect(g.wheel.width, greaterThan(0));
      expect(g.screen.height, greaterThanOrEqualTo(layout.minScreenHeight));
      expect(g.screen.bottom, lessThanOrEqualTo(g.wheel.top));
      expect(g.screen.overlaps(g.wheel), isFalse);
      for (final Rect part in <Rect>[g.screen, g.wheel]) {
        expect(g.body.expandToInclude(part), g.body, reason: '$part');
        expect(safe.expandToInclude(part), safe, reason: '$part');
      }
    });
  }

  test('a wide window centers a body of the maximum aspect ratio', () {
    for (final Phone wide in <Phone>[androidTablet, androidTabletLandscape]) {
      final DeviceGeometry g = layout.resolve(wide.size, wide.padding);
      final Rect safe = wide.padding.deflateRect(Offset.zero & wide.size);

      expect(g.letterboxed, isTrue);
      expect(g.body.height, safe.height - 2 * 16);
      expect(g.body.width, closeTo(g.body.height * 0.6, 0.001));
      expect(g.body.center.dx, closeTo(safe.center.dx, 0.001));
      expect(g.wheel.center.dx, closeTo(g.body.center.dx, 0.001));
      expect(g.wheel.bottom, closeTo(g.body.bottom - 28, 0.001));
    }
  });

  test('the wheel is centered under the screen with unequal side insets', () {
    final DeviceGeometry g = layout.resolve(
      const Size(412, 915),
      const EdgeInsets.only(left: 30, top: 24, bottom: 24),
    );

    expect(g.screen.left, 30 + 24);
    expect(g.screen.right, 412 - 24);
    expect(g.wheel.center.dx, closeTo(g.screen.center.dx, 0.5));
    expect(g.wheel.center.dx, isNot(closeTo(206, 1)));
  });

  test('diameters and wheel edges are whole points', () {
    for (final Phone phone in allSizes) {
      final DeviceGeometry g = layout.resolve(phone.size, phone.padding);

      expect(g.wheel.width, g.wheel.width.floorToDouble(), reason: phone.name);
      expect(g.wheel.left, g.wheel.left.floorToDouble(), reason: phone.name);
      expect(g.wheel.top, g.wheel.top.floorToDouble(), reason: phone.name);
    }
  });

  test('a short window shrinks the wheel to keep the minimum screen', () {
    final DeviceLayout tallScreen = layout.copyWith(minScreenHeight: 600);
    final DeviceGeometry g = tallScreen.resolve(
      iPhone17Pro.size,
      iPhone17Pro.padding,
    );

    expect(g.wheel.width, lessThan(236));
    expect(g.screen.height, closeTo(600, 0.001));
    expect(g.screen.overlaps(g.wheel), isFalse);
  });

  test('a tiny window never produces negative sizes', () {
    final DeviceGeometry g = layout.resolve(
      const Size(10, 10),
      EdgeInsets.zero,
    );

    expect(g.wheel.width, greaterThanOrEqualTo(0));
    expect(g.screen.width, greaterThanOrEqualTo(0));
    expect(g.screen.height, greaterThanOrEqualTo(0));
  });

  test('copyWith replaces one value and equality compares all', () {
    final DeviceLayout small = layout.copyWith(wheelWidthFraction: 0.5);

    expect(small.wheelWidthFraction, 0.5);
    expect(small, isNot(layout));
    expect(small.copyWith(wheelWidthFraction: 2 / 3), layout);
    expect(small.copyWith(wheelWidthFraction: 2 / 3).hashCode, layout.hashCode);
  });

  testWidgets('DeviceLayout.of reads the closest scope', (
    WidgetTester tester,
  ) async {
    final DeviceLayout noArt = layout.copyWith(showsArtPanel: false);
    late DeviceLayout outside;
    late DeviceLayout inside;
    await tester.pumpWidget(
      Builder(
        builder: (BuildContext context) {
          outside = DeviceLayout.of(context);
          return DeviceLayoutScope(
            layout: noArt,
            child: Builder(
              builder: (BuildContext context) {
                inside = DeviceLayout.of(context);
                return const SizedBox();
              },
            ),
          );
        },
      ),
    );

    expect(outside, DeviceLayout.classic);
    expect(inside, noArt);
  });
}
