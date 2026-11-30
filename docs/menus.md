# Menus and navigation

## App structure

- `RotorApp` (`lib/src/rotor_app.dart`) provides the theme and the layout, and builds a `WidgetsApp` whose builder wraps the app's `Navigator` in one `DeviceShell` (`lib/src/navigation/device_shell.dart`).
- `DeviceShell` puts the navigator in the `DeviceFrame` as the screen, next to one `ClickWheel`. The device and the wheel are built once; screens are routes on the navigator and draw only what's inside the screen.
- The first route is `RotorApp.root`, `MenuTree.main` by default.

## Menu tree

The menus are data, in `lib/src/menu/`:

- `ScreenSpec` is what a screen shows: a `ListSpec` (a list) or an `EmptySpec` (a title bar only, for items that don't do anything yet).
- A `ListItem` is one row: a title, optional detail text on the right (such as a count), and the `ScreenSpec` it `opens`, or an `onSelect` action that runs in place instead (such as Log In). It shows a chevron when it opens something and has no `onSelect`, unless `showsChevron` says otherwise. `StaticListSource` leaves `hidden` items out; other sources leave out their own.
- `MenuTree` (`menu_tree.dart`) is the whole tree:
  - Main: Music, Podcasts, Stats, Extras, Settings, Shuffle Songs, and Now Playing, which is hidden for now. Shuffle Songs has no chevron.
  - Music: Playlists, Artists, Albums, Songs, Liked Songs, Search (`musicItems`), once logged in to Spotify. See [Spotify library menus](#spotify-library-menus). Search opens the [search screen](#search), which isn't a list, through its `onSelect`, with a chevron.
  - Podcasts: the saved shows, once logged in.
  - Settings: Spotify.
  - Extras: Clock.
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

## Wheel input

The shell owns a `WheelRouter` (`lib/src/navigation/wheel_router.dart`).

- Each screen wraps itself in a `WheelInput` with its step and center button callbacks. The input registers with the router together with its route.
- The router sends each step and center press to the input whose route is current. A screen that is covered, or sliding out after going back, gets nothing.
- **Steps.** Clockwise (+1) moves the highlight down. The step callback returns whether the highlight moved, so the wheel plays exactly one tick per move, and none at the top or bottom of a list or on a screen with nothing to move.
- **Center button.** Runs the highlighted item's `onSelect`, or else opens its `opens` spec. A row with neither does nothing.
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
| Music → Search | see [Search](#search) | | |

- **Logging in and out.** `LoginGateSource` shows the logged-out rows, or the logged-in source, which it makes again for each login. While a login runs, "Loading…" shows below the row. Any failure, including one from the phone's secure storage, shows a message and leaves the rows usable. Logging out from Settings → Spotify, or a Spotify request failing because the login ended (`SpotifySessionExpired`, `SpotifyNotLoggedIn`), switches the menus to logged out.
- **Playlists Spotify won't share.** Spotify only lists the songs of playlists the user owns or collaborates on. Opening another one shows "Spotify doesn't share this playlist's songs." without a request when the owner says so (`SpotifyMenus.unreadablePlaylist`, the one place that handles them), or after Spotify answers 403 when the profile isn't loaded.
- **Caching.** Each list is a `CachedList`, loaded a page at a time as far as the screen asks and kept for the app session, so going back to a list doesn't load it again. Liked Songs and Songs share one list; Songs loads every page and then sorts. A list stops before its next page when no screen shows it any more (such as MENU while Songs loads), and picks up from there when asked again. Logging in or out clears the cache and cancels every list in it, so a page that arrives afterwards is dropped, and a screen still showing one says the login ended instead of "Loading…".
- **Errors.** `CachedListSource` follows the `ListSource` contract, with the Spotify exception's message as the `errorMessage`. A playlist Spotify won't share and a 404 aren't retried. After any other failure, requests are ignored for 2 seconds (`CachedList.retryGap`, with an injectable clock), or for as long as Spotify asked after a rate limit (`SpotifyRateLimited.retryAfter`), if that's longer. Then the next request tries again.
- Selecting a song or an episode does nothing yet.

## Search

Music → Search opens `SearchScreen` (`lib/src/search/search_screen.dart`) on its own `SearchRoute`, with the same slide as other screens (`ScreenRoute.slide`). It uses the phone keyboard (an owner decision, though the classic iPod had none), so it's the one screen with a text field: a rounded field with a magnifier and a "Search" placeholder, in the list's text styles, below the title bar.

**Typing.** The field has focus when the screen opens, so the keyboard comes up. A search starts once typing pauses for 350 ms (`SearchScreen.debounce`), with at least 2 characters after trimming (`minQueryLength`). Shorter text clears the results at once. The keyboard's Search key searches without waiting and hides the keyboard; on the same query, such as after an error, it tries again (subject to the retry gap). While an input method composes, such as for Chinese or Japanese, nothing is searched until the text is committed.

**Results.** One row per kind that has results, in the order Songs, Albums, Artists, Playlists, with the count on the right: what loaded so far, with a `+` while Spotify has more pages ("10+"), since Spotify's totals for a search are estimates. Kinds with no results are left out; a search with none says "No results". A screen reader reads each row with its count ("Songs, 10+"), and the field as one text field labeled "Search". While searching, "Loading…" shows below the rows; an error shows its message there, and a turn past the last row retries, once per error, as on list screens.

A row per kind, rather than one list with section headers, because:

- the four rows fit above the keyboard on every phone, so the results are visible while typing;
- each kind opens as an ordinary list screen, which already pages, scrolls and handles errors;
- it's how the classic iPod's menus are built: a row opens a list.

**Opening results.** A row opens a `ListScreen` of every result of its kind, loaded 10 at a time as the highlight moves. The rows are the library's (`SpotifyMenus.trackRow`, `albumRow`, `artistRow` and `playlistRow`): an album opens its songs, an artist their albums, and a playlist its songs if it's the user's own or collaborative, or else the message from `SpotifyMenus.unreadablePlaylist`, as in Playlists. Selecting a song does nothing yet.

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
- `test/screens/list_screen_test.dart` checks scrolling a long list, async sources, the art panel and the rows, and has golden images of the Music menu and of a long list scrolled down (`test/screens/goldens/`). Golden images are made on Linux only; see [Device layout](device-layout.md#golden-images).
- `test/library/` checks the Spotify menus on a fake library and login: logging in and out, every library list and what it opens, the followed-playlist message, paging, the cache, errors and the retry gap. It has golden images of the logged-out Music menu, Liked Songs and the followed-playlist message (`test/library/goldens/`).
- `test/search/` checks search on a fake catalog (`fake_search.dart`) with fake time: the debounce, the minimum length, the Search key, the rows and counts, paging, opening each kind, errors and retries, the cache, logging out, and the wheel, MENU, back gesture and keyboard together, including that the keyboard never covers the rows. It has golden images of the results and of Songs (`test/search/goldens/`). `test/spotify/spotify_search_test.dart` checks the requests and parsing of `GET /search`.
