import 'package:flutter/widgets.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The parts every screen shares: the screen background and the title bar
/// with [title], above [child].
class ScreenPage extends StatelessWidget {
  const ScreenPage({
    required this.title,
    required this.child,
    this.longTitle,
    super.key,
  });

  /// Shown in the title bar.
  final String title;

  /// Shown in the title bar in place of [title] when it fits whole, or
  /// null. See [TitleBar.longTitle].
  final String? longTitle;

  /// Fills the screen below the title bar.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    // Opaque, so a screen sliding over another hides it.
    return ColoredBox(
      color: theme.screenBackground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TitleBar(title: title, longTitle: longTitle),
          Expanded(child: child),
        ],
      ),
    );
  }
}
