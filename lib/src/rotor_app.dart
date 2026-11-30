import 'package:flutter/widgets.dart';

import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/placeholder_screen.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The root widget of Rotor.
class RotorApp extends StatelessWidget {
  const RotorApp({
    this.theme = RotorTheme.classic,
    this.layout = DeviceLayout.classic,
    this.home = const PlaceholderScreen(),
    super.key,
  });

  /// The look of the app. Widgets below read it with [RotorTheme.of].
  final RotorTheme theme;

  /// Where the screen and wheel sit. Widgets below read it with
  /// [DeviceLayout.of].
  final DeviceLayout layout;

  /// The whole device shown at startup.
  final Widget home;

  @override
  Widget build(BuildContext context) {
    return RotorThemeScope(
      theme: theme,
      child: DeviceLayoutScope(
        layout: layout,
        child: WidgetsApp(
          title: 'Rotor',
          color: theme.screenBackground,
          debugShowCheckedModeBanner: false,
          builder: (BuildContext context, Widget? child) =>
              DefaultTextStyle(style: theme.listTextStyle, child: home),
        ),
      ),
    );
  }
}
