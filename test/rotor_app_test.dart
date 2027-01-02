import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/device_frame.dart';
import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/rotor_app.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

void main() {
  testWidgets('RotorApp shows the main menu in the device with a click wheel', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const RotorApp());

    expect(find.byType(ListScreen), findsOneWidget);
    expect(find.text('Rotor'), findsOneWidget);
    expect(find.text('Music'), findsOneWidget);
    expect(find.byType(DeviceFrame), findsOneWidget);
    expect(find.byType(ClickWheel), findsOneWidget);
  });

  testWidgets('RotorApp provides the Classic theme and layout by default', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const RotorApp());

    final BuildContext context = tester.element(find.byType(ListScreen));
    expect(RotorTheme.maybeOf(context), RotorTheme.classic);
    expect(DeviceLayout.of(context), DeviceLayout.classic);
    expect(
      DefaultTextStyle.of(context).style.fontFamily,
      RotorFonts.sourceSans3,
    );
  });

  testWidgets('RotorApp provides the theme it is given', (
    WidgetTester tester,
  ) async {
    const Color black = Color(0xFF000000);
    final RotorTheme dark = RotorTheme.classic.copyWith(
      screenBackground: black,
    );

    await tester.pumpWidget(RotorApp(theme: dark));

    final BuildContext context = tester.element(find.byType(ListScreen));
    expect(RotorTheme.of(context), dark);
    final ColoredBox screen = tester.widget(
      find
          .descendant(
            of: find.byType(ScreenFrame),
            matching: find.byType(ColoredBox),
          )
          .first,
    );
    expect(screen.color, black);
  });

  testWidgets('RotorApp provides the layout it is given', (
    WidgetTester tester,
  ) async {
    final DeviceLayout small = DeviceLayout.classic.copyWith(
      wheelWidthFraction: 0.5,
      centerButtonFraction: 0.3,
    );

    await tester.pumpWidget(RotorApp(layout: small));

    final BuildContext context = tester.element(find.byType(ListScreen));
    expect(DeviceLayout.of(context), small);
    final ClickWheel wheel = tester.widget(find.byType(ClickWheel));
    expect(wheel.centerButtonFraction, 0.3);
  });

  testWidgets('RotorApp draws the menu once a zero-size window gets a size', (
    WidgetTester tester,
  ) async {
    // On iOS the first frames can come before the window has a size.
    tester.view.physicalSize = Size.zero;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const RotorApp());
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(1206, 2622);
    tester.view.devicePixelRatio = 3;
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Music'), findsOneWidget);
    expect(tester.getSize(find.byType(ListScreen)).height, greaterThan(400));
  });

  testWidgets('RotorApp opens Now Playing once when asked from outside', (
    WidgetTester tester,
  ) async {
    final StreamController<void> requests = StreamController<void>()
      // Before the app is up, like the tap that launches it.
      ..add(null);
    addTearDown(requests.close);
    await tester.pumpWidget(RotorApp(nowPlayingRequests: requests.stream));
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen), findsOneWidget);

    requests.add(null);
    await tester.pumpAndSettle();
    expect(find.byType(NowPlayingScreen, skipOffstage: false), findsOneWidget);
  });
}
