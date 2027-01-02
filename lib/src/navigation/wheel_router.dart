import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';

/// Sends the click wheel's input to the screen on top.
///
/// The device shell owns one router and calls [step] and [select] from the
/// wheel. Screens receive the input by wrapping themselves in a
/// [WheelInput], which registers with the router together with its route.
/// Each event goes to the input whose route is current, so a screen that is
/// covered, or sliding out after a pop, gets nothing.
///
/// The router notifies its listeners when the current input or its
/// [WheelInput.semanticsValue] may have changed, after the frame, so the
/// shell can update the wheel's screen reader value.
class WheelRouter extends ChangeNotifier {
  final List<_WheelInputState> _inputs = <_WheelInputState>[];
  bool _notifyScheduled = false;

  /// Whether a finger is on the wheel, for a screen that must not change what
  /// a press does while one is under way. It turns true before the wheel acts
  /// on the touch, and notifies again for each further finger that lands.
  ValueListenable<bool> get isTouched => _isTouched;
  final _Touch _isTouched = _Touch();
  final Set<int> _pointers = <int>{};

  /// A finger landed on the wheel.
  void pointerDown(int pointer) {
    _pointers.add(pointer);
    _isTouched.land();
  }

  /// A finger lifted, or its touch was cancelled.
  void pointerUp(int pointer) {
    _pointers.remove(pointer);
    _isTouched.value = _pointers.isNotEmpty;
  }

  /// Forgets the fingers, for when their ends may never arrive.
  void forgetPointers() {
    _pointers.clear();
    _isTouched.value = false;
  }

  bool _disposed = false;

  /// The router from the closest [WheelRouterScope] above [context], or
  /// null.
  static WheelRouter? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WheelRouterScope>()?.router;

  _WheelInputState? get _current {
    for (final _WheelInputState input in _inputs.reversed) {
      if (input.isCurrent) {
        return input;
      }
    }
    return null;
  }

  /// Sends a wheel step to the current screen. Returns whether it did
  /// something, so the wheel ticks only then. With no screen, it returns
  /// false.
  bool step(int direction) => _current?.widget.onStep(direction) ?? false;

  /// Sends a screen reader's increase (+1) or decrease (-1) to the current
  /// screen's [WheelInput.onAdjust], or its [WheelInput.onStep] without one.
  bool adjust(int direction) {
    final WheelInput? input = _current?.widget;
    if (input == null) {
      return false;
    }
    return (input.onAdjust ?? input.onStep)(direction);
  }

  /// Sends a center button press to the current screen.
  void select() => _current?.widget.onSelect?.call();

  /// Sends a held center button to the current screen. Returns whether the
  /// screen did something with it; if not, the wheel treats letting go as
  /// an ordinary press.
  bool hold() => _current?.widget.onHold?.call() ?? false;

  /// Sends MENU to the current screen's [WheelInput.onMenu]. Returns whether
  /// the screen did something with it; if not, the shell goes back as usual.
  bool menu() => _current?.widget.onMenu?.call() ?? false;

  /// Sends ⏮ to the current screen's [WheelInput.onPrevious]. Returns
  /// whether the screen did something with it; if not, the shell plays the
  /// previous track as usual.
  bool previous() => _current?.widget.onPrevious?.call() ?? false;

  /// Sends ⏭ to the current screen's [WheelInput.onNext]. Returns whether
  /// the screen did something with it; if not, the shell skips to the next
  /// track as usual.
  bool next() => _current?.widget.onNext?.call() ?? false;

  /// What a screen reader calls ⏮ on the current screen, or null for the
  /// wheel's own label.
  String? get previousLabel => _current?.widget.previousLabel;

  /// What a screen reader calls ⏭ on the current screen, or null for the
  /// wheel's own label.
  String? get nextLabel => _current?.widget.nextLabel;

  /// The current screen's [WheelInput.semanticsValue].
  WheelSemanticsValue? get semanticsValue => _current?.widget.semanticsValue;

  void _add(_WheelInputState input) {
    _inputs.add(input);
    _changed();
  }

  void _remove(_WheelInputState input) {
    _inputs.remove(input);
    _changed();
  }

