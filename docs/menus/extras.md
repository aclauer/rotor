# Extras

## Clock screen

`ClockScreen` (`lib/src/screens/clock_screen.dart`) shows the title bar "Clock", then the time in `clockTimeTextStyle` with the date below it in `clockDateTextStyle`, centered. Both scale down to fit a narrow screen.

- **Format.** The time and date follow the phone's locale (`PlatformDispatcher.locale`), formatted with `package:intl`, which has the date formats of every locale. The screen uses the first locale `intl` has of language, script and country; language and script; language and country; and the language alone, else US English, so Serbian in Latin script gets `sr_Latn`. `RotorApp` loads the date formats after its first frame, so opening Clock doesn't stutter. The app's `Localizations` aren't used, since the app doesn't declare its supported locales. The screen redraws when the phone's locale changes.
- **12 or 24 hours.** `MediaQuery.alwaysUse24HourFormatOf` picks the locale's 24-hour form, such as "21:05", or its 12-hour form, such as "9:05 PM", even in a locale whose default is 24 hours. Japanese and Chinese put the period first, as the phone does ("午後9:05", "下午9:05"). The date has the weekday and the month's name, such as "Monday, November 30, 2026".
- **Updates.** A timer fires at each minute boundary; each time, the screen reads the time and sets the next timer from it, so it can't drift. It also redraws when the app comes back to the foreground, since timers don't run while it's suspended. The timer is cancelled when the screen closes.
- **Time source.** The screen reads the time from `ClockSpec.now`, `DateTime.now` by default. Tests pass a fixed time or one that follows the test's fake time.
- **Wheel.** Steps do nothing and don't tick, the center button does nothing, and MENU goes back.

## Tests

- `test/screens/clock_screen_test.dart` checks the clock at a fixed time, in other locales and in 12 and 24 hours, the update at each minute boundary and on resume, that the timer is cancelled when the screen closes, and that the wheel does nothing but MENU. It has golden images of the clock (`test/screens/goldens/`).
