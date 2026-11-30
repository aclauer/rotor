import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/haptics/haptics.dart';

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

  static const TextStyle _textStyle = TextStyle(
    color: Color(0xFF000000),
    fontSize: 18,
  );

  @override
  Widget build(BuildContext context) {
    return DefaultTextStyle(
      style: _textStyle,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: <Widget>[
              Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text('Steps: $_position', key: const Key('wheel-steps')),
                      Text(
                        'Button: $_lastButton',
                        key: const Key('wheel-button'),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                flex: 2,
                child: Center(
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
              ),
            ],
          ),
        ),
      ),
    );
  }
}
