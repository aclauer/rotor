import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/device/backlight.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

/// Where holding the center button opens options, and Rotor hints at it.
/// Each place has its own hint, as a user who knows it in one may not in the
/// other.
enum HoldHintPlace {
  /// The rows of lists and of Search.
  lists(key: 'hold_hint_lists'),

  /// The song on Now Playing.
  nowPlaying(key: 'hold_hint_now_playing');

  const HoldHintPlace({required this.key});

  /// The key its hints are counted under.
  final String key;

  /// Every place's key, for opening the store.
  static Set<String> get keys => <String>{
    for (final HoldHintPlace place in values) place.key,
  };
}

/// Decides when a screen hints that holding the center button opens options.
///
/// It hints once nothing changed for [rest], for [duration], and only while
/// its route is the current one and the screen is lit. [RotorSettings]
/// counts the hints: at most one per launch and [maxHints] in all for each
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

  /// How many times the hint ever shows in one place.
  static const int maxHints = 3;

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
    settings.countHoldHint(place);
    setState(() => _hints = true);
    _timer = Timer(HoldHint.duration, () => setState(() => _hints = false));
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _hints);
}
