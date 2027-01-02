import 'package:flutter/widgets.dart';

/// The one slide that screens and parts of them change with: the new one
/// comes in from the right as the old one goes out to the left.
abstract final class SideSlide {
  /// How long it takes.
  static const Duration duration = Duration(milliseconds: 200);

  static const Curve curve = Curves.easeOut;

  /// Moves [child] sideways along [animation], from [begin] to [end], counted
  /// in its own width to the right of its place.
  static Widget move(
    Animation<double> animation, {
    required double begin,
    required double end,
    required Widget child,
  }) => SlideTransition(
    position: animation.drive(
      Tween<Offset>(
        begin: Offset(begin, 0),
        end: Offset(end, 0),
      ).chain(CurveTween(curve: curve)),
    ),
    child: child,
  );
}
