import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/device/backlight.dart';
import 'package:rotor/src/settings/hold_hint_place.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

/// Decides when a screen hints that holding the center button opens options.
///
/// It hints once nothing changed for [rest], for [duration], and only while
/// its route is the current one and the screen is lit. [RotorSettings]
/// counts the hints that showed for [countsAfter]: at most one per launch and [HoldHintPlace.maxHints] in all for each
/// place, and none once the user held the button there.
class HoldHint extends StatefulWidget {
  const HoldHint({
    required this.place,
    required this.restsOn,
    required this.builder,
    super.key,
  });

  /// The hint.
  static const String text = 'Hold center for options';

  /// The hint where [text] doesn't fit.
  static const String shortText = 'Hold for options';

  /// How long the screen rests before the hint shows.
  static const Duration rest = Duration(seconds: 2);

  /// How long the hint shows.
  static const Duration duration = Duration(seconds: 4);

  /// How long the hint has to show to count, so one that goes away at once
  /// isn't used up.
  static const Duration countsAfter = Duration(milliseconds: 1500);

  /// The place, or null while holding the button does nothing.
  final HoldHintPlace? place;

  /// What the user looks at, such as the highlighted row. A new value hides
  /// the hint and starts the rest again.
  final Object? restsOn;

  /// Builds the screen, with whether the hint shows.
  final Widget Function(BuildContext context, bool hints) builder;

  /// Ends the hints in [place], as the user just held the button there.
  static void end(BuildContext context, HoldHintPlace place) =>
      RotorSettings.maybeRead(context)?.endHoldHints(place);

  @override
  State<HoldHint> createState() => _HoldHintState();
}

class _HoldHintState extends State<HoldHint> {
  Timer? _timer;
  bool _hints = false;
  bool _isCurrent = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    if (_timer == null || isCurrent != _isCurrent) {
      _isCurrent = isCurrent;
      _start();
    }
  }

  @override
  void didUpdateWidget(HoldHint oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.place != widget.place ||
        oldWidget.restsOn != widget.restsOn) {
      _start();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  // Only called where a build follows.
  void _start() {
    _timer?.cancel();
    _timer = null;
    _hints = false;
    final HoldHintPlace? place = widget.place;
    if (place != null &&
        _isCurrent &&
        (RotorSettings.maybeRead(context)?.hintsAtHold(place) ?? false)) {
      _timer = Timer(HoldHint.rest, () => _show(place));
    }
  }

  void _show(HoldHintPlace place) {
    final RotorSettings? settings = RotorSettings.maybeRead(context);
    final AppLifecycleState? app = WidgetsBinding.instance.lifecycleState;
    if (settings == null ||
        !settings.hintsAtHold(place) ||
        !(Backlight.maybeOf(context)?.isLit ?? true) ||
        (app != null && app != AppLifecycleState.resumed)) {
      return;
    }
    setState(() => _hints = true);
    _timer = Timer(HoldHint.countsAfter, () {
      settings.countHoldHint(place);
      _timer = Timer(
        HoldHint.duration - HoldHint.countsAfter,
        () => setState(() => _hints = false),
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _hints);
}
