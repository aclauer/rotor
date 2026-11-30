import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/device_frame.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/placeholder_screen.dart';
import 'package:rotor/src/rotor_app.dart';

import '../support/fake_haptics.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';

Widget _app(FakeHaptics haptics) =>
    RotorApp(home: PlaceholderScreen(haptics: haptics));

void main() {
  testWidgets('the placeholder counts steps and shows the last button', (
    WidgetTester tester,
  ) async {
    usePhone(tester, iPhone17Pro);
    final FakeHaptics haptics = FakeHaptics();
    await tester.pumpWidget(_app(haptics));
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

    await tester.tapAt(center);
    await tester.pump();
    expect(find.text('Button: center'), findsOneWidget);
  });

  testWidgets('the screen and the wheel sit where the layout says', (
    WidgetTester tester,
  ) async {
    usePhone(tester, iPhone17Pro);
    await tester.pumpWidget(_app(FakeHaptics()));

    final Rect wheel = tester.getRect(find.byType(ClickWheel));
    expect(wheel.width, closeTo(236, 0.5));
    expect(wheel.center.dx, closeTo(201, 0.001));
    expect(wheel.bottom, closeTo(874 - 34 - 28, 0.001));
    final Rect screen = tester.getRect(find.byType(ScreenFrame));
    expect(screen, Rect.fromLTRB(24, 74, 378, wheel.top - 32));
    expect(
      tester.getRect(find.byKey(DeviceFrame.bodyKey)),
      Offset.zero & iPhone17Pro.size,
    );
  });

  for (final Phone phone in allSizes) {
    testWidgets('${phone.name}: nothing overlaps or leaves the safe area', (
      WidgetTester tester,
    ) async {
      usePhone(tester, phone);
      await tester.pumpWidget(_app(FakeHaptics()));
      final Rect safe = phone.padding.deflateRect(Offset.zero & phone.size);
      final Rect body = tester.getRect(find.byKey(DeviceFrame.bodyKey));
      final Rect screen = tester.getRect(find.byType(ScreenFrame));
      final Rect wheel = tester.getRect(find.byType(ClickWheel));
      final Rect title = tester.getRect(find.byType(TitleBar));
      final Rect steps = tester.getRect(find.byKey(const Key('wheel-steps')));

      expect(screen.overlaps(wheel), isFalse);
      expect(screen.bottom, lessThan(wheel.top));
      for (final Rect part in <Rect>[screen, wheel]) {
        expect(safe.expandToInclude(part), safe, reason: '$part');
        expect(body.expandToInclude(part), body, reason: '$part');
      }
      for (final Rect inside in <Rect>[title, steps]) {
        expect(screen.expandToInclude(inside), screen, reason: '$inside');
      }
      expect(title.overlaps(steps), isFalse);
      expect(wheel.width, wheel.height);
      expect(wheel.width, greaterThan(150));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a tablet centers a rounded body on the backdrop', (
    WidgetTester tester,
  ) async {
    usePhone(tester, androidTablet, devicePixelRatio: 2);
    await tester.pumpWidget(_app(FakeHaptics()));

    final Rect body = tester.getRect(find.byKey(DeviceFrame.bodyKey));
    expect(body.center.dx, closeTo(400, 0.001));
    expect(body.width, closeTo(body.height * 0.6, 0.001));
    final DecoratedBox box = tester.widget(find.byKey(DeviceFrame.bodyKey));
    expect((box.decoration as BoxDecoration).borderRadius, isNotNull);
  });

  group('golden', () {
    useThresholdGoldenComparator();

    for (final (Phone phone, String file) in <(Phone, String)>[
      (narrowPhone, 'narrow_320x568'),
      (smallPhone, 'small_375x667'),
      (iPhone17Pro, 'iphone_17_pro_402x874'),
      (largePhone, 'large_440x956'),
    ]) {
      testWidgets(
        'Classic device on a ${phone.name}',
        skip: !kGoldensSupported,
        tags: kGoldenTag,
        (WidgetTester tester) async {
          usePhone(tester, phone, devicePixelRatio: 2);
          await tester.pumpWidget(_app(FakeHaptics()));

          await expectLater(
            find.byType(RotorApp),
            matchesGoldenFile('goldens/classic_device_$file.png'),
          );
        },
      );
    }

    testWidgets(
      'Classic device on an Android tablet',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        usePhone(tester, androidTablet, devicePixelRatio: 1);
        await tester.pumpWidget(_app(FakeHaptics()));

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/classic_device_tablet_800x1280.png'),
        );
      },
    );
  });
}
