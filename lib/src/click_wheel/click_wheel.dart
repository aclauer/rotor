import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/wheel_stepper.dart';
import 'package:rotor/src/haptics/haptics.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// Called for each wheel step: +1 for clockwise, -1 for counter-clockwise.
///
/// Returns whether the step did something, such as moving the selection.
/// The wheel plays a haptic tick only when it returns `true`, so a step at
/// the end of a list can return `false` and stay silent.
typedef WheelStepCallback = bool Function(int direction);

/// Called when a button is held. Returns whether the hold did something; if
/// not, letting go counts as an ordinary press.
typedef WheelHoldCallback = bool Function();

/// What a screen reader reads as the click wheel's value: [value] now, and
/// what it becomes after one step each way.
@immutable
class WheelSemanticsValue {
  /// [increased] and [decreased] default to [value], for when a step that
  /// way changes nothing, such as at the end of a list.
  const WheelSemanticsValue(this.value, {String? increased, String? decreased})
    : increased = increased ?? value,
      decreased = decreased ?? value;

  /// The value now, such as the highlighted row.
  final String value;

  /// The value after a clockwise step (+1).
  final String increased;

  /// The value after a counter-clockwise step (-1).
  final String decreased;

  @override
  bool operator ==(Object other) =>
      other is WheelSemanticsValue &&
      other.value == value &&
      other.increased == increased &&
      other.decreased == decreased;

  @override
  int get hashCode => Object.hash(value, increased, decreased);
}

/// A round click wheel: a touch ring around a center button.
///
/// Turning a finger around the ring calls [onStep] once per step and plays
/// one haptic tick for each step that [onStep] accepts. Tapping the ring
/// calls the callback for the quadrant tapped: [onMenu] (top), [onNext]
/// (right), [onPlayPause] (bottom) or [onPrevious] (left). Tapping the center
/// button calls [onCenter].
///
/// Holding the center button for [holdDuration] without moving calls
/// [onCenterHold]. When it returns true, the wheel plays one tick and
/// letting go does nothing more, so a hold is never also a press. When it
/// returns false, or there is no [onCenterHold], letting go calls [onCenter]
/// as for a tap, however long the button was held. Holding MENU does the same
/// with [onMenuHold] and [onMenu]. After a hold did something, turning the
/// same finger around the ring does nothing.
///
/// The wheel is square and only responds inside its circle; touches in the
/// corners pass through to whatever is behind it.
///
/// Screen readers see the wheel as an adjustable control: increase and
/// decrease call [onAdjust] (or [onStep] without one) with +1 and -1, with
/// no tick. Inside it, a button
/// over each part of the ring calls the same callback as a tap.
class ClickWheel extends StatefulWidget {
  const ClickWheel({
    super.key,
    this.onStep,
    this.onAdjust,
    this.onMenu,
    this.onPrevious,
    this.onNext,
    this.onPlayPause,
    this.onCenter,
    this.onCenterHold,
    this.onMenuHold,
    this.menuHoldLabel = 'Main Menu',
    this.holdDuration = defaultHoldDuration,
    this.haptics = const SystemHaptics(),
    this.degreesPerStep = 15,
    this.hysteresisDegrees = 3,
    this.centerButtonFraction = 0.38,
    this.semanticsLabel = 'Click wheel',
    this.semanticsValue,
    this.previousLabel = 'Previous',
    this.nextLabel = 'Next',
    this.child,
  }) : assert(centerButtonFraction > 0 && centerButtonFraction < 1);

  final WheelStepCallback? onStep;

  /// Called for a screen reader's increase (+1) or decrease (-1). Defaults to
  /// [onStep]. A list uses it to move exactly one row, whatever the speed.
  final WheelStepCallback? onAdjust;
  final VoidCallback? onMenu;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback? onPlayPause;
  final VoidCallback? onCenter;

  /// Called when the center button has been held for [holdDuration]. See
  /// [WheelHoldCallback].
  final WheelHoldCallback? onCenterHold;

