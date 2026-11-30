import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/battery/battery.dart';
import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/device_frame.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';

import '../support/fake_battery.dart';
import '../support/fake_haptics.dart';
import '../support/fake_playback.dart';
import '../support/golden_comparator.dart';
import '../support/phones.dart';

/// The device with a track playing and the battery at 73%, so the title bar
/// shows both its icons.
Widget _app(FakeHaptics haptics) => RotorApp(
  haptics: haptics,
  playback: FakePlayback()
    ..report(
      const PlayerState(
        trackUri: 'spotify:track:drive',
        trackName: 'Midnight Drive',
        artistName: 'The Placeholders',
        albumName: 'Night Routes',
        position: Duration.zero,
        duration: Duration(minutes: 3),
        isPaused: false,
      ),
    ),
  battery: FakeBatterySource(const BatteryReading(level: 73)),
);

void main() {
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
      final Rect rows = tester.getRect(find.byKey(ListScreen.rowsKey));

      expect(screen.overlaps(wheel), isFalse);
      expect(screen.bottom, lessThan(wheel.top));
      for (final Rect part in <Rect>[screen, wheel]) {
        expect(safe.expandToInclude(part), safe, reason: '$part');
        expect(body.expandToInclude(part), body, reason: '$part');
      }
      for (final Rect inside in <Rect>[title, rows]) {
        expect(screen.expandToInclude(inside), screen, reason: '$inside');
      }
      expect(title.overlaps(rows), isFalse);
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
          // Shows the battery once it's read.
          await tester.pump();

          await expectLater(
            find.byType(RotorApp),
            matchesGoldenFile('goldens/classic_device_$file.png'),
          );
        },
      );
    }

    testWidgets(
      'Classic device idle on an iPhone 17 Pro',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        // As on first launch or in the Simulator: nothing loaded and no
        // battery, so both sides of the title bar are empty.
        usePhone(tester, iPhone17Pro, devicePixelRatio: 2);
        await tester.pumpWidget(RotorApp(haptics: FakeHaptics()));
        await tester.pump();

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile(
            'goldens/classic_device_idle_iphone_17_pro_402x874.png',
          ),
        );
      },
    );

    testWidgets(
      'Classic device on an Android tablet',
      skip: !kGoldensSupported,
      tags: kGoldenTag,
      (WidgetTester tester) async {
        usePhone(tester, androidTablet, devicePixelRatio: 1);
        await tester.pumpWidget(_app(FakeHaptics()));
        await tester.pump();

        await expectLater(
          find.byType(RotorApp),
          matchesGoldenFile('goldens/classic_device_tablet_800x1280.png'),
        );
      },
    );
  });
}
