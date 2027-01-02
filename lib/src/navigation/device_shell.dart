import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/backlight.dart';
import 'package:rotor/src/device/device_frame.dart';
import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/device/wheel_face.dart';
import 'package:rotor/src/haptics/haptics.dart';
import 'package:rotor/src/navigation/screen_stack.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/playback_buttons.dart';
import 'package:rotor/src/playback/playback_message.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

/// The device around the app's screens: one [DeviceFrame] with [screen],
/// usually the app's [Navigator], and one [ClickWheel].
///
/// The wheel's steps and center button go to the current screen through a
/// [WheelRouter]. MENU calls [NavigatorState.maybePop] on [navigatorKey],
/// the same as the Android back gesture, so both go back one screen, and
/// both do what the route allows. Holding MENU goes straight back to the
/// first screen, the main menu.
///
/// ⏯ ⏮ ⏭ control the [Playback] from the [PlaybackScope] above, through
/// [PlaybackButtons], on every screen. A screen can take ⏮ and ⏭ for
/// itself first ([WheelInput.onPrevious], [WheelInput.onNext]). Playback
/// errors show along the bottom of the screen ([PlaybackMessage]).
///
/// The screen dims after the time chosen in Settings → Backlight without
/// input ([Backlight]), and any touch on the wheel lights it again. A touch
/// that lands while it's dim only wakes it: no step, tick or button.
class DeviceShell extends StatefulWidget {
  const DeviceShell({
    required this.navigatorKey,
    required this.screens,
    required this.screen,
    this.haptics = const SystemHaptics(),
    super.key,
  });

  /// The navigator that MENU pops.
  final GlobalKey<NavigatorState> navigatorKey;

  /// The navigator's screens, all closed by a held MENU.
  final ScreenStack screens;

  /// What the screen shows: the navigator.
  final Widget screen;

  /// Plays the tick for each accepted wheel step.
  final Haptics haptics;

  @override
  State<DeviceShell> createState() => _DeviceShellState();
}

class _DeviceShellState extends State<DeviceShell> with WidgetsBindingObserver {
  final WheelRouter _router = WheelRouter();
  final Backlight _backlight = Backlight();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Touches can end unheard while the app isn't in front, and coming
    // back is input too.
    _backlight.reset();
    _router.forgetPointers();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _backlight
      ..timeout = RotorSettings.maybeOf(context)?.backlight.timeout
      // The keyboard is input in progress.
      ..keepLit = MediaQuery.viewInsetsOf(context).bottom > 0;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _backlight.dispose();
    _router.dispose();
    super.dispose();
  }

  void _pointerUp(PointerEvent event) {
    _backlight.pointerUp(event.pointer);
    _router.pointerUp(event.pointer);
  }

  /// [action], unless the input only wakes the screen.
  VoidCallback _gate(VoidCallback? action) => () {
    if (_backlight.accepts()) {
      action?.call();
    }
  };

  bool _step(int direction) => _backlight.accepts() && _router.step(direction);

  bool _adjust(int direction) =>
      _backlight.accepts() && _router.adjust(direction);

  bool _hold() => _backlight.accepts() && _router.hold();

  void _menu() {
    if (_router.menu()) {
      return;
    }
    final Future<bool>? popped = widget.navigatorKey.currentState?.maybePop();
    if (popped != null) {
      unawaited(popped);
    }
  }

  /// Goes back to the first screen, whatever screens are open. Returns
  /// whether there was one to leave.
  bool _menuHold() {
    if (!_backlight.accepts()) {
      return false;
    }
    if (!widget.screens.isDeep) {
      return false;
    }
    widget.screens.backToFirst();
    return true;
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
        screen: BacklightShade(
          backlight: _backlight,
          // A touch on the screen, such as on the search field, is input
          // too. It acts as well: the screen's own controls are not the
          // wheel.
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _backlight.wake(),
            child: BacklightScope(
              backlight: _backlight,
              child: PlaybackMessage(child: widget.screen),
            ),
          ),
        ),
        wheel: Listener(
          onPointerDown: (PointerDownEvent event) {
            _backlight.pointerDown(event.pointer);
            _router.pointerDown(event.pointer);
          },
          onPointerUp: _pointerUp,
          onPointerCancel: _pointerUp,
          child: ListenableBuilder(
            listenable: _router,
            builder: (BuildContext context, Widget? face) => ClickWheel(
              haptics: widget.haptics,
              centerButtonFraction: layout.centerButtonFraction,
              semanticsValue: _router.semanticsValue,
              previousLabel: _router.previousLabel ?? 'Previous',
              nextLabel: _router.nextLabel ?? 'Next',
              onStep: _step,
              onAdjust: _adjust,
              onCenter: _gate(_router.select),
              onCenterHold: _hold,
              onMenu: _gate(_menu),
              // Only where there's somewhere to go, so a screen reader doesn't
              // offer it on the first screen. The router notifies when the
              // screen on top changes.
              onMenuHold: widget.screens.isDeep ? _menuHold : null,
              onPlayPause: _gate(buttons.playPause),
              onPrevious: _gate(() {
                if (!_router.previous()) {
                  buttons.previous();
                }
              }),
              onNext: _gate(() {
                if (!_router.next()) {
                  buttons.next();
                }
              }),
              child: face,
            ),
            child: const WheelFace(),
          ),
        ),
      ),
    );
  }
}
