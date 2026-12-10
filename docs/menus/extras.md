# Extras

## Clock screen

`ClockScreen` (`lib/src/screens/clock_screen.dart`) shows the title bar "Clock", then the time in `clockTimeTextStyle` with the date below it in `clockDateTextStyle`, centered. Both scale down to fit a narrow screen.

- **Format.** The time and date follow the phone's locale (`PlatformDispatcher.locale`), formatted with `package:intl`, which has the date formats of every locale. The screen uses the first locale `intl` has of language, script and country; language and script; language and country; and the language alone, else US English, so Serbian in Latin script gets `sr_Latn`. `RotorApp` loads the date formats after its first frame, so opening Clock doesn't stutter. The app's `Localizations` aren't used, since the app doesn't declare its supported locales. The screen redraws when the phone's locale changes.
- **12 or 24 hours.** `MediaQuery.alwaysUse24HourFormatOf` picks the locale's 24-hour form, such as "21:05", or its 12-hour form, such as "9:05 PM", even in a locale whose default is 24 hours. Japanese and Chinese put the period first, as the phone does ("午後9:05", "下午9:05"). The date has the weekday and the month's name, such as "Monday, November 30, 2026".
- **Updates.** A timer fires at each minute boundary; each time, the screen reads the time and sets the next timer from it, so it can't drift. It also redraws when the app comes back to the foreground, since timers don't run while it's suspended. The timer is cancelled when the screen closes.
- **Time source.** The screen reads the time from `ClockSpec.now`, `DateTime.now` by default. Tests pass a fixed time or one that follows the test's fake time.
- **Wheel.** Steps do nothing and don't tick, the center button does nothing, and MENU goes back.

## Stopwatch

Extras → Stopwatch (`MenuTree.stopwatch`) has two rows, as on the iPod: Timer, which opens the stopwatch, and Logs, the runs saved so far.

### Timer

`StopwatchScreen` (`lib/src/extras/stopwatch_screen.dart`) shows the title bar "Stopwatch", then the time run in `clockTimeTextStyle`, as minutes, seconds and hundredths ("01:02.34", with the hours first from an hour on, "1:02:03.45"). With laps, the current lap's number and time is below it in `clockDateTextStyle`, then the laps, newest first. Each lap has two lines: "Lap 3" and its split (the time since the lap before), then the song that was playing and the total time at that lap, in the detail style.

| Control | What it does |
|---|---|
| Center | Starts the stopwatch, or pauses it while it runs |
| ⏭ while running | Records a lap |
| ⏭ while paused | Skips to the next track, as on every screen |
| Hold center while paused | Resets to zero, saving a run with laps to Logs |
| Hold center while running | A press: pauses |
| Wheel | Scrolls the laps when they don't all fit |
| MENU | Goes back; the stopwatch keeps running |

Start, pause, a lap and a reset each play one tick. A screen reader hears ⏭ as "Lap" while the stopwatch runs, and the wheel's value is the state, such as "Running, 3 laps".

- **The song.** A lap keeps the title of the song in the playback state when it's recorded (`PlayerState.trackName`), or "—" when nothing is playing or the player is paused.
- **Time.** `RotorStopwatch` (`lib/src/extras/stopwatch.dart`) keeps the time banked before the last start and when it last started, and works out the time from the clock each time it's read, never from frames or timers, so it stays right in the background and while the screen is closed. A clock that goes back counts as no time. It reads `clock.now()` (package:clock), so tests run it in fake time, or a given `now`.
- **Leaving the screen.** The stopwatch belongs to `RotorApp`, which provides it with `StopwatchScope`, so it keeps running after MENU, as on the iPod. The screen redraws on every frame while the stopwatch runs and the screen is in view, with a ticker that stops when it's paused or covered. Runs aren't kept across launches.

### Logs

Resetting a run that has laps saves it as a `StopwatchSession`: when it first started, its total and its laps with their songs. Logs lists the sessions newest first, each with its date and start time (in the phone's locale and 12/24-hour setting, like the clock) and its total; it says "No logs" while there are none. A session opens its rows: Total, then each lap as "1. Song" with its split (a screen reader also hears the total at that lap).

- The last 20 sessions (`RotorStopwatch.maxLogs`) are kept, saved as JSON text under `stopwatch_logs` in the settings store (`RotorSettings.stopwatchLogs`), on the phone only. Text that can't be read reads as no logs, and entries that can't be read are left out.
- A run reset without laps saves nothing.

## Tests

- `test/screens/clock_screen_test.dart` checks the clock at a fixed time, in other locales and in 12 and 24 hours, the update at each minute boundary and on resume, that the timer is cancelled when the screen closes, and that the wheel does nothing but MENU. It has golden images of the clock (`test/screens/goldens/`).
- `test/extras/stopwatch_test.dart` checks the stopwatch in fake time: the time format, running from the clock (with no reads in between, as in the background), pausing and resuming, a clock that goes back, laps and their splits, totals and songs, resetting only while paused, saving and reading the logs, keeping the last 20, and logs that can't be read.
- `test/extras/stopwatch_screen_test.dart` drives the app: the Stopwatch menu, starting and pausing, laps with the song playing (and "—" with nothing playing), ⏭ skipping while paused, the stopwatch running on after MENU, resetting with a hold, the session in Logs, the empty Logs, and scrolling the laps with the wheel.
