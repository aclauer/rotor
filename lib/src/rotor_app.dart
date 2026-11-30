import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/wheel_debug_screen.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The root widget of Rotor.
class RotorApp extends StatelessWidget {
  const RotorApp({this.theme = RotorTheme.classic, super.key});

  /// The look of the app. Widgets below read it with [RotorTheme.of].
  final RotorTheme theme;

  @override
  Widget build(BuildContext context) {
    return RotorThemeScope(
      theme: theme,
      child: WidgetsApp(
        title: 'Rotor',
        color: theme.screenBackground,
        debugShowCheckedModeBanner: false,
        builder: (BuildContext context, Widget? child) => DefaultTextStyle(
          style: theme.listTextStyle,
          child: const PlaceholderScreen(),
        ),
      ),
    );
  }
}

/// A screen shown until the real interface exists, with a click wheel to try.
class PlaceholderScreen extends StatelessWidget {
  const PlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: RotorTheme.of(context).screenBackground,
      child: const WheelDebugScreen(),
    );
  }
}