  /// Called when MENU has been held for [holdDuration]. See
  /// [WheelHoldCallback].
  final WheelHoldCallback? onMenuHold;

  /// What a screen reader calls [onMenuHold] among MENU's actions.
  final String menuHoldLabel;

  /// How long a button is held before [onCenterHold] or [onMenuHold] is
  /// called.
  final Duration holdDuration;

  /// The default [holdDuration]: long enough that a deliberate press is
  /// never taken for a hold, and short enough to feel immediate.
  static const Duration defaultHoldDuration = Duration(milliseconds: 600);

  /// Plays the tick for each accepted step.
  final Haptics haptics;

  /// See [WheelStepper.degreesPerStep].
  final double degreesPerStep;

  /// See [WheelStepper.hysteresisDegrees].
  final double hysteresisDegrees;

  /// The center button's radius as a fraction of the wheel's radius.
  final double centerButtonFraction;

  /// What a screen reader calls the wheel.
  final String semanticsLabel;

  /// What a screen reader reads as the wheel's value, such as the
  /// highlighted row of the list it scrolls.
  final WheelSemanticsValue? semanticsValue;

  /// What a screen reader calls the ⏮ button.
  final String previousLabel;

  /// What a screen reader calls the ⏭ button.
  final String nextLabel;

  /// What the wheel looks like. Defaults to a plain debug ring.
  final Widget? child;

  @override
  State<ClickWheel> createState() => _ClickWheelState();
}

enum _Zone { menu, next, playPause, previous, center }

class _ClickWheelState extends State<ClickWheel> {
  late WheelStepper _stepper = _createStepper();

  int? _pointer;
  Offset _downPosition = Offset.zero;
  _Zone? _downZone;
  bool _isTap = false;
  Timer? _holdTimer;

  // Whether the current touch was taken as a hold, so letting go does
  // nothing.
  bool _held = false;

  WheelStepper _createStepper() => WheelStepper(
    degreesPerStep: widget.degreesPerStep,
    hysteresisDegrees: widget.hysteresisDegrees,
  );

