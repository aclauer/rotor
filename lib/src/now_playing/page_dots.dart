import 'package:flutter/widgets.dart';

import 'package:rotor/src/theme/rotor_theme.dart';

/// A row of small dots, one per page of a screen, with the page shown
/// filled, so the user can tell there are more.
class PageDots extends StatelessWidget {
  const PageDots({required this.count, required this.index, super.key});

  /// How many pages there are.
  final int count;

  /// The page shown, from 0.
  final int index;

  /// The height of the strip the dots are in.
  static const double height = 14;

  static const double _size = 5;

  /// How strong the dots of the other pages are.
  static const double _otherOpacity = 0.35;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final Color color = theme.statusIconColor;
    return Semantics(
      label: 'Page ${index + 1} of $count',
      child: Container(
        height: height,
        color: theme.screenBackground,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            for (int i = 0; i < count; i++)
              Container(
                width: _size,
                height: _size,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i == index
                      ? color
                      : color.withValues(alpha: _otherOpacity),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
