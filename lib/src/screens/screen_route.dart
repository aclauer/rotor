import 'package:flutter/widgets.dart';

import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_screen.dart';
import 'package:rotor/src/screens/clock_screen.dart';
import 'package:rotor/src/screens/empty_screen.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/stats/charts/chart_screen.dart';

/// The screen widget that shows [spec].
Widget screenFor(ScreenSpec spec) => switch (spec) {
  ListSpec() => ListScreen(spec: spec),
  EmptySpec() => EmptyScreen(spec: spec),
  ClockSpec() => ClockScreen(spec: spec),
  NowPlayingSpec() => NowPlayingScreen(startingUris: spec.startingUris),
  ChartSpec() => ChartScreen(spec: spec),
};

/// The route that opens [ScreenSpec] on the app's navigator: the new screen
/// slides in from the right, over the old one sliding out to the left, and
/// the other way round when it closes.
class ScreenRoute<T> extends PageRouteBuilder<T> {
  ScreenRoute(this.spec)
    : super(
        // No route name: Flutter parses route names as URLs, and screen
        // titles are free text, so they can't be used as names.
        transitionDuration: duration,
        reverseTransitionDuration: duration,
        pageBuilder: (
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
        ) => screenFor(spec),
        transitionsBuilder: slide,
      );

  /// What the route shows.
  final ScreenSpec spec;

  /// What the route returns when it closes without a result of its own,
  /// such as on MENU, or null. A screen that changes what it shows sets it
  /// to tell the screen below what it ended on.
  T? result;

  @override
  T? get currentResult => result;

  /// How long the slide takes.
  static const Duration duration = Duration(milliseconds: 200);

  /// The slide every screen opens and closes with, for routes to screens
  /// that aren't made from a [ScreenSpec].
  static Widget slide(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(1, 0),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOut)),
      child: SlideTransition(
        position: Tween<Offset>(begin: Offset.zero, end: const Offset(-1, 0))
            .animate(
              CurvedAnimation(
                parent: secondaryAnimation,
                curve: Curves.easeOut,
              ),
            ),
        child: child,
      ),
    );
  }
}
