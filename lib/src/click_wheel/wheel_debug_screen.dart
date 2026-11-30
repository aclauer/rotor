import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/haptics/haptics.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The wheel's diameter as a fraction of the screen width inside the side
/// padding. 2/3 is a size that a thumb can turn comfortably.
const double kDebugWheelWidthFraction = 2 / 3;

/// The gap between the bottom of the wheel and the bottom of the safe area,
/// so turning near the bottom doesn't trigger the home indicator gesture.
const double kDebugWheelBottomMargin = 28;

/// The padding on each side of the screen.
const double _sidePadding = 24;

/// A bare screen for trying the click wheel: a step counter, the last button
/// pressed and a debug ring.
class WheelDebugScreen extends StatefulWidget {
  const WheelDebugScreen({super.key, this.haptics = const SystemHaptics()});

  final Haptics haptics;

  @override
  State<WheelDebugScreen> createState() => _WheelDebugScreenState();
}

class _WheelDebugScreenState extends State<WheelDebugScreen> {
  int _position = 0;
  String _lastButton = '-';

  bool _handleStep(int direction) {
    setState(() => _position += direction);
    return true;
  }

  void _press(String button) {
    setState(() => _lastButton = button);
  }

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    return DefaultTextStyle(
      style: theme.listTextStyle,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: _sidePadding),
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final double diameter = math.max(
                0,
                math.min(
                  constraints.maxWidth * kDebugWheelWidthFraction,
                  constraints.maxHeight - kDebugWheelBottomMargin,
                ),
              );
              return Column(
                children: <Widget>[
                  Expanded(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            'Steps: $_position',
                            key: const Key('wheel-steps'),
                          ),
                          Text(
                            'Button: $_lastButton',
                            key: const Key('wheel-button'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox.square(
                    dimension: diameter,
                    child: ClickWheel(
                      haptics: widget.haptics,
                      onStep: _handleStep,
                      onMenu: () => _press('MENU'),
                      onPrevious: () => _press('previous'),
                      onNext: () => _press('next'),
                      onPlayPause: () => _press('play/pause'),
                      onCenter: () => _press('center'),
                    ),
                  ),
                  const SizedBox(height: kDebugWheelBottomMargin),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
