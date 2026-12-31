import 'package:flutter/widgets.dart';

import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/screens/hold_hint.dart';
import 'package:rotor/src/settings/hold_hint_place.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The parts every screen shares: the screen background and the title bar
/// with [title], above [child].
///
/// Where holding the center button opens options, the title bar sometimes
/// says so for a moment ([HoldHint]), as it covers nothing else there.
class ScreenPage extends StatelessWidget {
  const ScreenPage({
    required this.title,
    required this.child,
    this.longTitle,
    this.holdHint,
    this.holdHintFor,
    super.key,
  });

  /// Shown in the title bar.
  final String title;

  /// Shown in the title bar in place of [title] when it fits whole, or
  /// null. See [TitleBar.longTitle].
  final String? longTitle;

  /// Which hint about holding the center button the screen may show now, or
  /// null while holding it does nothing.
  final HoldHintPlace? holdHint;

  /// What holding the button is about, such as the highlighted row: see
  /// [HoldHint.restsOn].
  final Object? holdHintFor;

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
          HoldHint(
            place: holdHint,
            restsOn: holdHintFor,
            builder: (BuildContext context, bool hints) => TitleBar(
              title: title,
              longTitle: longTitle,
              showsHoldHint: hints,
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}
