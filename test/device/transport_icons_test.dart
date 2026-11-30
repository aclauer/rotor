import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/device/transport_icons.dart';
import 'package:rotor/src/device/wheel_face.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

void main() {
  group('transportIconPath', () {
    for (final TransportIcon icon in TransportIcon.values) {
      test('$icon is centered and scaled', () {
        const Offset center = Offset(50, 40);
        final Rect bounds = transportIconPath(
          icon,
          center: center,
          scale: 2,
        ).getBounds();

        expect(bounds.center.dx, closeTo(center.dx, 0.001));
        expect(bounds.center.dy, closeTo(center.dy, 0.001));
        expect(bounds.width, closeTo(transportIconWidth(icon) * 2, 0.001));
        expect(bounds.height, closeTo(kTransportIconHeight * 2, 0.001));
      });
    }

    test('next has its bar on the right and previous on the left', () {
      final Path next = transportIconPath(
        TransportIcon.next,
        center: Offset.zero,
      );
      final Path previous = transportIconPath(
        TransportIcon.previous,
        center: Offset.zero,
      );

      // The bar spans the full height at the outer edge.
      expect(next.contains(const Offset(7, -5.5)), isTrue);
      expect(previous.contains(const Offset(-7, -5.5)), isTrue);
      // The triangles' tips point the other way, so these corners are empty.
      expect(next.contains(const Offset(-6, -5.5)), isFalse);
      expect(previous.contains(const Offset(6, -5.5)), isFalse);
    });

    test('play/pause is a triangle, then two bars with a gap', () {
      final Path icon = transportIconPath(
        TransportIcon.playPause,
        center: Offset.zero,
      );
      const double left = -18.6 / 2;

      expect(icon.contains(const Offset(left + 1, 0)), isTrue);
      expect(icon.contains(const Offset(left + 12, -5.5)), isTrue);
      expect(icon.contains(const Offset(left + 14.8, 0)), isFalse);
      expect(icon.contains(const Offset(left + 17, 5.5)), isTrue);
    });
  });

  testWidgets('WheelFace prints MENU and paints icons in theme colors', (
    WidgetTester tester,
  ) async {
    const Color red = Color(0xFFFF0000);
    await tester.pumpWidget(
      RotorThemeScope(
        theme: RotorTheme.classic.copyWith(wheelIconColor: red),
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox.square(dimension: 224, child: WheelFace()),
          ),
        ),
      ),
    );

    // At the mockup's 112 pt radius, MENU is the theme's size.
    final Text menu = tester.widget(find.text('MENU'));
    expect(menu.style!.fontSize, RotorTheme.classic.wheelLabelStyle.fontSize);
    expect(menu.style!.color, RotorTheme.classic.wheelLabelStyle.color);
    final CustomPaint paint = tester.widget(
      find.descendant(
        of: find.byType(WheelFace),
        matching: find.byType(CustomPaint),
      ),
    );
    final TransportIconsPainter painter =
        paint.painter! as TransportIconsPainter;
    expect(painter.color, red);
    expect(painter.radius, 112);
  });

  testWidgets('WheelFace scales MENU with the wheel and ignores text size', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(2)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox.square(dimension: 448, child: WheelFace()),
          ),
        ),
      ),
    );

    final Text menu = tester.widget(find.text('MENU'));
    expect(
      menu.style!.fontSize,
      RotorTheme.classic.wheelLabelStyle.fontSize! * 2,
    );
    expect(
      menu.style!.letterSpacing,
      RotorTheme.classic.wheelLabelStyle.letterSpacing! * 2,
    );
    expect(menu.textScaler, TextScaler.noScaling);
  });

  testWidgets('WheelFace draws the center button from the layout', (
    WidgetTester tester,
  ) async {
    Future<double> buttonWidth(DeviceLayout layout) async {
      await tester.pumpWidget(
        DeviceLayoutScope(
          layout: layout,
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox.square(dimension: 200, child: WheelFace()),
            ),
          ),
        ),
      );
      return tester
          .getSize(
            find.descendant(
              of: find.byType(Center).last,
              matching: find.byType(SizedBox),
            ),
          )
          .width;
    }

    expect(await buttonWidth(DeviceLayout.classic), closeTo(200 * 0.38, 0.001));
    expect(
      await buttonWidth(
        DeviceLayout.classic.copyWith(centerButtonFraction: 0.3),
      ),
      closeTo(200 * 0.3, 0.001),
    );
  });
}
