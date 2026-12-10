import 'dart:async';

import 'package:flutter/widgets.dart';

/// Whether the screen is lit, like the iPod's backlight.
///
/// The screen stays lit for [timeout] after the last input, then dims. A
/// null [timeout] keeps it lit. While a finger is on the wheel the screen
/// never dims; the time starts again when the last finger lifts.
///
/// A touch that lands while the screen is dim only wakes it: [isSwallowing]
/// stays true until every finger has lifted, so the touch can be ignored as
/// a whole, however it moves or ends. [accepts] tells input handlers
/// whether to act.
///
/// While [keepLit] is true, such as while the keyboard is up, the screen
/// stays lit. [reset] forgets the fingers, for when their ends may never
/// arrive.
class Backlight extends ChangeNotifier {
  /// A lit screen that dims after [_timeout] without input, or never.
  Backlight([this._timeout]) {
    _restart();
  }

  Duration? _timeout;
  Timer? _timer;
  bool _isLit = true;
  bool _isSwallowing = false;
  bool _keepLit = false;
  final Set<int> _pointers = <int>{};

  /// The backlight from the closest [BacklightScope] above [context], or
  /// null.
  static Backlight? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<BacklightScope>()?.backlight;

  /// How long the screen stays lit without input, or null to stay lit.
  Duration? get timeout => _timeout;
  set timeout(Duration? value) {
    if (value == _timeout) {
      return;
    }
    _timeout = value;
    // A new timeout counts from now, and turning the timer off lights the
    // screen and forgets any fingers.
    if (value == null) {
      reset();
      return;
    }
    _restart();
  }

  /// Whether the screen stays lit whatever the time, such as while the
  /// keyboard is up. When it turns false, the time starts again.
  bool get keepLit => _keepLit;
  set keepLit(bool value) {
    if (value == _keepLit) {
      return;
    }
    _keepLit = value;
    if (value) {
      _light();
    }
    _restart();
  }

  /// Forgets the fingers on the wheel and any swallowed touch, lights the
  /// screen and starts the time again. For when the ends of touches may
  /// never arrive, such as when the app is left.
  void reset() {
    _pointers.clear();
    _isSwallowing = false;
    _light();
    _restart();
  }

  /// Whether the screen is lit.
  bool get isLit => _isLit;

  /// Whether the fingers on the wheel landed while the screen was dim, so
  /// their input only woke it and is ignored.
  bool get isSwallowing => _isSwallowing;

  /// A finger landed on the wheel. Wakes the screen; if it was dim and no
  /// other finger is down, the touch is swallowed.
  void pointerDown(int pointer) {
    if (_pointers.contains(pointer)) {
      // The touch with this ID never ended: start over from this one.
      _pointers.clear();
    }
    if (_pointers.isEmpty) {
      _isSwallowing = !_isLit;
    }
    _pointers.add(pointer);
    _cancel();
    _light();
  }

  /// A finger lifted from the wheel, or its touch was cancelled. The time
  /// starts once the last one lifts.
  void pointerUp(int pointer) {
    _pointers.remove(pointer);
    if (_pointers.isEmpty) {
      _restart();
      if (_isSwallowing) {
        // The wheel handles a lift after its listeners hear it, in the same
        // event, so the touch stays swallowed until that event is done.
        scheduleMicrotask(() {
          if (_pointers.isEmpty) {
            _isSwallowing = false;
          }
        });
      }
    }
  }

  /// Input that isn't a touch, such as a screen reader action. Wakes the
  /// screen and starts the time again. Returns whether the screen was lit,
  /// so the caller can ignore input that only woke it.
  bool wake() {
    final bool wasLit = _isLit;
    _light();
    if (_pointers.isEmpty) {
      _restart();
    }
    return wasLit;
  }

  /// Whether input should act: not while a touch is swallowed, and not
  /// when it only woke the screen. Wakes the screen either way.
  bool accepts() => !_isSwallowing && wake();

  void _light() {
    if (!_isLit) {
      _isLit = true;
      notifyListeners();
    }
  }

  void _restart() {
    _cancel();
    final Duration? timeout = _timeout;
    if (timeout != null && _pointers.isEmpty && !_keepLit) {
      _timer = Timer(timeout, _dim);
    }
  }

  void _dim() {
    _timer = null;
    if (_isLit) {
      _isLit = false;
      notifyListeners();
    }
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }
}

/// Provides a [Backlight] to the screens below it, so input that doesn't
/// come from the wheel, such as typing, can [Backlight.wake] the screen.
class BacklightScope extends InheritedWidget {
  const BacklightScope({
    required this.backlight,
    required super.child,
    super.key,
  });

  final Backlight backlight;

  @override
  bool updateShouldNotify(BacklightScope oldWidget) =>
      backlight != oldWidget.backlight;
}

/// Darkens [child] while [backlight] is off, as the iPod's screen looks with
/// its backlight off. It dims gradually and lights at once. Touches pass
/// through the shade.
class BacklightShade extends StatelessWidget {
  const BacklightShade({
    required this.backlight,
    required this.child,
    super.key,
  });

  final Backlight backlight;
  final Widget child;

  /// How dark the dimmed screen is: the shade's opacity over it.
  static const double dimOpacity = 0.92;

  /// How long the screen takes to dim.
  static const Duration fadeDuration = Duration(milliseconds: 600);

  /// The key of the shade, for tests.
  static const Key shadeKey = Key('backlight-shade');

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        child,
        IgnorePointer(
          child: ListenableBuilder(
            listenable: backlight,
            builder: (BuildContext context, Widget? shade) => AnimatedOpacity(
              key: shadeKey,
              opacity: backlight.isLit ? 0 : dimOpacity,
              duration: backlight.isLit ? Duration.zero : fadeDuration,
              child: shade,
            ),
            child: const ColoredBox(color: Color(0xFF000000)),
          ),
        ),
      ],
    );
  }
}
