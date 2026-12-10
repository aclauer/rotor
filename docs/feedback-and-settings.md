# Feedback and settings

Each wheel step that moves plays a haptic tick and a soft click. Both can be turned off in Settings, and both are on by default. Settings also has Large Text, off by default, and Sorting, which chooses the order of Songs, Albums and Podcasts.

## Wheel feedback

- `WheelFeedback` (`lib/src/feedback/wheel_feedback.dart`) is a `Haptics`. `RotorApp` passes it to the wheel in place of plain haptics, so `ClickWheel` and `DeviceShell` don't know about sound or settings.
- The wheel calls `tick()` once for each step that moves, and never for a refused step (see [Click wheel](click-wheel.md#haptics)). `tick()` plays the haptic tick if Haptics is on and the click if Click Sound is on, so the sound plays at exactly the same moments as the tick.
- `WheelFeedbackScope` provides it to screens that tick by themselves, such as a toggle row.

## Click sound

`ClickSound` (`lib/src/feedback/click_sound.dart`) plays one click. `main` passes an `AudioClickSound`; `RotorApp` defaults to `SilentClickSound`, so tests and other entry points stay quiet.

`AudioClickSound` uses [`audioplayers`](https://pub.dev/packages/audioplayers):

- **It never interrupts Spotify.** On iOS the audio session is `ambient`, which mixes with other apps' audio and doesn't duck it. On Android the click never asks for audio focus (`AndroidAudioFocus.none`), and plays as a UI sound (`assistanceSonification`).
- **The silent switch.** On iOS, the ambient category is silenced by the ring/silent switch, so with the switch on the click is quiet and only the haptic tick plays. On Android, the click plays at the system sounds volume, and like other UI sounds it is usually silent when the phone is on silent or vibrate (this varies by phone).
- **Latency.** Android plays through `SoundPool` (`PlayerMode.lowLatency`), which is built for short clips. iOS uses `AVPlayer`. Three players take turns, so a fast turn never waits on a click that's still playing. `main` starts `load()` after the first frame, so it doesn't slow startup and is ready before the first turn.
- **One click at a time.** A click within 20 ms (`AudioClickSound.minInterval`, just over the 12 ms clip) of the last one is dropped, so several steps from one touch move don't stack into one loud clack. Clicks before `load()` finishes are dropped too, not queued. The haptic tick still plays once per step.
- **The iOS audio session is shared by the whole app.** Any audio plugin added later must also use a mixable category (`ambient`, or `playback` with `mixWithOthers`), or it will replace `ambient` and Spotify will pause. `audioplayers` also re-activates the session (`setActive(true)`) on the main thread each time a click finishes. That doesn't affect mixing, but it's worth watching for hitches on a phone.
- **Failures are quiet.** If the sound can't load or play, steps still work and tick. The first failure is reported to `FlutterError`. Loading isn't retried: if it fails, the click stays off until the next launch.

### The sound file

`assets/sounds/click.wav` is made from scratch by `tool/click_sound.dart`: 12 ms of a bright damped tone, a quieter lower tone and a short burst of filtered noise, peaking at 30% of full scale. The noise comes from a fixed seed, so the script always makes the same file. To change the sound, edit the script and run it from the repo root:

```sh
dart run tool/click_sound.dart
```

`test/feedback/click_sound_test.dart` checks that the committed file matches what the script makes.

## Settings

- `RotorSettings` (`lib/src/settings/rotor_settings.dart`) holds the on/off settings, each a `BoolSetting` with a key and a default: `haptics` and `click_sound`, both on, and `large_text`, off. It also holds the order of each `SortedList` (see [Sorting](#sorting)). Changes notify listeners at once and save in the background.
- They're saved in a `SettingsStore` (`lib/src/settings/settings_store.dart`). The app uses `SharedPreferencesSettingsStore` ([`shared_preferences`](https://pub.dev/packages/shared_preferences): `NSUserDefaults` on iOS, `DataStore` on Android), opened by `openSettingsStore` in `main` with `RotorSettings.keys` and the saved device's keys (`PhoneDeviceCache.keys`) before the first frame, so settings persist across launches. If it can't be opened, the app starts with the defaults in memory.
- `RotorSettingsScope` provides the settings to the screens, and rebuilds rows that show a setting when it changes.

### The Settings menu

`MenuTree.settings` lists the rows. A `ListItem` with `toggles` set to a `BoolSetting` is a toggle row:

- its detail text is On or Off, and it has no chevron
- the center button turns it the other way, then plays one tick that follows the new value: turning Click Sound on plays a click, and turning Haptics off plays only the click
- a screen reader hears the value with the row, such as "Haptics, On"

To add a setting, add a `BoolSetting` and a row to `MenuTree.settings`. Other rows go in the same list, such as Sorting, and Spotify, which opens the account screen.

## Sorting

Settings → Sorting (`MenuTree.sorting`) has a row for each list whose order the user chooses, Songs, Albums and Podcasts, with the current order as its detail text and a chevron. Each opens the list's orders, with a check mark on the current one and the highlight starting on it, as on the iPod, so pressing the center button right away keeps the order. The check mark is drawn (`CheckMarkPainter` in `list_screen.dart`), not a font glyph: a short and a long stroke, 9 x 7 pt at the Classic row height and larger with Large Text, in the row's text color (white on the highlight). Any choice list works the same way: a row that `ListItem.isCurrentChoice` shows the check, and the list opens on it. The center button picks the highlighted order at once, moves the check mark and plays one tick, like a toggle. A screen reader hears the rows as "Songs, Title" and "Title, Selected".

| List | Orders | Default |
|---|---|---|
| Songs | Title, Date Added, Release Date, Artist | Title |
| Albums | Title, Date Added, Release Date, Artist | Date Added |
| Podcasts | Title, Date Added, Publisher | Date Added |

The defaults are the orders the lists had before they could be changed.

- **Title**: A to Z, then by artist (or publisher).
- **Date Added**: most recently saved first. That is Spotify's order for saved items, so the list keeps it and shows rows as pages load.
- **Release Date**: the album's release date, newest first. Spotify sends a year, a month or a day; a date sorts as the start of its year or month. A zero year (`0000`) counts as missing.
- **Artist**: the first credited artist, A to Z. Within an artist, songs go album by album (by album title, then disc and track number) and albums go oldest first.
- **Publisher**: the podcast's publisher, A to Z, then by title.

Every order ignores case and a leading "The ", puts items without the value it sorts by last, and breaks ties by title, then artist. Items that are still equal keep Spotify's order. The orders are `LibraryOrder`s in `LibrarySorting` (`lib/src/library/library_sort.dart`): each item's sort key (its normalized names, dates and numbers) is made once, and then the keys are sorted. They use what the library lists already load: the album's release date, the artists, a track's `disc_number` and `track_number`, and a show's `publisher`.

- `SortedList` names each list, its `options`, its `defaultSort` and the key its order is saved under (`sort_songs`, `sort_albums`, `sort_podcasts`). The order is saved as `LibrarySort.value` text, through `SettingsStore.setString`. A saved order a list doesn't offer, or a saved value that isn't text, reads as its default.
- A `ListItem` with `showsSortOf` shows a list's order as its detail; one with `choosesSort` is an order to pick.
- The lists' sources are `SettingSortedSource`s: they listen to the settings and, when their list's order changes, make the list's `CachedListSource` again in the new order, so an open list reorders without reopening. The list itself is cached, so it isn't loaded again. The new rows carry a new `ListRows.order`, and the list screen then goes back to the first row, so the highlight never lands on a different item.

## Large Text

Settings → Large Text makes the text on the screen bigger. It's a theme transform: `RotorTheme.largeText()` returns a copy of the theme with these grown by `RotorTheme.largeTextScale` (1.3 / 1.1, about 1.18):

- the list rows' title, selected title and detail text, and `listRowHeight` (24 → 28 pt)
- the title bar's text and `titleBarHeight` (22 → 26 pt)
- the theme's Now Playing text styles: `nowPlayingTitleStyle`, `nowPlayingArtistStyle`, `nowPlayingAlbumStyle` and `progressTimeTextStyle`

Classic's screen text, rows and title bar are 1.1 times the hardware's proportions (`RotorTheme.textScale`), since those read a little small on a phone. Large Text is 1.3 times the hardware's proportions, so it scales Classic by 1.3 / `textScale`.

The heights are rounded to whole points, so the highlight and the title bar keep crisp edges. Everything else stays as it is: MENU and the wheel icons are printed on the hardware, and the Clock is already large. The theme's other sizes, such as the progress bar's height, don't change either.

`RotorApp` listens to the settings and provides `theme.largeText()` in the `RotorThemeScope` while the setting is on, so every screen gets it through `RotorTheme.of`, and changes at once when the setting does. No screen checks the setting itself. List screens fit fewer, taller rows, still whole ones, and long titles and detail text still end with an ellipsis.

The text doesn't follow the phone's own text size: rows and the title bar have fixed heights, so they use `TextScaler.noScaling`, and following the system would need a three-way setting (Off, On, Follow System) and layouts for every system size. The explicit toggle keeps the look predictable.

## Tests

- `test/settings/rotor_settings_test.dart`: defaults (Large Text off), toggling, saving and a relaunch on the same fake store, and a failed save; the same for the sort orders, their stable keys and values, and saved orders a list doesn't offer.
- `test/library/library_sort_test.dart`: each order's comparison, including "The ", case, missing values and ties. `test/library/library_menus_test.dart` checks that Songs, Albums and Podcasts follow the chosen order, and that an open list reorders when it changes.
- `test/feedback/wheel_feedback_test.dart`: the tick and the click follow the settings.
- `test/feedback/click_sound_test.dart`: the WAV file, the audio session, the rate limit and dropped clicks while loading (with fake voices and a fake clock), and that a sound that can't play never throws.
- `test/settings/settings_store_test.dart`: the `shared_preferences` store on `InMemorySharedPreferencesAsync`, including its allow list, and the fallback to defaults in memory when the device store fails (`openSettingsStore`).
- `test/settings/settings_screen_test.dart` drives the app: the toggles, Settings → Sorting (the orders, the check mark and its color, opening on the current order, picking one with one tick, what a screen reader hears and persistence), persistence across a relaunch (Large Text too, which is large from the first frame), Large Text growing the screen at once, exactly one click per step that moves and none for a refused step or with the setting off, and golden images of the Settings menu, also with Large Text on a 320 x 568 pt phone, and of the orders for Songs.
- `test/theme/rotor_theme_test.dart` checks what `largeText()` grows, by how much, and that it leaves the rest alone.
- `test/screens/list_screen_test.dart` checks Large Text on a 320 x 568 pt phone: whole rows with the highlight in view, ellipsized titles and details, the art panel, and a golden image.
- `FakeClickSound` and `FakeSettingsStore` are in `test/support/`.

The sound's feel and volume, mixing with Spotify, and the silent switch can only be checked on a phone.
