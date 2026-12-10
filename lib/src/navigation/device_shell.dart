import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/device_frame.dart';
import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/device/wheel_face.dart';
import 'package:rotor/src/haptics/haptics.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/playback_buttons.dart';
import 'package:rotor/src/playback/playback_message.dart';

/// The device around the app's screens: one [DeviceFrame] with [screen],
/// usually the app's [Navigator], and one [ClickWheel].
///
/// The wheel's steps and center button go to the current screen through a
/// [WheelRouter]. MENU calls [NavigatorState.maybePop] on [navigatorKey],
/// the same as the Android back gesture, so both go back one screen, and
/// both do what the route allows.
///
/// ⏯ ⏮ ⏭ control the [Playback] from the [PlaybackScope] above, through
/// [PlaybackButtons], on every screen. A screen can take ⏮ and ⏭ for
/// itself first ([WheelInput.onPrevious], [WheelInput.onNext]). Playback
/// errors show along the bottom of the screen ([PlaybackMessage]).
class DeviceShell extends StatefulWidget {
  const DeviceShell({
    required this.navigatorKey,
    required this.screen,
    this.haptics = const SystemHaptics(),
    super.key,
  });

  /// The navigator that MENU pops.
  final GlobalKey<NavigatorState> navigatorKey;

  /// What the screen shows: the navigator.
  final Widget screen;

  /// Plays the tick for each accepted wheel step.
  final Haptics haptics;

  @override
  State<DeviceShell> createState() => _DeviceShellState();
}

class _DeviceShellState extends State<DeviceShell> {
  final WheelRouter _router = WheelRouter();

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  void _menu() {
    final Future<bool>? popped = widget.navigatorKey.currentState?.maybePop();
    if (popped != null) {
      unawaited(popped);
    }
  }

  @override
  Widget build(BuildContext context) {
    final DeviceLayout layout = DeviceLayout.of(context);
    final PlaybackButtons buttons = PlaybackButtons(
      PlaybackScope.maybeOf(context),
    );
    return WheelRouterScope(
      router: _router,
      child: DeviceFrame(
        screen: PlaybackMessage(child: widget.screen),
        wheel: ListenableBuilder(
          listenable: _router,
          builder: (BuildContext context, Widget? face) => ClickWheel(
            haptics: widget.haptics,
            centerButtonFraction: layout.centerButtonFraction,
            semanticsValue: _router.semanticsValue,
            onStep: _router.step,
            onAdjust: _router.adjust,
            onCenter: _router.select,
            onCenterHold: _router.hold,
            onMenu: _menu,
            onPlayPause: buttons.playPause,
            onPrevious: () {
              if (!_router.previous()) {
                buttons.previous();
              }
            },
            onNext: () {
              if (!_router.next()) {
                buttons.next();
              }
            },
            child: face,
          ),
          child: const WheelFace(),
        ),
      ),
    );
  }
}
