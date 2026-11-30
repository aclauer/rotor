import 'package:flutter/widgets.dart';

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

/// A blank screen shown until the real interface exists.
class PlaceholderScreen extends StatelessWidget {
  const PlaceholderScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: RotorApp._background,
      child: SizedBox.expand(),
    );
  }
}