  // Inputs change while the tree builds, so listeners hear about it once,
  // after the frame.
  void _changed() {
    if (_notifyScheduled || _disposed) {
      return;
    }
    _notifyScheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        _notifyScheduled = false;
        if (!_disposed) {
          notifyListeners();
        }
      })
      ..ensureVisualUpdate();
  }

  @override
  void dispose() {
    _disposed = true;
    _isTouched.dispose();
    super.dispose();
  }
}

/// Whether the wheel is touched. Notifies for every finger that lands, also
/// when another one is on the wheel already.
class _Touch extends ValueNotifier<bool> {
  _Touch() : super(false);

  void land() {
    if (value) {
      notifyListeners();
    } else {
      value = true;
    }
  }
}

/// Provides a [WheelRouter] to the screens below it.
class WheelRouterScope extends InheritedWidget {
  const WheelRouterScope({
    required this.router,
    required super.child,
    super.key,
  });

  final WheelRouter router;

  @override
  bool updateShouldNotify(WheelRouterScope oldWidget) =>
      router != oldWidget.router;
}

/// Receives the click wheel's input while its route is the current one.
///
/// Wrap a screen in it. Without a [WheelRouterScope] above it, it does
/// nothing. The router it finds when it's first built is the one it uses
/// for its whole life. Outside a route, such as in a test, it counts as current.
class WheelInput extends StatefulWidget {
  const WheelInput({
    required this.onStep,
    required this.child,
    this.onAdjust,
    this.onSelect,
    this.onHold,
    this.onMenu,
    this.onPrevious,
    this.onNext,
    this.previousLabel,
    this.nextLabel,
    this.semanticsValue,
    super.key,
  });

  /// Called for each wheel step: +1 for clockwise, -1 for counter-clockwise.
  /// Returns whether it did something, such as move the highlight; the
  /// wheel ticks only then.
  final WheelStepCallback onStep;

  /// Called for a screen reader's increase (+1) or decrease (-1) instead of
  /// [onStep], such as to move exactly one row. Defaults to [onStep].
  final WheelStepCallback? onAdjust;

  /// Called when the center button is pressed.
  final VoidCallback? onSelect;

  /// Called when the center button is held. Returns whether it did
  /// something, such as open options for the highlighted row; if not,
  /// letting go calls [onSelect] as usual.
  final WheelHoldCallback? onHold;

  /// Called when MENU is pressed. Returns whether it did something, such as
  /// take a highlight away; if not, MENU goes back, as on every screen.
  final bool Function()? onMenu;

  /// Called when ⏮ is pressed. Returns whether it did something; if not,
  /// ⏮ goes to the previous track, as on every screen.
  final bool Function()? onPrevious;

  /// Called when ⏭ is pressed. Returns whether it did something; if not,
  /// ⏭ goes to the next track, as on every screen.
  final bool Function()? onNext;

  /// What a screen reader calls ⏮ while this screen is current, when it
  /// does something else than going to the previous track. Null keeps the
  /// wheel's own label.
  final String? previousLabel;

  /// What a screen reader calls ⏭ while this screen is current, when it
  /// does something else than going to the next track. Null keeps the
  /// wheel's own label.
  final String? nextLabel;

  /// What a screen reader reads as the wheel's value, such as the
  /// highlighted row.
  final WheelSemanticsValue? semanticsValue;

  final Widget child;

  @override
  State<WheelInput> createState() => _WheelInputState();
}

class _WheelInputState extends State<WheelInput> {
  WheelRouter? _router;
  bool _registered = false;
  ModalRoute<Object?>? _route;

  bool get isCurrent => _route?.isCurrent ?? true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Depending on the route rebuilds this when the route stops or starts
    // being current, which may change the wheel's screen reader value.
    _route = ModalRoute.of(context);
    if (!_registered) {
      // The router is fixed for the input's life, so it's looked up once.
      _registered = true;
      _router = WheelRouter.maybeOf(context);
      _router?._add(this);
    } else {
      _router?._changed();
    }
  }

  @override
  void didUpdateWidget(WheelInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.semanticsValue != widget.semanticsValue ||
        oldWidget.previousLabel != widget.previousLabel ||
        oldWidget.nextLabel != widget.nextLabel) {
      _router?._changed();
    }
  }

  @override
  void dispose() {
    _router?._remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
