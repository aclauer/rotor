import 'dart:math' as math;

/// Turns a finger moving around the click wheel into discrete steps.
///
/// Feed it touch points relative to the wheel's center, in any unit, with the
/// y axis pointing down (as on screen). Clockwise movement gives positive
/// steps and counter-clockwise movement gives negative steps.
///
/// Steps are spaced [degreesPerStep] apart. Think of a detent every
/// [degreesPerStep] degrees, with the touch-down point in the middle of one.
/// A step fires when the finger passes the halfway line to the next detent by
/// more than [hysteresisDegrees], so a finger wobbling on a line has to move
/// more than twice [hysteresisDegrees] back and forth before it ticks again.
class WheelStepper {
  WheelStepper({this.degreesPerStep = 15, this.hysteresisDegrees = 3})
    : assert(degreesPerStep > 0),
      assert(hysteresisDegrees >= 0),
      assert(hysteresisDegrees < degreesPerStep / 2);

  /// The angle the finger turns for each step.
  final double degreesPerStep;

  /// How far past a halfway line the finger must go before a step fires.
  final double hysteresisDegrees;

  bool _active = false;
  double? _lastAngle;

  /// The angle turned since [start], unwrapped (it can exceed ±360°).
  double _turned = 0;

  /// The detent the finger is currently in, counted from [start].
  int _detent = 0;

  /// Whether a drag is in progress.
  bool get isActive => _active;

  /// Starts a drag at the point ([x], [y]).
  void start(double x, double y) {
    _active = true;
    _turned = 0;
    _detent = 0;
    _lastAngle = _angleOf(x, y);
  }

  /// Moves the finger to ([x], [y]) and returns the steps this move produced.
  ///
  /// The result is the signed number of steps: usually 0, 1 or -1, but a fast
  /// move between two samples can produce several. Returns 0 if no drag is in
  /// progress.
  int update(double x, double y) {
    if (!_active) {
      return 0;
    }
    final double? angle = _angleOf(x, y);
    final double? last = _lastAngle;
    _lastAngle = angle;
    if (angle == null || last == null) {
      return 0;
    }
    _turned += wrapDegrees(angle - last);
    return _settle();
  }

  /// Stops tracking until the next [update], without ending the drag.
  ///
  /// Use this while the finger is too close to the center for its angle to be
  /// meaningful. The next [update] picks up from wherever the finger is then,
  /// without producing steps for the jump.
  void pause() {
    _lastAngle = null;
  }

  /// Ends the drag.
  void end() {
    _active = false;
    _lastAngle = null;
  }

  int _settle() {
    final double threshold = degreesPerStep / 2 + hysteresisDegrees;
    int steps = 0;
    while (_turned >= _detent * degreesPerStep + threshold) {
      _detent++;
      steps++;
    }
    while (_turned <= _detent * degreesPerStep - threshold) {
      _detent--;
      steps--;
    }
    return steps;
  }

  static double? _angleOf(double x, double y) {
    if (x == 0 && y == 0) {
      return null;
    }
    return math.atan2(y, x) * 180 / math.pi;
  }

  /// Wraps an angle difference into the range (-180°, 180°].
  static double wrapDegrees(double degrees) {
    final double wrapped = degrees % 360;
    return wrapped > 180 ? wrapped - 360 : wrapped;
  }
}
