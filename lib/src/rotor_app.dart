import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/wheel_debug_screen.dart';

/// The root widget of Rotor.
class RotorApp extends StatelessWidget {
  const RotorApp({super.key});

  static const Color _background = Color(0xFFFFFFFF);

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      title: 'Rotor',
      color: _background,
      debugShowCheckedModeBanner: false,
      builder: (BuildContext context, Widget? child) =>
          const PlaceholderScreen(),
    );
  }
}

/// A screen shown until the real interface exists, with a click wheel to try.
class PlaceholderScreen extends StatelessWidget {
  const PlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: RotorApp._background,
      child: WheelDebugScreen(),
    );
  }
}
