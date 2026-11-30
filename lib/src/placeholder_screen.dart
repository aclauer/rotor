import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/device_frame.dart';
import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/device/title_bar.dart';
import 'package:rotor/src/device/wheel_face.dart';
import 'package:rotor/src/haptics/haptics.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The device with a placeholder screen, shown until the menus exist.
///
/// The screen counts wheel steps and names the last button pressed, so the
/// wheel's feel can be tried on a phone.
class PlaceholderScreen extends StatefulWidget {
  const PlaceholderScreen({super.key, this.haptics = const SystemHaptics()});

  /// Plays the tick for each wheel step.
  final Haptics haptics;

  @override
  State<PlaceholderScreen> createState() => _PlaceholderScreenState();
}

class _PlaceholderScreenState extends State<PlaceholderScreen> {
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
    final DeviceLayout layout = DeviceLayout.of(context);
    return DeviceFrame(
      screen: DefaultTextStyle(
        style: theme.listTextStyle,
        child: Column(
          children: <Widget>[
            const TitleBar(title: 'Rotor'),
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
          ],
        ),
      ),
      wheel: ClickWheel(
        haptics: widget.haptics,
        centerButtonFraction: layout.centerButtonFraction,
        onStep: _handleStep,
        onMenu: () => _press('MENU'),
        onPrevious: () => _press('previous'),
        onNext: () => _press('next'),
        onPlayPause: () => _press('play/pause'),
        onCenter: () => _press('center'),
        child: WheelFace(centerButtonFraction: layout.centerButtonFraction),
      ),
    );
  }
}
