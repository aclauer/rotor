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

`StopwatchScreen` (`lib/src/extras/stopwatch_screen.dart`) shows the title bar "Stopwatch", then a line that says "Paused" while the stopwatch is paused with a time, and nothing while it runs or is reset, as on the iPod (the line keeps its height, so the time never moves), then the time run in `clockTimeTextStyle`, as minutes, seconds and hundredths ("01:02.34", with the hours first from an hour on, "1:02:03.45"). Below it, in `clockDateTextStyle`, is the caption "⏭ Lap" until the first lap (the ⏭ is painted with the click wheel's own next icon, `NextIcon` with `transportIconPath`, in the caption's color, so it never shows as a color emoji), then the current lap's number and time. Then come the laps, newest first. Each lap has two lines: "Lap 3" and its split (the time since the lap before), then the song that was playing with its artist ("Song · Artist") and the total time at that lap, in the detail style.

| Control | What it does |
|---|---|
| Center | Starts the stopwatch, or pauses it while it runs |
| ⏭ while running | Records a lap |
| ⏭ while paused with a time | Nothing: it never skips the song while the stopwatch has a time |
| ⏭ while reset | Skips to the next track, as on every screen |
| Hold center while paused | Resets to zero, saving a run with laps to Logs, with the time since the last lap as its last lap |
| Hold center otherwise | Nothing, and letting go isn't a press |
| Wheel | Scrolls the laps when they don't all fit |
| MENU | Goes back; the stopwatch keeps running |

Start, pause, a lap and a reset each play one tick. While the stopwatch has a time, a screen reader hears ⏭ as "Lap". The time itself is left out of the semantics tree (it changes every frame); the wheel's value says the state, the time in whole seconds and the laps, such as "Running, 1 minute 2 seconds, 3 laps".

- **The song.** A lap keeps the title and artist of the song in the playback state when it's recorded (`PlayerState.trackName` and `artistName`), or "—" when nothing is playing or the player is paused.
- **Time.** `RotorStopwatch` (`lib/src/extras/stopwatch.dart`) keeps the time banked before the last start and when it last started, and works out the time from the clock each time it's read, never from frames or timers, so it stays right in the background and while the screen is closed. It reads `clock.now()` (package:clock), so tests run it in fake time, or a given `now`.
- **The clock moving.** The time never goes down. If the phone's clock goes back, the stopwatch keeps the most time it has shown, banks it and counts on from the new clock time; a lap recorded then has a split of zero, never less. A clock that jumps forward, such as after a time zone or manual change, counts the jump as time run, the same as time spent away from the app.
- **Leaving the screen.** The stopwatch belongs to `RotorApp`, which provides it with `StopwatchScope`, so it keeps running after MENU, as on the iPod. Only the time and the line under it (`StopwatchTime`) redraw on every frame while the stopwatch runs and the screen is in view, with a ticker that stops when it's paused or covered; the rest of the screen rebuilds when the stopwatch changes.
- **Closing the app.** The run in progress (when it started, the time banked, when it last started counting, the most time shown and the laps) is saved as JSON under `stopwatch_state` in the settings store on every change, and read back when the app starts, so a run survives the app being closed. A running stopwatch counts the time it was closed. A reset removes it, and a saved run that can't be read starts reset.

### Logs

Resetting a run that has laps saves it as a `StopwatchSession`: when it first started, its total and its laps with their songs. As on the iPod, the time since the last lap is saved as one more lap, with the song playing at the reset, so the laps add up to the total; a reset right after a lap adds no empty lap. Logs lists the sessions newest first, each titled with its date and start time, such as "Dec 10, 7:52 AM" (`StopwatchLogs.sessionTitle`, in the phone's locale and 12/24-hour setting, like the clock), with its total; it says "No logs" while there are none. A session opens its rows under the same title: Total, then each lap as "1. Song · Artist" with its split (a screen reader also hears the total at that lap).

- **Clear Logs.** The last row of Logs, while there are any, is Clear Logs. It opens "Clear Logs?" (`StopwatchLogs.confirmClear`), as Log Out asks: Cancel, highlighted when it opens so a stray press changes nothing, then Clear Logs, which removes every session (`RotorStopwatch.clearLogs`) and goes back to Logs, now empty. Cancel and MENU go back without clearing. The rows follow the stopwatch, so Logs changes as soon as they're cleared.

- The last 20 sessions (`RotorStopwatch.maxLogs`) are kept, saved as JSON text under `stopwatch_logs` in the settings store (`RotorSettings.stopwatchLogs`), on the phone only. Text that can't be read reads as no logs, and entries that can't be read are left out, including times that are negative or longer than 1,000 days and laps whose split is longer than their total.
- A run reset without laps saves nothing.

## Tests

- `test/screens/clock_screen_test.dart` checks the clock at a fixed time, in other locales and in 12 and 24 hours, the update at each minute boundary and on resume, that the timer is cancelled when the screen closes, and that the wheel does nothing but MENU. It has golden images of the clock (`test/screens/goldens/`).
- `test/extras/stopwatch_test.dart` checks the stopwatch in fake time: the time format and the spoken time, running from the clock (with no reads in between, as in the background), pausing and resuming, the clock going back (after 10 seconds, and by less than a lap's split) and jumping forward, laps and their splits, totals, songs and artists, resetting only while paused, the last split saved at a reset so the laps add up to the total (and no empty lap right after a lap), clearing the logs, saving and reading the run in progress across a relaunch (running and paused, and damaged), saving and reading the logs, keeping the last 20, and logs that can't be read or hold values out of range.
- `test/extras/stopwatch_screen_test.dart` drives the app: the Stopwatch menu, starting and pausing, laps with the song and artist playing (and "—" with nothing playing), ⏭ doing nothing while paused and skipping only once reset, the "⏭ Lap" caption, the wheel's spoken value and the time left out of the semantics tree, the stopwatch running on after MENU, a hold doing nothing while running and resetting while paused, the session in Logs with its last split, a session titled with its date and start time in Logs and on its screen, Clear Logs with Cancel first (Cancel and MENU keeping the logs), "Paused" above the time only while paused, the painted ⏭ in the caption, the empty Logs, and scrolling the laps with the wheel.
