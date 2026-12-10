# Menus and navigation

## App structure

- `RotorApp` (`lib/src/rotor_app.dart`) provides the theme and the layout, and builds a `WidgetsApp` whose builder wraps the app's `Navigator` in one `DeviceShell` (`lib/src/navigation/device_shell.dart`).
- `DeviceShell` puts the navigator in the `DeviceFrame` as the screen, next to one `ClickWheel`. The device and the wheel are built once; screens are routes on the navigator and draw only what's inside the screen.
- The first route is `RotorApp.root`, `MenuTree.main` by default.

## Menu tree

The menus are data, in `lib/src/menu/`:

- `ScreenSpec` is what a screen shows: a `ListSpec` (a list), a `ClockSpec` (the clock), the `NowPlayingSpec` (see [Now Playing](now-playing.md)) or an `EmptySpec` (a title bar only, for items that don't do anything yet).
- A `ListItem` is one row: a title, optional detail text on the right (such as a count), and the `ScreenSpec` it `opens`, or an `onSelect` action that runs in place instead (such as Log In). It shows a chevron when it opens something and has no `onSelect`, unless `showsChevron` says otherwise. A row whose `toggles` names a setting shows On or Off as its detail, and the center button changes it (see [Feedback and settings](feedback-and-settings.md#the-settings-menu)). Detail text longer than 45% of the row ends with an ellipsis, so the title always has room. A row's `onHold` runs when the center button is held on it, such as to open the [library options](#library-options) of a song or an album. `StaticListSource` leaves `hidden` items out; other sources leave out their own.
- `MenuTree` (`menu_tree.dart`) is the whole tree:
  - Main (`mainItems`): Music, Podcasts, Stats, Extras, Settings, Shuffle Songs, and Now Playing, which shows only while Spotify has a track loaded (`NowPlayingGateSource`). Shuffle Songs has no chevron.
  - Music: Playlists, Artists, Albums, Songs, Liked Songs, Search (`musicItems`), once logged in to Spotify. See [Spotify library menus](#spotify-library-menus). Search opens the [search screen](#search), which isn't a list, through its `onSelect`, with a chevron.
  - Podcasts: the saved shows, once logged in.
  - Settings: Haptics, Click Sound and Large Text, all toggles, then Spotify.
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
- **Stats:** Top Tracks, Top Artists, Recently Played and Charts.
- **Top Tracks** and **Top Artists:** 4 Weeks, 6 Months and 1 Year (the `SpotifyTimeRange` labels; 1 Year is Spotify's long-term range, about the last year of data), each a ranked list. Rows start with the rank (`1. Title`); song rows show the artists on the right.
- **Recently Played:** the last songs, newest first, with how long ago each played on the right: "Now", "5m ago", "2h ago", "3d ago" or "2w ago" (`StatsMenu.timeAgo`, using `RotorSpotify.clock`).
- **Selecting a song** in a top tracks list or in Recently Played plays it on its own, as a song from Search does (the row's `onSelect` is `SpotifyMenus.trackRow`'s). If the play fails, the list stays and the error shows in the error bar. Song rows have no chevron, as elsewhere. A top list has no Spotify context, and Rotor doesn't know where a recently played song sits in the playlist or album it played from, which `PlayRequest.inContext` needs (see [Playback](playback.md#playing-a-selection)), so both play the song alone.
- **Selecting an artist** in a top artists list opens their albums, then the songs, as in Music → Artists (the row opens what `SpotifyMenus.artistRow`'s does, titled with the artist's name).
- **Holding the center button** on a song in Top Tracks or Recently Played opens its [library options](#library-options).
- **Loading.** The lists are `CachedListSource`s, so they page, show errors and wait out the retry gap like the library lists, and a login that ended switches the menus to logged out. Top lists are kept in the `LibraryCache` for the session, by type and range. Recently Played is never kept: each time it opens, `LibraryCache.uncached` makes a new list that loads again, so it's always current, and logging out or in still stops it.

### Charts

Stats → Charts (`StatsCharts` in `lib/src/stats/charts/stats_charts.dart`) lists the charts; selecting one opens it full screen (`ChartSpec`, shown by `ChartScreen`).

- **The screen.** The title bar has the chart's name. Below it, a line has the period on the left (the time range, or the chart's fixed span) and the chart's place on the right ("2 of 7"). The chart fills the middle, and a caption at the bottom gives the highlighted bar's exact value, such as "Mostly 2010s: 11 of 20 songs".
- **The wheel** moves to the previous or next chart, with a tick; a step past the first or last does nothing and doesn't tick. **The center button** moves a chart that uses a time range to the next one, 4 Weeks, 6 Months, 1 Year and back to 4 Weeks, with a tick. The range stays as the wheel moves between charts, so turning through them compares one period, and pressing the center button on one chart compares periods. On a chart with a fixed span, it does nothing. **MENU** goes back to the list.
- **The look** follows the progress bar: every bar sits on the progress bar's track. The highlighted bar is filled like the progress bar and the others with the theme's `chartBarGradient`. A ranking's longest bar is full, unless the chart sets a `scale`, such as 1 for shares of a whole. Bars are sized to whole points, so their edges stay crisp. The value of the highlighted bar is always in the caption, rather than picked with the wheel, since the wheel moves between charts. Ranking charts also show each bar's value beside it.
- **Text size.** Like the list rows, the chart's text ignores the phone's text size (`TextScaler.noScaling`) and follows Large Text through the theme. A caption that starts with a name, such as Top Albums' album, cuts the name with an ellipsis so the value after it shows in full; other captions shrink to fit.
- **Shares** shown as percentages add up to 100%: the second part of a split bar, and Artist Share's Other bar, are the rest of 100%.
- **Screen readers** read the chart as one label: the chart, the period, every bar's label and value, and the caption (`ChartData.semanticsLabel`). The period line and the caption aren't read on their own, so they're read once. The wheel's value is the chart's name, with the next and previous charts' names.
- **Loading, empty and errors.** While the data loads, the chart shows "Loading…". A chart with nothing to show, or a failed load, shows its message in place of the chart, without a caption. Opening a chart again after a failure asks the failed lists to load again, unless trying again can't help; within a list's retry gap, the request is ignored. Without Spotify, it says it isn't logged in.

The charts, all from lists Rotor already loads:

| Chart | Range | Data |
|-------|-------|------|
| Top Albums | 4 Weeks / 6 Months / 1 Year | Up to six albums with the most top songs, with each album's number of songs. |
| Musical Age | 4 Weeks / 6 Months / 1 Year | The release decades of the top songs, from their albums' release dates, as columns from the earliest decade to the latest. Decades before the last seven share an "Older" column. |
| Artist Share | 4 Weeks / 6 Months / 1 Year | How the top songs spread over their first credited artists: the five with the most songs, then "Other". A full bar is 100%. |
| Song Lengths | 4 Weeks / 6 Months / 1 Year | The top songs in columns of a minute, from under 2 to 6 and over, with the longest song's length in the caption. |
| Explicit | 4 Weeks / 6 Months / 1 Year | The share of the top songs Spotify marks explicit. |
| Fresh vs Familiar | 4 Weeks vs 1 Year | The share of the 4-week top songs that aren't among the 1-year top songs. |
| Library Growth | Last 12 Months | Liked songs saved in each of the last 12 months, by their `added_at`, in local time. |

The top list charts cover the first page of each top list, ranks 1 to 50 (`StatsCharts.sample`), loading pages until one reaches rank 50. Pages loaded later by scrolling a top list are left out, so a chart doesn't change with how far the list was scrolled. There's no genre chart: Spotify still documents `genres` on artist objects, but sends it empty to this app. Library Growth loads Liked Songs a page at a time until a page reaches back past the first month.

**Data.** Each chart's data is a pure function in `ChartMath` (`lib/src/stats/charts/chart_math.dart`) that returns a `ChartData`: the style (`bars`, `columns` or `split`), the bars, the highlighted bar and the caption. A `ChartSource` loads the `CachedList`s the chart needs from the `LibraryCache`, so the lists are shared with the Stats and library menus and kept for the session, and works the data out once they've loaded enough. To add a chart, add a `StatsChart` to `StatsCharts.all` with its title, an optional fixed span, and a source built from a `ChartMath` function.

## List screen

`ListScreen` (`lib/src/screens/list_screen.dart`) shows:

- the title bar with the spec's title
- one row per item, `listRowHeight` tall (taller with Large Text, see [Feedback and settings](feedback-and-settings.md#large-text)), with the title on the left in `listTextStyle`, and the detail text in `listDetailTextStyle` and the chevron on the right
- the highlighted row filled with `selectionGradient`, its title in `listSelectedTextStyle`, and its detail and chevron in `selectionForegroundColor`

Scrolling:

- The list shows only whole rows. The space left below the last row that fits stays empty, so the screen's height doesn't have to be a multiple of the row height.
- When the highlight would leave the screen, the list jumps by whole rows just far enough to keep it fully visible, as the hardware does.
- When the row height changes, such as when Large Text is turned on or off, the row that was at the top stays at the top, whole.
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
- **Holding the center button.** The wheel's `onCenterHold` goes to the input's `onHold` (see [Click wheel](click-wheel.md#touch-areas)). A list runs the highlighted row's `onHold` and reports it handled, so the wheel ticks once and letting go doesn't also select the row. A row without one, or a screen without `onHold`, reports it unhandled, and letting go selects the row as for a normal press, so a slow press on a menu still opens it.
- **Screen readers.** A `WheelInput` also gives the wheel's screen reader value: the highlighted row, with the rows above and below as the decreased and increased values. The router tells the shell after the frame, and the shell updates the wheel.
- **Previous, Next and Play/Pause** go to `PlaybackButtons`, not to the screen, so they work the same on every screen. See [Playback](playback.md#wheel-buttons).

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
| Playlists | the user's playlists | song count, only for playlists whose songs Rotor can list (the rows are made again when the profile loads) | the songs; a playlist whose songs Spotify won't share plays as a whole |
| Artists | followed artists | | their albums, singles and compilations (year), then the songs |
| Albums | saved albums, by date added unless changed in [Settings → Sorting](feedback-and-settings.md#sorting) | artist | the songs |
| Songs | liked songs, A–Z by title unless changed in [Settings → Sorting](feedback-and-settings.md#sorting) | artist | |
| Liked Songs | liked songs, most recently saved first | artist | |
| Podcasts | saved shows, by date added unless changed in [Settings → Sorting](feedback-and-settings.md#sorting) | | the episodes (length) |
| Settings → Spotify | the account's name and Log Out, or Log In | | |
| Music → Search | see [Search](#search) | | |

- **Logging in and out.** `LoginGateSource` shows the logged-out rows, or the logged-in source, which it makes again for each login. While a login runs, "Loading…" shows below the row. Any failure, including one from the phone's secure storage, shows a message and leaves the rows usable. Logging out from Settings → Spotify, or a Spotify request failing because the login ended (`SpotifySessionExpired`, `SpotifyNotLoggedIn`), switches the menus to logged out.
- **Playlists Spotify won't share.** Spotify only lists the songs of playlists the user owns or collaborates on. When the owner says Rotor can't list a playlist's songs, its row has no chevron, and selecting it plays the whole playlist without a request (`SpotifyMenus.unreadablePlaylist`, the one place that handles them). Without the profile, Rotor can't tell, so it opens the playlist, and Spotify's 403 shows "Spotify doesn't share this playlist's songs."
- **Caching.** Each list is a `CachedList`, loaded a page at a time as far as the screen asks and kept for the app session, so going back to a list doesn't load it again. Liked Songs and Songs share one list. A list sorted by anything but Date Added loads every page and then sorts. A list stops before its next page when no screen shows it any more (such as MENU while Songs loads), and picks up from there when asked again. Logging in or out clears the cache and cancels every list in it, so a page that arrives afterwards is dropped, and a screen still showing one says the login ended instead of "Loading…". The detail lists (an album's or playlist's songs, an artist's albums, a show's episodes, the Stats top lists; keys with a colon, such as `album:<id>`) are kept for the 50 most recently used (`LibraryCache.maxDetailLists`); older ones are forgotten, unless a screen shows them or they're still loading, and load again when opened. The main library lists (Playlists, Liked Songs, Albums, Artists, Podcasts) are always kept.
- **Saved albums.** Spotify sends each saved album with the first page of its songs. When each of those says whether it can play (`is_playable` or `restrictions`, which Spotify doesn't promise for this endpoint), Albums → an album shows them at once (`RotorSpotify.albumTracks` starts the album's `CachedList` from `SpotifySavedAlbum.firstTracks`) and asks only for later pages, if the album has more. An album opened from an artist or a search loads its songs as before; both share the album's list.
- **Warming up.** `LibraryWarmer` (`lib/src/library/library_warmer.dart`, started in `main.dart`) loads the first page of Playlists, Liked Songs and Albums in the background, so they open at once: 2 seconds after a login, or after startup with a stored login. It loads one list at a time, skips a list already opened (waiting for its page if one is loading), and only runs while the app is in the foreground (`AppForeground`); going to the background stops it before the next list, and coming back carries on. A failure stops it for that login and leaves the list as if never asked for (`CachedList.warm`), so opening it loads as usual rather than showing an error. Logging out stops it.
- **Errors.** `CachedListSource` follows the `ListSource` contract, with the Spotify exception's message as the `errorMessage`. A playlist Spotify won't share and a 404 aren't retried. After any other failure, requests are ignored for 2 seconds (`CachedList.retryGap`, with an injectable clock), or for as long as Spotify asked after a rate limit (`SpotifyRateLimited.retryAfter`), if that's longer. When Spotify says the quota is used up (`SpotifyQuotaExceeded`), the list shows "Rotor has used up its Spotify requests for now" and waits 60 seconds (`CachedList.quotaRetryGap`), or longer if Spotify asked. Then the next request tries again.
- **Selecting a song or an episode** plays it in Spotify: a playlist or album from that song, Liked Songs from that song (also from Songs), or an episode on its own. See [Playback](playback.md#playing-a-selection). Once it starts, Now Playing opens over the list, as it does for a followed playlist; if it fails, the list stays. See [Now Playing](now-playing.md#getting-there).
- **Holding the center button on a song or an album** opens its [library options](#library-options).

## Library options

Holding the center button on a song or an album opens its options (`LibraryOptions` in `lib/src/library/library_options.dart`), so it can be added to the library, where it shows in Songs, Liked Songs or Albums, or removed from it.

- **Where.** Every song row (`SpotifyMenus.trackRow`: album and playlist songs, Songs, Liked Songs and search results), every album row (Albums, an artist's albums and search results), and the songs in Stats → Top Tracks and Recently Played. Podcast episodes, artists and playlists have none, so holding them is a normal press.
- **The screen.** A list titled with the song or album, which first asks Spotify whether it's saved (`GET /me/library/contains`) and then shows one row: Add to Library or Remove from Library. The center button makes the change (`PUT` or `DELETE /me/library`); while it runs, "Loading…" shows below the row. Once Spotify confirms it, the row says Added to Library or Removed from Library for a second (`LibraryOptions.confirmationDuration`), and the screen goes back to the list. MENU goes back at any time without changing anything.
- **Errors.** A failed check shows its message in the middle of the screen, and a turn past the end checks again. A failed change keeps the row with the message below it, and selecting the row tries again.
- **Logging in again.** Changing the library needs the `user-library-modify` scope, which logins from before this feature don't have. Spotify answers those with a 403 (`SpotifyPermissionMissing`), and the screen shows Log In Again with "Rotor needs a new permission. Please log in again." below it. Logging in again asks for every scope and starts a new session; the screen then checks the item again with the new login. A login that fails or is cancelled shows why below the row. As with any login change, lists opened before it say the login ended until they are opened again.
- **Keeping the menus current.** After a change, `RotorSpotify.setInLibrary` refreshes the cached liked songs (Songs and Liked Songs) or saved albums (`LibraryCache.refresh`, `CachedList.refresh`). A list a screen shows keeps its rows while it loads again from the start, as far as it had loaded, then shows the new rows at once; a list no screen shows loads again when it's next opened. A load that was running when the refresh came is dropped. `CachedList.generation` changes with each refresh, so `CachedListSource` makes its rows again, sorted ones included, rather than only adding new ones.

## Search

Music → Search opens `SearchScreen` (`lib/src/search/search_screen.dart`) on its own `SearchRoute`, with the same slide as other screens (`ScreenRoute.slide`). It uses the phone keyboard (an owner decision, though the classic iPod had none), so it's the one screen with a text field: a rounded field with a magnifier and a "Search" placeholder, in the list's text styles, below the title bar.

**Typing.** The field has focus when the screen opens, so the keyboard comes up. A search starts once typing pauses for 350 ms (`SearchScreen.debounce`), with at least 2 characters after trimming (`minQueryLength`). Shorter text clears the results at once. The keyboard's Search key searches without waiting and hides the keyboard; on the same query, such as after an error, it tries again (subject to the retry gap). While an input method composes, such as for Chinese or Japanese, nothing is searched until the text is committed.

**Results.** One row per kind that has results, in the order Songs, Albums, Artists, Playlists, with the count on the right: what loaded so far, with a `+` while Spotify has more pages ("10+"), since Spotify's totals for a search are estimates. Kinds with no results are left out; a search with none says "No results". A screen reader reads each row with its count ("Songs, 10+"), and the field as one text field labeled "Search". While searching, "Loading…" shows below the rows; an error shows its message there, and a turn past the last row retries, once per error, as on list screens.

A row per kind, rather than one list with section headers, because:

- the four rows fit above the keyboard on every phone, so the results are visible while typing;
- each kind opens as an ordinary list screen, which already pages, scrolls and handles errors;
- it's how the classic iPod's menus are built: a row opens a list.

**Opening results.** A row opens a `ListScreen` of every result of its kind, loaded 10 at a time as the highlight moves. The rows are the library's (`SpotifyMenus.trackRow`, `albumRow`, `artistRow` and `playlistRow`): an album opens its songs, an artist their albums, and a playlist its songs if it's the user's own or collaborative, or else, through `SpotifyMenus.unreadablePlaylist` as in Playlists, it plays as a whole. Selecting a song plays it on its own (see [Playback](playback.md#playing-a-selection)).

**The wheel and the keyboard.** The device layout doesn't move for the keyboard. On a phone, the keyboard covers the wheel and at most the bottom few points of the screen:

- The wheel still drives the screen while the field has focus: turning moves the highlight and hides the keyboard, since a turn means the user is done typing and the keyboard covers the wheel. Tapping the field brings the keyboard back, keeping the results and the highlight.
- The center button opens the highlighted row, also with the keyboard up.
- MENU first hides the keyboard (a `PopScope` that allows popping only while the keyboard is down), then goes back. On Android the back gesture hides it too (the keyboard handles it), leaving the field focused; tapping the field brings the keyboard back.
- The keyboard counts as up when the field has focus and the keyboard takes space at the bottom of the window. With a hardware keyboard, or an iPad's floating or split keyboard, which take none, MENU goes straight back, which closes the keyboard anyway.
- The keyboard never covers the rows: the screen measures how much of its rows' box the keyboard covers and shows only the whole rows above it, scrolling to keep the highlight in view.

The trade-off: while typing, the wheel is under the keyboard, so the user reaches it after hiding the keyboard with the Search key or by going back.

**Logged out**, the field is hidden and the screen shows "Log in to Spotify", through the same `SpotifyMenus.loginGate` as Music.

**Data.** `SearchResultsSource` (`lib/src/search/search_source.dart`) shows the rows for the current query. `SearchCache` (`lib/src/search/search_cache.dart`), held by `RotorSpotify.searches`, keeps the 20 most recent queries in memory, by their text ignoring case and extra spaces, so typing a query again or going back to it doesn't search again. Each query's `SearchQueryResults` holds a `CachedList` per kind: the four share one request for their first pages, and each loads its own later pages, with the same retry gap, rate-limit wait and cancelling as the library lists. A query dropped from the cache isn't cancelled, since a screen may still show it. Logging in or out clears and cancels every search. A failed login (`SpotifyAuthException`, `SpotifyApiUnauthorized`) rechecks the login, as the library does.

## Tests

- `test/navigation/navigation_test.dart` drives the whole app with simulated wheel turns and taps: every menu item opens and MENU comes back, one tick per move and none at the ends, steps reach only the screen on top, MENU and the Android back gesture at the root, and the screen reader adjustments.
- `test/screens/clock_screen_test.dart` checks the clock at a fixed time, in other locales and in 12 and 24 hours, the update at each minute boundary and on resume, that the timer is cancelled when the screen closes, and that the wheel does nothing but MENU. It has golden images of the clock (`test/screens/goldens/`).
- `test/settings/settings_screen_test.dart` checks the Settings toggles; see [Feedback and settings](feedback-and-settings.md#tests).
- `test/stats/stats_menu_test.dart` drives the Stats menus with a fake `SpotifyStats` and `SpotifyAuth`: logging in from the Log in row, the ranked lists and recently played times, what selecting a song plays (on a `FakePlayback`), a failed play staying on the list, a top artist opening their albums, paging, errors and the retry gap, caching, and a lost login, with golden images of a top tracks list, Recently Played and the logged-out row (`test/stats/goldens/`). `test/stats/charts/chart_math_test.dart` checks each chart's data on made-up songs and artists, and `chart_screen_test.dart` drives the Charts list and chart screen: the wheel between charts and its ticks, the center button's ranges, MENU, each chart's caption, Library Growth's paging, the first-page sample, a long caption name, Large Text on a narrow phone, empty charts, errors and retrying, no Spotify and the screen reader label, with golden images of Top Albums, Musical Age and Fresh vs Familiar (`test/stats/charts/goldens/`). `test/spotify/spotify_stats_test.dart` checks the Web API requests and parsing against made-up JSON fixtures.
- `test/screens/list_screen_test.dart` checks scrolling a long list, acceleration (fast and slow spins, stopping at either end, which lists accelerate, the main menu, screen reader adjustments, and a list loaded in pages), async sources, the art panel and the rows, and has golden images of the Music menu and of a long list scrolled down (`test/screens/goldens/`). Golden images are made on Linux only; see [Device layout](device-layout.md#golden-images).
- `test/library/` checks the Spotify menus on a fake library and login: logging in and out, every library list and what it opens, followed playlists, paging, the cache and its limit on detail lists, saved albums opening with the songs they came with, errors, the retry gap and the longer gap after a used-up quota. `library_warmer_test.dart` checks the warm-up: the lists and their order, one request at a time, the delay, login, logout, the background, lists already open, and failures. It also checks what selecting each kind of row plays, on a `FakePlayback`. `library_options_test.dart` checks the library options: holding a song or an album, adding and removing and the lists that follow, MENU, a short press, errors, logging in again without the permission, and Songs sorted by title or artist showing an added or removed song in its place. `library_cache_test.dart` also checks `CachedList.refresh`. It has golden images of the logged-out Music menu, Liked Songs and the message for a playlist Spotify won't share (`test/library/goldens/`).
- `test/search/` checks search on a fake catalog (`fake_search.dart`) with fake time: the debounce, the minimum length, the Search key, the rows and counts, paging, opening each kind, errors and retries, the cache, logging out, and the wheel, MENU, back gesture and keyboard together, including that the keyboard never covers the rows. It has golden images of the results and of Songs (`test/search/goldens/`). `test/spotify/spotify_search_test.dart` checks the requests and parsing of `GET /search`.
