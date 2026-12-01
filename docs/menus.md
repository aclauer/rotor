# Menus and navigation

## App structure

- `RotorApp` (`lib/src/rotor_app.dart`) provides the theme and the layout, and builds a `WidgetsApp` whose builder wraps the app's `Navigator` in one `DeviceShell` (`lib/src/navigation/device_shell.dart`).
- `DeviceShell` puts the navigator in the `DeviceFrame` as the screen, next to one `ClickWheel`. The device and the wheel are built once; screens are routes on the navigator and draw only what's inside the screen.
- The first route is `RotorApp.root`, `MenuTree.main` by default.

## Menu tree

The menus are data, in `lib/src/menu/`:

- `ScreenSpec` is what a screen shows: a `ListSpec` (a list), a `ClockSpec` (the clock) or an `EmptySpec` (a title bar only, for items that don't do anything yet).
- A `ListItem` is one row: a title, optional detail text on the right (such as a count), and the `ScreenSpec` it `opens`, or an `onSelect` action that runs in place instead (such as Log In). It shows a chevron when it opens something and has no `onSelect`, unless `showsChevron` says otherwise. A row whose `toggles` names a setting shows On or Off as its detail, and the center button changes it (see [Feedback and settings](feedback-and-settings.md#the-settings-menu)). Detail text longer than 45% of the row ends with an ellipsis, so the title always has room. `StaticListSource` leaves `hidden` items out; other sources leave out their own.
- `MenuTree` (`menu_tree.dart`) is the whole tree:
  - Main: Music, Podcasts, Stats, Extras, Settings, Shuffle Songs, and Now Playing, which is hidden for now. Shuffle Songs has no chevron.
  - Music: Playlists, Artists, Albums, Songs, Liked Songs, Search (`musicItems`), once logged in to Spotify. See [Spotify library menus](#spotify-library-menus).
  - Podcasts: the saved shows, once logged in.
  - Settings: Haptics and Click Sound, both toggles, then Spotify.
  - Extras: Clock, which opens the [clock](#clock-screen).
  - Stats (`StatsMenu` in `lib/src/stats/stats_menu.dart`): see [Stats](#stats).
  - Everything else opens an `EmptySpec` with the item's name.
- `screenFor(spec)` (`lib/src/screens/screen_route.dart`) turns a spec into its screen, and `ScreenRoute` opens it with a short slide from the right.

To reorder or add a menu item, change `MenuTree`. No screen code changes.

## List data

A `ListSpec` either holds fixed `items` (`ListSpec.new`) or a function that makes a `ListSource` (`ListSpec.source`). The function gets the list screen's `BuildContext`, so it can find what it needs above the screen, such as the `SpotifyScope`; in the const `MenuTree` it's a static function.

- A `ListSource` is a `ValueListenable<ListRows>`. `ListRows` holds the rows loaded so far, whether more are loading, and, if loading failed, the error and an optional `errorMessage` for the user (such as "This playlist can't be opened").
- The list screen makes the source when it opens, listens to it, and disposes it when it closes. A route keeps its spec; if the screen gets a new spec anyway (a hot reload after editing `MenuTree`), it disposes the old source and starts over with a new one.
- As the highlight moves, the screen calls `request(count)` with the highlight's index plus a screenful, so a source can load a page at a time, only as far as the user scrolls.
- Fixed items use `StaticListSource`, which leaves out hidden items.

The rules a source follows:

- Its rows never include hidden items.
- When loading fails, it sets `error` and clears `isLoading`, keeping the rows it had.
- A `request` after an error, for more rows than it has, tries again, unless trying again can't help (such as a playlist Spotify won't share). The screen never asks after an error by itself: only a turn past the last row retries, once per `ListRows` value.
- It may ignore requests for a short while after a failure, so a list that fails fast doesn't send a request on every step (the Spotify lists wait 2 seconds). A source that ignores a retry gives the screen a new value with the same rows and notifies its listeners, so a later turn can try again.
- It may notify its listeners at any time, including from inside `request`.

What the screen shows:

- **Loading the first rows:** an empty list. Steps do nothing.
- **Loading more:** the rows so far, then a "Loading…" line, scrolled into view along with the last row when it's highlighted. A turn past the last loaded row asks the source for more and doesn't tick, since the highlight didn't move. Once the rows arrive, the next turn moves on. The screen asks for a screenful ahead, so this is rare.
- **Failed with no rows:** the `errorMessage` centered on the screen, or "Couldn't load this list" if there's none.
- **Failed after some rows:** those rows stay, followed by the message on its own line, which can't be highlighted and comes into view with the last row. A turn past the last row retries once; if loading fails again, the next turn past the end retries once more.
- **An empty list:** nothing. Steps and the center button do nothing.

## Stats

Main → Stats (`StatsMenu` in `lib/src/stats/stats_menu.dart`) is built like the Spotify library menus, on the same `RotorSpotify`, which also holds the `SpotifyStats` (see [Spotify stats](../README.md#spotify-stats)).

- **Logged out:** Stats shows the "Log in to Spotify" row (`SpotifyMenus.loginGate`), as Music does.
- **Stats:** Top Tracks, Top Artists and Recently Played.
- **Top Tracks** and **Top Artists:** 4 Weeks, 6 Months and All Time (the `SpotifyTimeRange` labels; All Time is Spotify's long-term range, about the last year of data), each a ranked list. Rows start with the rank (`1. Title`); song rows show the artists on the right.
- **Recently Played:** the last songs, newest first, with how long ago each played on the right: "Now", "5m ago", "2h ago", "3d ago" or "2w ago" (`StatsMenu.timeAgo`, using `RotorSpotify.clock`).
- Selecting a song or an artist does nothing yet.
- **Loading.** The lists are `CachedListSource`s, so they page, show errors and wait out the retry gap like the library lists, and a login that ended switches the menus to logged out. Top lists are kept in the `LibraryCache` for the session, by type and range. Recently Played is never kept: each time it opens, `LibraryCache.uncached` makes a new list that loads again, so it's always current, and logging out or in still stops it.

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

- **Format.** The time and date follow the phone's locale (`PlatformDispatcher.locale`), formatted with `package:intl`, which has the date formats of every locale. The screen uses the first locale `intl` has of language, script and country; language and script; language and country; and the language alone, else US English, so Serbian in Latin script gets `sr_Latn`. `RotorApp` loads the date formats after its first frame, so opening Clock doesn't stutter. The app's `Localizations` aren't used, since the app doesn't declare its supported locales. The screen redraws when the phone's locale changes.
- **12 or 24 hours.** `MediaQuery.alwaysUse24HourFormatOf` picks the locale's 24-hour form, such as "21:05", or its 12-hour form, such as "9:05 PM", even in a locale whose default is 24 hours. Japanese and Chinese put the period first, as the phone does ("午後9:05", "下午9:05"). The date has the weekday and the month's name, such as "Monday, November 30, 2026".
- **Updates.** A timer fires at each minute boundary; each time, the screen reads the time and sets the next timer from it, so it can't drift. It also redraws when the app comes back to the foreground, since timers don't run while it's suspended. The timer is cancelled when the screen closes.
- **Time source.** The screen reads the time from `ClockSpec.now`, `DateTime.now` by default. Tests pass a fixed time or one that follows the test's fake time.
- **Wheel.** Steps do nothing and don't tick, the center button does nothing, and MENU goes back.

## Wheel input

The shell owns a `WheelRouter` (`lib/src/navigation/wheel_router.dart`).

- Each screen wraps itself in a `WheelInput` with its step and center button callbacks. The input registers with the router together with its route.
- The router sends each step and center press to the input whose route is current. A screen that is covered, or sliding out after going back, gets nothing.
- **Steps.** Clockwise (+1) moves the highlight down. The step callback returns whether the highlight moved, so the wheel plays exactly one tick per move, and none at the top or bottom of a list or on a screen with nothing to move.
- **Acceleration.** On a list of more than 100 loaded rows and more than two screenfuls, the list screen asks a `WheelAcceleration` how many rows each step moves, so a fast spin moves up to 3 rows per step (see [Click wheel](click-wheel.md#acceleration)). It's still one tick per step. A step that would pass the first or last row stops on it; a step that starts there does nothing and doesn't tick, as before, and past the last loaded row it asks for more. Menus and other short lists always move one row per step. A list that is still loading counts once more than 100 rows are in: until then, the wheel's speed is measured but each step moves one row, and once the list qualifies the rows per step climb 2, then 3, never jumping straight from 1 to 3. `ListScreen.acceleration` holds the tuning.
- **Loading ahead of a fast spin.** While the wheel turns at least as fast as the first acceleration band, the screen asks its source for 32 steps' worth of rows at the fastest band past the highlight (about half a second of spinning), on top of the usual screenful. This starts before a loading list is long enough to accelerate, so a long Spotify list loads its first pages early and qualifies within the first dozen or so rows of a fast spin. A source that loads more slowly than the spin moves can still make it stop on the last loaded row until the next page arrives.
- **Screen reader adjustments** go to the input's `onAdjust`. A list moves exactly one row for each, so the row the screen reader announced as the next value is right, and they never count towards the wheel's speed.
- **Center button.** Runs the highlighted item's `onSelect`, changes the setting a toggle row names, or else opens its `opens` spec. A row with none of these does nothing.
- **Screen readers.** A `WheelInput` also gives the wheel's screen reader value: the highlighted row, with the rows above and below as the decreased and increased values. The router tells the shell after the frame, and the shell updates the wheel.
- Previous, Next and Play/Pause do nothing yet.

## Going back

- MENU calls `Navigator.maybePop`, which is also what the Android back gesture does, so the two always behave the same. A screen that needs to handle going back itself can use a `PopScope`, and both MENU and back follow it.
- The root route is wrapped in `PopScope(canPop: false)`. On the main menu, MENU and the back gesture do nothing, and the back gesture doesn't close the app.

## Spotify library menus

The Spotify parts of the menus live in `lib/src/library/`.

- `RotorSpotify` holds the `SpotifyAccount` (logged in or out, the profile, and the last login error), the `SpotifyLibrary`, and a `LibraryCache`. `RotorApp(spotify: …)` provides it to the screens in a `SpotifyScope`; `main.dart` builds the real one and starts the account. Without one, the menus act as logged out.
- `SpotifyMenus` has the functions `MenuTree` passes to `ListSpec.source`, and makes the rows:

| Menu | Rows | Detail | Opens |
|---|---|---|---|
| Music, Podcasts (logged out) | Log in to Spotify | | starts the login; a failed login's message shows below the row |
| Playlists | the user's playlists | song count, only for playlists whose songs Rotor can list (the rows are made again when the profile loads) | the songs |
| Artists | followed artists | | their albums, singles and compilations (year), then the songs |
| Albums | saved albums | artist | the songs |
| Songs | liked songs, A–Z by title, then artist, ignoring case | artist | |
| Liked Songs | liked songs, most recently saved first | artist | |
| Podcasts | saved shows | | the episodes (length) |
| Settings → Spotify | the account's name and Log Out, or Log In | | |

- **Logging in and out.** `LoginGateSource` shows the logged-out rows, or the logged-in source, which it makes again for each login. While a login runs, "Loading…" shows below the row. Any failure, including one from the phone's secure storage, shows a message and leaves the rows usable. Logging out from Settings → Spotify, or a Spotify request failing because the login ended (`SpotifySessionExpired`, `SpotifyNotLoggedIn`), switches the menus to logged out.
- **Playlists Spotify won't share.** Spotify only lists the songs of playlists the user owns or collaborates on. Opening another one shows "Spotify doesn't share this playlist's songs." without a request when the owner says so (`SpotifyMenus.unreadablePlaylist`, the one place that handles them), or after Spotify answers 403 when the profile isn't loaded.
- **Caching.** Each list is a `CachedList`, loaded a page at a time as far as the screen asks and kept for the app session, so going back to a list doesn't load it again. Liked Songs and Songs share one list; Songs loads every page and then sorts. A list stops before its next page when no screen shows it any more (such as MENU while Songs loads), and picks up from there when asked again. Logging in or out clears the cache and cancels every list in it, so a page that arrives afterwards is dropped, and a screen still showing one says the login ended instead of "Loading…".
- **Errors.** `CachedListSource` follows the `ListSource` contract, with the Spotify exception's message as the `errorMessage`. A playlist Spotify won't share and a 404 aren't retried. After any other failure, requests are ignored for 2 seconds (`CachedList.retryGap`, with an injectable clock), or for as long as Spotify asked after a rate limit (`SpotifyRateLimited.retryAfter`), if that's longer. Then the next request tries again.
- Selecting a song or an episode does nothing yet.

## Tests

- `test/navigation/navigation_test.dart` drives the whole app with simulated wheel turns and taps: every menu item opens and MENU comes back, one tick per move and none at the ends, steps reach only the screen on top, MENU and the Android back gesture at the root, and the screen reader adjustments.
- `test/screens/clock_screen_test.dart` checks the clock at a fixed time, in other locales and in 12 and 24 hours, the update at each minute boundary and on resume, that the timer is cancelled when the screen closes, and that the wheel does nothing but MENU. It has golden images of the clock (`test/screens/goldens/`).
- `test/settings/settings_screen_test.dart` checks the Settings toggles; see [Feedback and settings](feedback-and-settings.md#tests).
- `test/stats/stats_menu_test.dart` drives the Stats menus with a fake `SpotifyStats` and `SpotifyAuth`: logging in from the Log in row, the ranked lists and recently played times, paging, errors and the retry gap, caching, and a lost login, with golden images of a top tracks list, Recently Played and the logged-out row (`test/stats/goldens/`). `test/spotify/spotify_stats_test.dart` checks the Web API requests and parsing against made-up JSON fixtures.
- `test/screens/list_screen_test.dart` checks scrolling a long list, acceleration (fast and slow spins, stopping at either end, which lists accelerate, the main menu, screen reader adjustments, and a list loaded in pages), async sources, the art panel and the rows, and has golden images of the Music menu and of a long list scrolled down (`test/screens/goldens/`). Golden images are made on Linux only; see [Device layout](device-layout.md#golden-images).
- `test/library/` checks the Spotify menus on a fake library and login: logging in and out, every library list and what it opens, the followed-playlist message, paging, the cache, errors and the retry gap. It has golden images of the logged-out Music menu, Liked Songs and the followed-playlist message (`test/library/goldens/`).
