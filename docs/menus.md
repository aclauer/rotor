# Menus and navigation

## App structure

- `RotorApp` (`lib/src/rotor_app.dart`) provides the theme and the layout, and builds a `WidgetsApp` whose builder wraps the app's `Navigator` in one `DeviceShell` (`lib/src/navigation/device_shell.dart`).
- `DeviceShell` puts the navigator in the `DeviceFrame` as the screen, next to one `ClickWheel`. The device and the wheel are built once; screens are routes on the navigator and draw only what's inside the screen.
- The first route is `RotorApp.root`, `MenuTree.main` by default.

## Menu tree

The menus are data, in `lib/src/menu/`:

- `ScreenSpec` is what a screen shows: a `ListSpec` (a list), a `ClockSpec` (the clock) or an `EmptySpec` (a title bar only, for items that don't do anything yet).
- A `ListItem` is one row: a title, optional detail text on the right (such as a count), and the `ScreenSpec` it `opens`. It shows a chevron when it opens something, unless `showsChevron` says otherwise. `StaticListSource` leaves `hidden` items out; other sources leave out their own.
- `MenuTree` (`menu_tree.dart`) is the whole tree:
  - Main: Music, Podcasts, Stats, Extras, Settings, Shuffle Songs, and Now Playing, which is hidden for now. Shuffle Songs has no chevron.
  - Music: Playlists, Artists, Albums, Songs, Liked Songs, Search.
  - Extras: Clock, which opens the [clock](#clock-screen).
  - Everything else opens an `EmptySpec` with the item's name.
- `screenFor(spec)` (`lib/src/screens/screen_route.dart`) turns a spec into its screen, and `ScreenRoute` opens it with a short slide from the right.

To reorder or add a menu item, change `MenuTree`. No screen code changes.

## List data

A `ListSpec` either holds fixed `items` (`ListSpec.new`) or a function that makes a `ListSource` (`ListSpec.source`).

- A `ListSource` is a `ValueListenable<ListRows>`. `ListRows` holds the rows loaded so far, whether more are loading, and, if loading failed, the error and an optional `errorMessage` for the user (such as "This playlist can't be opened").
- The list screen makes the source when it opens, listens to it, and disposes it when it closes. A route keeps its spec; if the screen gets a new spec anyway (a hot reload after editing `MenuTree`), it disposes the old source and starts over with a new one.
- As the highlight moves, the screen calls `request(count)` with the highlight's index plus a screenful, so a source can load a page at a time, only as far as the user scrolls.
- Fixed items use `StaticListSource`, which leaves out hidden items.

The rules a source follows:

- Its rows never include hidden items.
- When loading fails, it sets `error` and clears `isLoading`, keeping the rows it had.
- A `request` after an error, for more rows than it has, tries again. The screen never asks after an error by itself: only a turn past the last row retries, once per error.
- It may notify its listeners at any time, including from inside `request`.

What the screen shows:

- **Loading the first rows:** an empty list. Steps do nothing.
- **Loading more:** the rows so far, then a "Loading…" line, scrolled into view along with the last row when it's highlighted. A turn past the last loaded row asks the source for more and doesn't tick, since the highlight didn't move. Once the rows arrive, the next turn moves on. The screen asks for a screenful ahead, so this is rare.
- **Failed with no rows:** the `errorMessage` centered on the screen, or "Couldn't load this list" if there's none.
- **Failed after some rows:** those rows stay, followed by the message on its own line, which can't be highlighted and comes into view with the last row. A turn past the last row retries once; if loading fails again, the next turn past the end retries once more.
- **An empty list:** nothing. Steps and the center button do nothing.

## List screen

`ListScreen` (`lib/src/screens/list_screen.dart`) shows:

- the title bar with the spec's title
- one row per item, `listRowHeight` tall, with the title on the left in `listTextStyle`, and the detail text in `listDetailTextStyle` and the chevron on the right
- the highlighted row filled with `selectionGradient`, its title in `listSelectedTextStyle`, and its detail and chevron in `selectionForegroundColor`

Scrolling:

- The list shows only whole rows. The space left below the last row that fits stays empty, so the screen's height doesn't have to be a multiple of the row height.
- When the highlight would leave the screen, the list jumps by whole rows just far enough to keep it fully visible, as the hardware does.
- Touch scrolling is off; the wheel drives the list.
- The highlight stays where it was while another screen is on top, so going back returns to the same row.

Art panel: see [Device layout](device-layout.md#art-panel).

`EmptyScreen` shows only the title bar.

## Clock screen

`ClockScreen` (`lib/src/screens/clock_screen.dart`) shows the title bar "Clock", then the time in `clockTimeTextStyle` with the date below it in `clockDateTextStyle`, centered. Both scale down to fit a narrow screen.

- **Format.** The time and date follow the phone's locale (`PlatformDispatcher.locale`), formatted with `package:intl`, which has the date formats of every locale. A locale `intl` doesn't have falls back to its language, then to US English. The app's `Localizations` aren't used, since the app doesn't declare its supported locales. The screen redraws when the phone's locale changes.
- **12 or 24 hours.** `MediaQuery.alwaysUse24HourFormatOf` picks the locale's 24-hour form, such as "21:05", or its 12-hour form, such as "9:05 PM", even in a locale whose default is 24 hours. The date has the weekday and the month's name, such as "Monday, November 30, 2026".
- **Updates.** A timer fires at each minute boundary; each time, the screen reads the time and sets the next timer from it, so it can't drift. It also redraws when the app comes back to the foreground, since timers don't run while it's suspended. The timer is cancelled when the screen closes.
- **Time source.** The screen reads the time from `ClockSpec.now`, `DateTime.now` by default. Tests pass a fixed time or one that follows the test's fake time.
- **Wheel.** Steps do nothing and don't tick, the center button does nothing, and MENU goes back.

## Wheel input

The shell owns a `WheelRouter` (`lib/src/navigation/wheel_router.dart`).

- Each screen wraps itself in a `WheelInput` with its step and center button callbacks. The input registers with the router together with its route.
- The router sends each step and center press to the input whose route is current. A screen that is covered, or sliding out after going back, gets nothing.
- **Steps.** Clockwise (+1) moves the highlight down. The step callback returns whether the highlight moved, so the wheel plays exactly one tick per move, and none at the top or bottom of a list or on a screen with nothing to move.
- **Center button.** Opens the highlighted item's `opens` spec. A row that opens nothing does nothing.
- **Screen readers.** A `WheelInput` also gives the wheel's screen reader value: the highlighted row, with the rows above and below as the decreased and increased values. The router tells the shell after the frame, and the shell updates the wheel.
- Previous, Next and Play/Pause do nothing yet.

## Going back

- MENU calls `Navigator.maybePop`, which is also what the Android back gesture does, so the two always behave the same. A screen that needs to handle going back itself can use a `PopScope`, and both MENU and back follow it.
- The root route is wrapped in `PopScope(canPop: false)`. On the main menu, MENU and the back gesture do nothing, and the back gesture doesn't close the app.

## Tests

- `test/navigation/navigation_test.dart` drives the whole app with simulated wheel turns and taps: every menu item opens and MENU comes back, one tick per move and none at the ends, steps reach only the screen on top, MENU and the Android back gesture at the root, and the screen reader adjustments.
- `test/screens/clock_screen_test.dart` checks the clock at a fixed time, in other locales and in 12 and 24 hours, the update at each minute boundary and on resume, that the timer is cancelled when the screen closes, and that the wheel does nothing but MENU. It has golden images of the clock (`test/screens/goldens/`).
- `test/screens/list_screen_test.dart` checks scrolling a long list, async sources, the art panel and the rows, and has golden images of the Music menu and of a long list scrolled down (`test/screens/goldens/`). Golden images are made on Linux only; see [Device layout](device-layout.md#golden-images).