  @override
  void didUpdateWidget(ClickWheel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.degreesPerStep != widget.degreesPerStep ||
        oldWidget.hysteresisDegrees != widget.hysteresisDegrees) {
      _stepper.end();
      _stepper = _createStepper();
      _reset();
    }
  }

  double get _radius => context.size!.shortestSide / 2;

  double get _centerRadius => _radius * widget.centerButtonFraction;

  Offset _fromCenter(Offset localPosition) =>
      localPosition - context.size!.center(Offset.zero);

  _Zone _zoneAt(Offset fromCenter) {
    if (fromCenter.distance <= _centerRadius) {
      return _Zone.center;
    }
    final double degrees = fromCenter.direction * 180 / math.pi;
    if (degrees > -135 && degrees <= -45) {
      return _Zone.menu;
    }
    if (degrees > -45 && degrees <= 45) {
      return _Zone.next;
    }
    if (degrees > 45 && degrees <= 135) {
      return _Zone.playPause;
    }
    return _Zone.previous;
  }

  void _handleDown(PointerDownEvent event) {
    if (_pointer != null) {
      return;
    }
    final Offset fromCenter = _fromCenter(event.localPosition);
    if (fromCenter.distance > _radius) {
      return;
    }
    _pointer = event.pointer;
    _downPosition = event.localPosition;
    _downZone = _zoneAt(fromCenter);
    _isTap = true;
    if (_downZone != _Zone.center) {
      _stepper.start(fromCenter.dx, fromCenter.dy);
    }
    if (_holdCallback != null) {
      _holdTimer = Timer(widget.holdDuration, _hold);
    }
  }

  /// What holding the button touched does, or null.
  WheelHoldCallback? get _holdCallback => switch (_downZone) {
    _Zone.center => widget.onCenterHold,
    _Zone.menu => widget.onMenuHold,
    _ => null,
  };

  void _hold() {
    _holdTimer = null;
    if (!_isTap) {
      return;
    }
    final bool handled = _holdCallback?.call() ?? false;
    if (handled) {
      _held = true;
      unawaited(widget.haptics.tick());
    }
  }

  void _handleMove(PointerMoveEvent event) {
    if (event.pointer != _pointer || _held) {
      return;
    }
    // Until the touch leaves the slop it may still be a tap, so it doesn't
    // step. The stepper still holds the touch-down angle, so the first update
    // after the slop catches up with any steps owed.
    if (_isTap) {
      if ((event.localPosition - _downPosition).distance <= kTouchSlop) {
        return;
      }
      _isTap = false;
      // A finger that slides off is neither a press nor a hold.
      _cancelHold();
    }
    if (!_stepper.isActive) {
      return;
    }
    final Offset fromCenter = _fromCenter(event.localPosition);
    if (fromCenter.distance < _centerRadius / 2) {
      _stepper.pause();
      return;
    }
    _emitSteps(_stepper.update(fromCenter.dx, fromCenter.dy));
  }

  void _emitSteps(int steps) {
    if (steps == 0) {
      return;
    }
    final int direction = steps.sign;
    for (int i = 0; i < steps.abs(); i++) {
      final bool accepted = widget.onStep?.call(direction) ?? false;
      if (accepted) {
        unawaited(widget.haptics.tick());
      }
    }
  }

  void _handleUp(PointerUpEvent event) {
    if (event.pointer != _pointer) {
      return;
    }
    if (_isTap && !_held) {
      switch (_downZone) {
        case _Zone.menu:
          widget.onMenu?.call();
        case _Zone.next:
          widget.onNext?.call();
        case _Zone.playPause:
          widget.onPlayPause?.call();
        case _Zone.previous:
          widget.onPrevious?.call();
        case _Zone.center:
          widget.onCenter?.call();
        case null:
          break;
      }
    }
    _reset();
  }

  void _handleCancel() {
    _reset();
  }

  bool _isInside(Offset localPosition) =>
      _fromCenter(localPosition).distance <= _radius;

  void _reset() {
    _stepper.end();
    _cancelHold();
    _pointer = null;
    _downZone = null;
    _isTap = false;
    _held = false;
  }

  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
  }

  @override
  void dispose() {
    _cancelHold();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: _CircleHitArea(
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: <Type, GestureRecognizerFactory<GestureRecognizer>>{
            _WheelGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<_WheelGestureRecognizer>(
                  () => _WheelGestureRecognizer(debugOwner: this),
                  (_WheelGestureRecognizer recognizer) {
                    recognizer
                      ..isInside = _isInside
                      ..onDown = _handleDown
                      ..onMove = _handleMove
                      ..onUp = _handleUp
                      ..onCancel = _handleCancel;
                  },
                ),
          },
          child: Semantics(
            container: true,
            label: widget.semanticsLabel,
            value: widget.semanticsValue?.value,
            increasedValue: widget.onStep == null
                ? null
                : widget.semanticsValue?.increased,
            decreasedValue: widget.onStep == null
                ? null
                : widget.semanticsValue?.decreased,
            onIncrease: widget.onStep == null ? null : () => _adjust(1),
            onDecrease: widget.onStep == null ? null : () => _adjust(-1),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                ExcludeSemantics(
                  child:
                      widget.child ??
                      _DebugRing(
                        centerButtonFraction: widget.centerButtonFraction,
                      ),
                ),
                _ButtonSemantics(
                  centerButtonFraction: widget.centerButtonFraction,
                  onMenu: widget.onMenu,
                  onPrevious: widget.onPrevious,
                  onNext: widget.onNext,
                  onPlayPause: widget.onPlayPause,
                  onCenter: widget.onCenter,
                  onCenterHold: widget.onCenterHold,
                  onMenuHold: widget.onMenuHold,
                  menuHoldLabel: widget.menuHoldLabel,
                  previousLabel: widget.previousLabel,
                  nextLabel: widget.nextLabel,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // A screen reader's increase or decrease. Like a screen reader tap on a
  // button, it plays no tick: the screen reader reads the new value instead.
  void _adjust(int direction) {
    (widget.onAdjust ?? widget.onStep)?.call(direction);
  }
}

/// Screen reader buttons over the wheel's five buttons.
///
/// The wheel's look ([ClickWheel.child]) is hidden from screen readers, and
/// these nodes stand in for its labels. Each covers its button's part of the
/// ring and activates the same callback as a tap. They don't take part in
/// hit testing, so touches still reach the wheel.
class _ButtonSemantics extends StatelessWidget {
  const _ButtonSemantics({
    required this.centerButtonFraction,
    required this.onMenu,
    required this.onPrevious,
    required this.onNext,
    required this.onPlayPause,
    required this.onCenter,
    required this.onCenterHold,
    required this.onMenuHold,
    required this.menuHoldLabel,
    required this.previousLabel,
    required this.nextLabel,
  });

  final double centerButtonFraction;
  final String previousLabel;
  final String nextLabel;
  final VoidCallback? onMenu;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback? onPlayPause;
  final VoidCallback? onCenter;
  final WheelHoldCallback? onCenterHold;
  final WheelHoldCallback? onMenuHold;
  final String menuHoldLabel;

  /// A button's long press: [hold], then [press] if the hold did nothing, as
  /// letting go of the button is. Like a screen reader's tap, it plays no
  /// tick.
  static VoidCallback? _longPress(
    WheelHoldCallback? hold,
    VoidCallback? press,
  ) => hold == null
      ? null
      : () {
          if (!hold()) {
            press?.call();
          }
        };

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Size size = constraints.biggest;
        final Offset center = size.center(Offset.zero);
        final double radius = size.shortestSide / 2;
        final double centerRadius = radius * centerButtonFraction;
        // A square in the middle of the ring, on each side of the center.
        final double ring = radius - centerRadius;
        final double middle = (radius + centerRadius) / 2;
        Rect ringButton(Offset direction) => Rect.fromCenter(
          center: center + direction * middle,
          width: ring,
          height: ring,
        );

        Widget button(
          Rect rect,
          String label,
          VoidCallback? onTap, {
          VoidCallback? onLongPress,
          Map<CustomSemanticsAction, VoidCallback>? actions,
        }) {
          return Positioned.fromRect(
            rect: rect,
            child: Semantics(
              container: true,
              button: true,
              enabled: onTap != null,
              label: label,
              onTap: onTap,
              onLongPress: onLongPress,
              customSemanticsActions: actions,
              child: const SizedBox.expand(),
            ),
          );
        }

        return Stack(
          children: <Widget>[
            button(
              ringButton(const Offset(0, -1)),
              'Menu',
              onMenu,
              onLongPress: _longPress(onMenuHold, onMenu),
              // Named, so it's found without knowing about the hold.
              actions: onMenuHold == null
                  ? null
                  : <CustomSemanticsAction, VoidCallback>{
                      CustomSemanticsAction(label: menuHoldLabel): () =>
                          onMenuHold?.call(),
                    },
            ),
            button(ringButton(const Offset(-1, 0)), previousLabel, onPrevious),
            button(ringButton(const Offset(1, 0)), nextLabel, onNext),
            button(ringButton(const Offset(0, 1)), 'Play/Pause', onPlayPause),
            button(
              Rect.fromCircle(center: center, radius: centerRadius),
              'Select',
              onCenter,
              onLongPress: _longPress(onCenterHold, onCenter),
            ),
          ],
        );
      },
    );
  }
}

