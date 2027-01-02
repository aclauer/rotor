import 'package:flutter/widgets.dart';

/// The screens open on a [Navigator], in order. Give it to the navigator as
/// an observer.
class ScreenStack extends NavigatorObserver {
  final List<Route<Object?>> _routes = <Route<Object?>>[];

  /// The screen on top, or null before the first one is open.
  Route<Object?>? get top => _routes.lastOrNull;

  /// Whether a screen is open above the first one.
  bool get isDeep => _routes.length > 1;

  /// Closes every screen above the first one. The top one slides away as
  /// usual, over the first; those in between go at once, unseen. Whatever
  /// waits for a closed screen gets the answer it gets on MENU: none.
  void backToFirst() {
    final NavigatorState? navigator = this.navigator;
    if (navigator == null || !isDeep) {
      return;
    }
    _routes.sublist(1, _routes.length - 1).forEach(navigator.removeRoute);
    navigator.pop();
  }

  @override
  void didPush(Route<Object?> route, Route<Object?>? previousRoute) =>
      _routes.add(route);

  @override
  void didPop(Route<Object?> route, Route<Object?>? previousRoute) =>
      _routes.remove(route);

  @override
  void didRemove(Route<Object?> route, Route<Object?>? previousRoute) =>
      _routes.remove(route);

  @override
  void didReplace({Route<Object?>? newRoute, Route<Object?>? oldRoute}) {
    final int at = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (at >= 0 && newRoute != null) {
      _routes[at] = newRoute;
    }
  }
}
