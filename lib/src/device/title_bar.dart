import 'package:flutter/widgets.dart';

import 'package:rotor/src/theme/rotor_theme.dart';

/// The bar across the top of the screen, with the screen's title centered.
class TitleBar extends StatelessWidget {
  const TitleBar({required this.title, super.key});

  /// The name of the current screen.
  final String title;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    return SizedBox(
      height: theme.titleBarHeight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: theme.titleBarGradient,
          border: Border(bottom: BorderSide(color: theme.titleBarDividerColor)),
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              // The bar has a fixed height, so its text doesn't grow with
              // the text size setting.
              textScaler: TextScaler.noScaling,
              style: theme.titleTextStyle,
            ),
          ),
        ),
      ),
    );
  }
}
