# Menus and navigation

The menus docs have one file per menu or area:

- [Lists](lists.md): list data, its sources, and the list screen
- [Navigation](navigation.md): how wheel input reaches the screen on top, and going back
- [Spotify library menus](library.md): Music, Podcasts and Settings → Spotify
- [Library options](library-options.md): adding songs, albums and artists to the library and removing them, Get Info, and going to a song's album or artist
- [Permission prompt](permissions.md): asking for a new login when a feature needs a permission
- [Search](search.md): Music → Search
- [Stats](stats.md): Main → Stats
- [Extras](extras.md): Extras → Clock and Stopwatch
- Settings: see [Feedback and settings](../feedback-and-settings.md)
- Now Playing: see [Now Playing](../now-playing.md)

## App structure

- `RotorApp` (`lib/src/rotor_app.dart`) provides the theme and the layout, and builds a `WidgetsApp` whose builder wraps the app's `Navigator` in one `DeviceShell` (`lib/src/navigation/device_shell.dart`).
- `DeviceShell` puts the navigator in the `DeviceFrame` as the screen, next to one `ClickWheel`. The device and the wheel are built once; screens are routes on the navigator and draw only what's inside the screen.
- The first route is `RotorApp.root`, `MenuTree.main` by default.

## Menu tree

The menus are data, in `lib/src/menu/`:

- `ScreenSpec` is what a screen shows: a `ListSpec` (a list), a `ClockSpec` (the clock), the `NowPlayingSpec` (see [Now Playing](../now-playing.md)) or an `EmptySpec` (a title bar only, for an item that doesn't do anything yet; the menus have none now).
- A `ListItem` is one row: a title, optional detail text on the right (such as a count), and the `ScreenSpec` it `opens`, or an `onSelect` action that runs in place instead (such as Log In). It shows a chevron when it opens something and has no `onSelect`, unless `showsChevron` says otherwise. A `checked` row, like the current value among `chooses` rows (an order in Sorting, a time in Backlight, a podcast speed), shows a check mark in the chevron's place, for the chosen one of a set of choices (`ListItem.isCurrentChoice`); a list of choices opens with the highlight on it. A row that `startsPlayback` shows a play marker in the chevron's place (see [Play markers](lists.md#play-markers)). A row whose `toggles` names a setting shows On or Off as its detail, and the center button changes it (see [Feedback and settings](../feedback-and-settings.md#the-settings-menu)). Detail text longer than 45% of the row ends with an ellipsis, so the title always has room. A `speaksDetail` row is read by a screen reader as "Title, Detail", for label and value rows such as Get Info's. A row's `onHold` runs when the center button is held on it, such as to open the [library options](library-options.md) of a song or an album. `StaticListSource` leaves `hidden` items out; other sources leave out their own.
- `MenuTree` (`menu_tree.dart`) is the whole tree:
  - Main (`mainItems`): Music, Podcasts, Stats, Extras, Settings, Shuffle Songs, and Now Playing, which shows only while Spotify has a track loaded (`NowPlayingGateSource`). Shuffle Songs has a play marker instead of a chevron: it plays, through its `onSelect`. See [Shuffle Songs](library.md#shuffle-songs).
  - Music: Playlists, [Album of the Day](library.md#album-of-the-day), Artists, Albums, Songs, Liked Songs, Search (`musicItems`), once logged in to Spotify. See [Spotify library menus](library.md). Search opens the [search screen](search.md), which isn't a list, through its `onSelect`, with a chevron.
  - Podcasts: the saved shows, once logged in.
  - Settings: About (see [Feedback and settings](../feedback-and-settings.md#about)), Haptics, Click Sound and Large Text, which are toggles, Backlight (see [Feedback and settings](../feedback-and-settings.md#backlight)), Background Updates and, on iOS, Lock Screen Card, two more toggles, then Sorting, Podcasts, Engraving (see [Feedback and settings](../feedback-and-settings.md#engraving)), Speakers (see [Feedback and settings](../feedback-and-settings.md#speakers)) and Spotify.
  - Extras: Clock, which opens the [clock](extras.md#clock-screen), and Stopwatch, its Timer and Logs (see [Stopwatch](extras.md#stopwatch)).
  - Stats (`StatsMenu` in `lib/src/stats/stats_menu.dart`): see [Stats](stats.md).
- `screenFor(spec)` (`lib/src/screens/screen_route.dart`) turns a spec into its screen, and `ScreenRoute` opens it with a short slide from the right.

To reorder or add a menu item, change `MenuTree`. No screen code changes.

## Tests

- `test/settings/settings_screen_test.dart` checks the Settings toggles; see [Feedback and settings](../feedback-and-settings.md#tests).