/// Claims every touch that lands inside the wheel.
///
/// The wheel owns any touch on it, so the recognizer accepts each finger as
/// soon as it lands, and parent tap detectors and scrollables lose. The first
/// finger (the primary) drives steps and taps, and its events are reported
/// only once it has won the arena. Extra fingers are claimed too, so they
/// can't reach parents, but their events are ignored. If another recognizer
/// wins the primary finger instead, it reports a cancel.
class _WheelGestureRecognizer extends OneSequenceGestureRecognizer {
  _WheelGestureRecognizer({super.debugOwner});

  bool Function(Offset localPosition)? isInside;
  ValueChanged<PointerDownEvent>? onDown;
  ValueChanged<PointerMoveEvent>? onMove;
  ValueChanged<PointerUpEvent>? onUp;
  VoidCallback? onCancel;

  /// The finger that drives the wheel, or null when none is down.
  int? _pointer;
  bool _accepted = false;
  PointerDownEvent? _pendingDown;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      super.isPointerAllowed(event) &&
      (isInside?.call(event.localPosition) ?? false);

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    if (_pointer == null) {
      _pointer = event.pointer;
      _accepted = false;
      _pendingDown = event;
    }
    resolvePointer(event.pointer, GestureDisposition.accepted);
  }

  @override
  void acceptGesture(int pointer) {
    if (pointer != _pointer || _accepted) {
      return;
    }
    _accepted = true;
    final PointerDownEvent? down = _pendingDown;
    _pendingDown = null;
    if (down != null) {
      onDown?.call(down);
    }
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer == _pointer) {
      _finishPrimary(cancelled: true);
    }
    stopTrackingPointer(pointer);
  }

  @override
  void handleEvent(PointerEvent event) {
    final bool isPrimary = event.pointer == _pointer;
    if (event is PointerMoveEvent) {
      if (isPrimary && _accepted) {
        onMove?.call(event);
      }
    } else if (event is PointerUpEvent) {
      if (isPrimary) {
        if (_accepted) {
          onUp?.call(event);
        }
        _finishPrimary(cancelled: false);
      }
      stopTrackingPointer(event.pointer);
    } else if (event is PointerCancelEvent) {
      if (isPrimary) {
        _finishPrimary(cancelled: true);
      }
      stopTrackingPointer(event.pointer);
    }
  }

  void _finishPrimary({required bool cancelled}) {
    if (cancelled && _accepted) {
      onCancel?.call();
    }
    _pointer = null;
    _accepted = false;
    _pendingDown = null;
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'click wheel';
}

