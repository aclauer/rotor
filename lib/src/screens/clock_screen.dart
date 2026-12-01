import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/screens/screen_page.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The Clock screen: the title bar, then the current time, large, with the
/// date below it.
///
/// The time and date follow the phone's locale and its 12/24-hour setting.
/// The screen redraws at each minute boundary, with a timer it cancels when
/// it closes, and again when the app comes back to the foreground. It reads
/// the time from [ClockSpec.now].
///
/// The wheel has nothing to move here, so its steps don't tick, and the
/// center button does nothing. MENU goes back.
class ClockScreen extends StatefulWidget {
  const ClockScreen({required this.spec, super.key});

  final ClockSpec spec;

  @override
  State<ClockScreen> createState() => ClockScreenState();
}

/// The state of a [ClockScreen]. Public so tests can check its timer.
class ClockScreenState extends State<ClockScreen> with WidgetsBindingObserver {
  Timer? _timer;
  late DateTime _now;

  /// Whether a timer is waiting for the next minute.
  @visibleForTesting
  bool get isTicking => _timer?.isActive ?? false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _update();
  }

  @override
  void didUpdateWidget(ClockScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec.now != widget.spec.now) {
      _update();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Timers don't run while the app is suspended, so the time may be
    // stale when it comes back.
    if (state == AppLifecycleState.resumed) {
      setState(_update);
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    setState(() {});
  }

  /// Reads the time and sets a timer for the next minute boundary.
  ///
  /// The timer is set again from the time each time it fires, so it can't
  /// drift. If it fires a little early, the next one comes just after the
  /// boundary.
  void _update() {
    _now = widget.spec.now();
    _timer?.cancel();
    _timer = Timer(_untilNextMinute(_now), () {
      if (mounted) {
        setState(_update);
      }
    });
  }

  static Duration _untilNextMinute(DateTime now) =>
      const Duration(minutes: 1) -
      Duration(
        seconds: now.second,
        milliseconds: now.millisecond,
        microseconds: now.microsecond,
      );

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final String locale = clockLocale(
      WidgetsBinding.instance.platformDispatcher.locale,
    );
    final bool use24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
    return WheelInput(
      onStep: _ignoreStep,
      child: ScreenPage(
        title: widget.spec.title,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formatClockTime(_now, locale, use24Hour: use24Hour),
                  style: theme.clockTimeTextStyle,
                  maxLines: 1,
                ),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formatClockDate(_now, locale),
                  style: theme.clockDateTextStyle,
                  maxLines: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static bool _ignoreStep(int direction) => false;
}

/// The `intl` locale name to format dates in for [locale]: the first that
/// `intl` has of language_script_country, language_script,
/// language_country and language, else `en_US`.
///
/// The script comes before the country, so Serbian in Latin script
/// (`sr_Latn_RS`) gets `sr_Latn`, not Cyrillic `sr`.
String clockLocale(Locale locale) {
  warmUpClockFormats();
  final String language = locale.languageCode;
  final String? script = locale.scriptCode;
  final String? country = locale.countryCode;
  final List<String> candidates = <String>[
    if (script != null && country != null) '${language}_${script}_$country',
    if (script != null) '${language}_$script',
    if (country != null) '${language}_$country',
    language,
  ];
  for (final String candidate in candidates) {
    if (DateFormat.localeExists(candidate)) {
      return candidate;
    }
  }
  return 'en_US';
}

/// Loads `intl`'s date formats for every locale, once. It's synchronous,
/// despite the Future, so the first frame after it already has them.
///
/// It builds the formats of every locale at once (about 36 ms in a debug
/// build), so `RotorApp` calls it after its first frame, before Clock can
/// open. The trade-off: importing them puts every locale's date formats,
/// about 560 KB of source, into the app, used only by the clock. Only the
/// phone's own locale is needed, but `intl` can't load just one without
/// the async, file- or HTTP-based loaders.
void warmUpClockFormats() {
  if (!_dateFormatsLoaded) {
    unawaited(initializeDateFormatting());
    _dateFormatsLoaded = true;
  }
}

bool _dateFormatsLoaded = false;

/// [time] as hours and minutes in [locale]: the locale's 24-hour form if
/// [use24Hour], else its 12-hour form, such as "9:41 AM".
String formatClockTime(
  DateTime time,
  String locale, {
  required bool use24Hour,
}) {
  if (use24Hour) {
    return DateFormat.Hm(locale).format(time);
  }
  final DateFormat local = DateFormat.jm(locale);
  // Some locales write the time in 24 hours by default; the phone asked for
  // 12.
  if (local.pattern!.contains('H')) {
    final String? periodFirst = _periodFirst12Hour[locale.split('_').first];
    // Otherwise with a narrow no-break space, as the 12-hour locales write
    // it.
    return DateFormat(periodFirst ?? 'h:mm\u202Fa', locale).format(time);
  }
  return local.format(time);
}

/// 12-hour patterns for languages whose default is 24 hours and that put
/// the period before the time, as the phone does: Japanese "午後9:05", with
/// 0 to 11 hours, and Chinese "下午9:05".
const Map<String, String> _periodFirst12Hour = <String, String>{
  'ja': 'aK:mm',
  'zh': 'ah:mm',
};

/// [time]'s date in [locale], with the weekday and the month's name, such
/// as "Monday, November 30, 2026".
String formatClockDate(DateTime time, String locale) =>
    DateFormat.yMMMMEEEEd(locale).format(time);