/// Limits hit-testing of its child to the largest circle that fits inside it.
class _CircleHitArea extends SingleChildRenderObjectWidget {
  const _CircleHitArea({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCircleHitArea();
}

class _RenderCircleHitArea extends RenderProxyBox {
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final double radius = size.shortestSide / 2;
    if ((position - size.center(Offset.zero)).distance > radius) {
      return false;
    }
    return super.hitTest(result, position: position);
  }
}

/// A plain outline of the wheel, for development only.
class _DebugRing extends StatelessWidget {
  const _DebugRing({required this.centerButtonFraction});

  final double centerButtonFraction;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    return CustomPaint(
      painter: _DebugRingPainter(
        centerButtonFraction: centerButtonFraction,
        color: theme.wheelBorderColor,
      ),
      child: DefaultTextStyle(
        style: theme.wheelLabelStyle,
        child: const Padding(
          padding: EdgeInsets.all(12),
          child: Stack(
            children: <Widget>[
              Align(alignment: Alignment.topCenter, child: Text('MENU')),
              Align(alignment: Alignment.centerRight, child: Text('>>|')),
              Align(alignment: Alignment.bottomCenter, child: Text('>||')),
              Align(alignment: Alignment.centerLeft, child: Text('|<<')),
            ],
          ),
        ),
      ),
    );
  }
}

class _DebugRingPainter extends CustomPainter {
  const _DebugRingPainter({
    required this.centerButtonFraction,
    required this.color,
  });

  final double centerButtonFraction;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final Offset center = size.center(Offset.zero);
    final double radius = size.shortestSide / 2 - 1;
    canvas
      ..drawCircle(center, radius, paint)
      ..drawCircle(center, radius * centerButtonFraction, paint);
  }

  @override
  bool shouldRepaint(_DebugRingPainter oldDelegate) =>
      oldDelegate.centerButtonFraction != centerButtonFraction ||
      oldDelegate.color != color;
}
