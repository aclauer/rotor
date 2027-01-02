# Feedback and settings

Each wheel step that moves plays a haptic tick and a soft click. Both can be turned off in Settings, and both are on by default. Settings starts with [About](#about), and also has [Engraving](#engraving), Large Text, off by default, [Backlight](#backlight), which dims the screen after a while without input, Always On by default, Background Updates, on by default, which keeps the [Live Activity](now-playing.md#live-activity) current while the phone is locked, Lock Screen Card, on by default and only on iOS, which shows a [little player](now-playing.md#while-rotor-plays-itself) on the lock screen while Rotor plays, Sorting, which chooses the order of Songs, Albums and Podcasts, Podcasts, which chooses how fast episodes play, and Speakers, which chooses the Spotify Connect device that plays.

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

- `RotorSettings` (`lib/src/settings/rotor_settings.dart`) holds the on/off settings, each a `BoolSetting` with a key and a default: `haptics`, `click_sound`, `background_keepalive` and `lock_screen_card`, all on, and `large_text`, off. It also holds the order of each `SortedList` (see [Sorting](#sorting)) the `BacklightTimer` (see [Backlight](#backlight)) and the `PodcastSpeed` (see [Podcast speed](#podcast-speed)). Changes notify listeners at once and save in the background.
- They're saved in a `SettingsStore` (`lib/src/settings/settings_store.dart`). The app uses `SharedPreferencesSettingsStore` ([`shared_preferences`](https://pub.dev/packages/shared_preferences): `NSUserDefaults` on iOS, `DataStore` on Android), opened by `openSettingsStore` in `main` with `RotorSettings.keys` and the saved device's keys (`PhoneDeviceCache.keys`) before the first frame, so settings persist across launches. If it can't be opened, the app starts with the defaults in memory.
- `RotorSettingsScope` provides the settings to the screens, and rebuilds rows that show a setting when it changes.

### The Settings menu

`MenuTree.settings` lists the rows. A `ListItem` with `toggles` set to a `BoolSetting` is a toggle row:

- its detail text is On or Off, and it has no chevron
- the center button turns it the other way, then plays one tick that follows the new value: turning Click Sound on plays a click, and turning Haptics off plays only the click
- a screen reader hears the value with the row, such as "Haptics, On"

To add a setting, add a `BoolSetting` and a row to `MenuTree.settings`. Other rows go in the same list, such as Backlight, Sorting, [Podcasts](#podcast-speed), [Similar Songs](similar-songs.md), [Speakers](#speakers), and Spotify, which opens the account screen.

A setting with one of a set of values, such as Backlight, a list's order or the podcast speed, uses two interfaces in `rotor_settings.dart`: a `ChoiceSetting` names the current value (`labelIn`), and a `SettingChoice` is one value (`isChosenIn`, `chooseIn`). A row with `showsChoiceOf` shows the setting's current value as its detail and opens its choices; a row with `chooses` is one choice, with the shared check mark while it's current. The choice list opens with the highlight on the current choice, and the center button picks the highlighted one with one tick.

## Sorting

Settings → Sorting (`MenuTree.sorting`) has a row for each list whose order the user chooses, Songs, Albums and Podcasts, with the current order as its detail text and a chevron. Each opens the list's orders, with a check mark on the current one and the highlight starting on it, as on the iPod, so pressing the center button right away keeps the order. The check mark is the list screen's drawn check, as in Speakers (see [List screen](menus/lists.md#list-screen)). The center button picks the highlighted order at once, moves the check mark and plays one tick, like a toggle. A screen reader hears the rows as "Songs, Title" and "Title, Selected".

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

Every order ignores case, accents (`sortKey` folds accented Latin letters to their base letters, so "Émilie" sorts with E) and one leading article ("The ", "A " or "An ", `LibrarySorting.articles`, matched before accents fold, so "À" stays, and dropped only when a letter follows, so "A & W", "A 1" and "The 1975" stay under A or T; as on the iPod, a name in another language that starts with "A" or "An" as a word, such as "A Bout", is filed by its next word), puts names that don't start with a letter (digits, symbols, CJK and other scripts without capitals), and missing names, last, after Z, as the iPod does, puts items without another value it sorts by (such as a release date) last, and breaks ties by title, then artist. Items that are still equal keep Spotify's order. The orders are `LibraryOrder`s in `LibrarySorting` (`lib/src/library/library_sort.dart`): each item's sort key (its normalized names, dates and numbers) is made once, and then the keys are sorted. They use what the library lists already load: the album's release date, the artists, a track's `disc_number` and `track_number`, and a show's `publisher`.

- **Letters.** The orders by a name (Title, Artist and Publisher) are alphabetical: each `LibraryOrder` with a `nameOf` files an item under the name its key starts with (the title, the first artist or the publisher), and `letterOf` turns that name into its letter (`LibrarySorting.indexLetter`) by the same rules as the sort key: a leading article, case and accents are ignored ("Émilie" is filed under E, "A Tribe Called Quest" under T), and a name that starts with a digit, a symbol or a character without capitals (such as CJK), or is missing, is filed under "#". Names filed under "#" sort after every letter, so "#" is only ever at the end of a list, as on the iPod. `CachedListSource` puts each row's letter in `ListRows.letters` for the list screen's [letter on a fast spin](menus/navigation.md#wheel-input). Release Date and Date Added have no letters.
- `SortedList` names each list, its `options`, its `defaultSort` and the key its order is saved under (`sort_songs`, `sort_albums`, `sort_podcasts`). The order is saved as `LibrarySort.value` text, through `SettingsStore.setString`. A saved order a list doesn't offer, or a saved value that isn't text, reads as its default.
- `SortedList` is a `ChoiceSetting` and `SortChoice` a `SettingChoice`, so the rows use `showsChoiceOf` and `chooses` (see [The Settings menu](#the-settings-menu)).
- The lists' sources are `SettingSortedSource`s: they listen to the settings and, when their list's order changes, make the list's `CachedListSource` again in the new order, so an open list reorders without reopening. The list itself is cached, so it isn't loaded again. The new rows carry a new `ListRows.order`, and the list screen then goes back to the first row, so the highlight never lands on a different item.

## Backlight

Settings → Backlight (`MenuTree.backlightOptions`) chooses how long the screen stays lit without input, as on the iPod: Always On (the default), 10 Seconds, 30 Seconds or 1 Minute. It's a `BacklightTimer`, saved under `backlight` as its `value` text (`always_on`, `10_seconds`, `30_seconds`, `1_minute`); a saved value that isn't one of these reads as Always On.

- **Dimming.** `Backlight` (`lib/src/device/backlight.dart`) is lit until the timeout passes with no input, then dims. `DeviceShell` owns one and gives it the setting's timeout, so a new choice applies at once and counts from then. `BacklightShade` lays black over the screen at 92% opacity, fading in over 600 ms, inside the screen's frame: the device body, the bezel and the wheel stay as they are. The shade ignores touches, and it's skipped when painting while lit.
- **While a finger is down** the screen never dims. The time starts again when the last finger lifts.
- **Other input.** A touch anywhere on the screen, such as on the search field, lights it and starts the time again, and it acts as usual, since the screen's own controls aren't the wheel. Typing in Search does too (the screen finds the backlight through `BacklightScope`), and while the keyboard is up (`MediaQuery.viewInsets` has a bottom) the screen stays lit (`Backlight.keepLit`).
- **Lost touches.** `Backlight.reset` forgets the fingers and any swallowed touch, lights the screen and starts the time again. It runs on every app lifecycle change, since a touch can end unheard while the app isn't in front, and when the setting becomes Always On. A finger that lands with an ID still tracked means that touch's end was lost, so it starts over from the new one.
- **Waking.** Any touch on the wheel lights the screen at once. A touch that lands while the screen is dim only wakes it: its steps, ticks, clicks, center press, hold and ring buttons are all ignored, until every finger has lifted. `DeviceShell` asks `Backlight.accepts()` before passing each wheel callback on. A screen reader action on a dim screen also only wakes it.
- **The phone's own brightness** never changes, and Rotor doesn't stop the phone from locking on its own: that would change how every phone behaves by default, since Always On is the default.

## Podcast speed

Settings → Podcasts (`MenuTree.podcastSettings`) has one row, Speed, with the current speed as its detail and a chevron. Where "Spotify's Setting" doesn't fit in the row, such as on a 320 pt phone with Large Text, the row says "Spotify" (`PodcastSpeed.shortLabel`). It opens the choices, Spotify's Setting, 0.5×, 0.8×, 1×, 1.2×, 1.5× and 2×, as a choice list like Sorting: a check mark on the current one, the highlight starting on it, and the center button picking one at once with one tick. A screen reader hears "Spotify's Setting, Selected".

- `PodcastSpeed` (`lib/src/settings/rotor_settings.dart`) is the choices, each a `SettingChoice` with its rate and label. The first and default, Spotify's Setting (`PodcastSpeed.spotify`), has no rate: Rotor leaves the speed to Spotify and sends nothing. 1× is a choice of its own, which sets normal speed.
- It's saved under `podcast_speed` as the rate's text (`PodcastSpeed.saved`, such as `1.5`), or `spotify`. A missing value, or one that isn't one of the choices, reads as Spotify's Setting.
- The list is fixed rather than read from Spotify, so it works while not connected. Spotify's own list (`getAvailablePodcastPlaybackSpeeds`) is only read when a speed is set: the bridge sets the closest one Spotify offers. See [Playback](playback.md#podcast-speed) for when it's sent.

## Large Text

Settings → Large Text makes the text on the screen bigger. It's a theme transform: `RotorTheme.largeText()` returns a copy of the theme with these grown by `RotorTheme.largeTextScale` (1.3 / 1.1, about 1.18):

- the list rows' title, selected title and detail text, and `listRowHeight` (24 → 28 pt)
- the title bar's text and `titleBarHeight` (22 → 26 pt)
- the theme's Now Playing text styles: `nowPlayingTitleStyle`, `nowPlayingArtistStyle`, `nowPlayingAlbumStyle` and `progressTimeTextStyle`

Classic's screen text, rows and title bar are 1.1 times the hardware's proportions (`RotorTheme.textScale`), since those read a little small on a phone. Large Text is 1.3 times the hardware's proportions, so it scales Classic by 1.3 / `textScale`.

The heights are rounded to whole points, so the highlight and the title bar keep crisp edges. Everything else stays as it is: MENU and the wheel icons are printed on the hardware, and the Clock is already large. The theme's other sizes, such as the progress bar's height, don't change either.

`RotorApp` listens to the settings and provides `theme.largeText()` in the `RotorThemeScope` while the setting is on, so every screen gets it through `RotorTheme.of`, and changes at once when the setting does. No screen checks the setting itself. List screens fit fewer, taller rows, still whole ones, and long titles and detail text still end with an ellipsis.

The text doesn't follow the phone's own text size: rows and the title bar have fixed heights, so they use `TextScaler.noScaling`, and following the system would need a three-way setting (Off, On, Follow System) and layouts for every system size. The explicit toggle keeps the look predictable.

## Speakers

Settings → Speakers lists the user's Spotify Connect devices, like the iPod's Speakers menu, and moves playback between them. It's separate from Rotor's own playback path: it only talks to the Web API.

- **The list.** `SpeakersMenu.speakers` (`lib/src/settings/speakers_menu.dart`) makes a `SpeakersSource`, behind the login like the Spotify menus (logged out, it shows "Log in to Spotify"). It loads `GET /me/player/devices` each time the screen opens, so going back and in again refreshes it; there's no Refresh row. Each row is the device's name, with its type on the right (Computer, Phone, Speaker, TV and so on; unknown types show nothing) and a check mark on the active device in the chevron's place. The list opens with the highlight on the active device. With no active device, such as when nothing has played for a while, a first row, None, has the check, so the list opens on it like any choice list and a press right away moves nothing (as on the iPod, whose Speakers menu always has one checked row). Selecting None does nothing. Once shown, it stays for the life of the list, unchecked after a move, so the devices don't shift under the highlight. Rotor doesn't list this phone first, since Spotify doesn't say which device is the one Rotor runs on.
- **Choosing a device.** The center button on a device asks `GET /me/player` whether something is playing, then sends `PUT /me/player` with `{"device_ids": [id], "play": playing}`, so music that was playing keeps playing there and a paused player stays paused. Once Spotify accepts, the check moves to that device. Spotify reports the new active device late, so for 10 seconds after a move (`SpeakersMenu.transferGrace`) a reloaded list keeps the check on that device if it's listed (`RecentTransfer`, one per login). While this runs, "Loading…" shows below the rows and other selections are ignored. The active device does nothing.
- **Devices that can't be chosen.** Spotify lists some devices without an ID, and marks some as restricted (they take no Web API commands). They're still listed, with Unavailable on the right, and the center button does nothing on them. A device without an ID can still have the check.
- **No devices.** The list says "No speakers found. Speakers that are asleep or closed don't appear." (`ListRows.emptyMessage`, centered like an error).
- **Errors.** A failed load shows the message centered, and a failed move keeps the rows and the check, with the message below them. A turn past the last row loads the list again, and so does the center button when no rows show, but not within 2 seconds of a failure, or longer if Spotify asked, as for other lists. A 403 whose body says `PREMIUM_REQUIRED` shows "Choosing a speaker needs Spotify Premium."; a 404 shows "That speaker isn't available now."; others show the usual Spotify message, such as "Could not reach Spotify.". A login that ended switches to the login row, as in the other Spotify menus, even when the request fails after the screen closed.
- **Scopes.** It needs `user-read-playback-state` and `user-modify-playback-state`, which `SpotifyScopes.all` has always asked for, so existing logins already have them.
- **The client.** `SpotifyDevices` (`lib/src/spotify/spotify_devices.dart`) is the interface; `SpotifyWebDevices` uses `SpotifyWebApi.send`, so it shares the token refresh, retries and errors. It turns a `SpotifyApiForbidden` whose `reason` is `PREMIUM_REQUIRED` into `SpotifyPremiumRequired`; other code still gets the `SpotifyApiForbidden`. Without a `SpotifyDevices` in `RotorSpotify`, Speakers says "Speakers aren't available." `SpotifyDevice` is a plain value (ID, name, type, active, restricted), so other playback code can share it. Spotify keeps device IDs only for a while, so the list is read fresh rather than saved.

## About

Settings → About (`AboutMenu`, `lib/src/settings/about_menu.dart`) is the first row of Settings, as on the iPod. Its rows have their values as detail text:

| Row | Value |
|---|---|
| Songs, Albums, Artists, Playlists, Podcasts | How many the library has: Liked Songs, saved albums, followed artists, playlists and saved shows |
| Capacity | ∞ (a screen reader hears "Unlimited"): the Spotify catalog has no size |
| Version | The app's version and build, such as "0.1.0 (1)", from its package info ([`package_info_plus`](https://pub.dev/packages/package_info_plus)) |
| Serial | This install's serial number, with a chevron, since it opens the back of the device |

- **Counts** come from the cached library lists (`RotorSpotify.savedTracks` and the others), the same ones the menus show. `CachedList.total` is the number of items once a list is whole, else Spotify's count from the last page loaded. Opening About warms the first page of each list not loaded yet, one at a time (`CachedList.warm`), so the counts fill in; the rows update as the lists load. A count shows "Loading…" until known, and "—" while logged out or after its list failed. Numbers use the phone's locale, such as "1,234".
- **Version** shows "Loading…" until it's read, and "—" if it can't be.
- **Serial number.** `RotorSettings.ensureSerialNumber` makes it the first time About opens, from `Random.secure`, in the iPod's format: 11 capital letters and digits, the first a digit, without I and O (`makeSerialNumber`). It's saved under `serial_number` with the other settings (`NSUserDefaults` on iOS), so it survives relaunches and is restored with a backup of the phone; it changes only when the app's data is lost, such as when the app is deleted. A saved value that isn't a serial number reads as none (`serialNumber` is null) and a new one is made. The back of the device reads `serialNumber` and leaves the line out without one.

### The back of the device

The center button on Serial fades the screen into the back of the device (`DeviceBackScreen`, `lib/src/settings/device_back.dart`): a mirror-steel surface (a diagonal gradient of light and dark greys with a soft highlight), the Rotor mark (a click wheel: a ring, the center button and a notch for MENU), the engraving's lines and "Serial No." with the serial, all drawn in Flutter. Text and the mark are cut into the steel: darker than it, with a light edge below. The route is a 350 ms crossfade (`DeviceBackRoute`), not a slide or a 3D turn. The center button and MENU go back, with the same fade; the wheel's steps do nothing. A screen reader hears it as one element: "Back of the device", the lines and the serial number.

## Engraving

Settings → Engraving (`EngravingScreen`, `lib/src/settings/engraving_screen.dart`) has two lines to type, each a rounded field in the search field's style (`EngravingField`) with its placeholder ("Line 1", "Line 2") while empty. The first line has the keyboard when the screen opens.

- A line holds up to 24 characters (`RotorSettings.engravingLineLength`), and shows how many it holds on its right, "12/24" (`EngravingScreen.count`). Below the lines, a hint says what the center button does: "Center: next line" on the first, "Center: done" on the second while typing in it (`EngravingScreen.hint`). It's hidden when a press would do nothing, and while the phone's keyboard is up, which has its own Next and Done. A screen reader hears the count with the line ("12 of 24 characters"). Every change is saved at once under `engraving`, as the two lines joined by a line break, without surrounding spaces; clearing both removes it.
- The wheel moves between the lines, with one tick. The center button and the keyboard's Next go to the second line; on the second, they (and Done) put the keyboard away. Typing keeps the screen lit. MENU goes back.

**Privacy.** The engraving and the serial number are kept in the settings store on the phone only. Rotor never sends them to Spotify or anywhere else.

## Tests

- `test/settings/rotor_settings_test.dart`: defaults (Large Text off), toggling, saving and a relaunch on the same fake store, and a failed save; the same for the sort orders, their stable keys and values, and saved orders a list doesn't offer; and the podcast speed: its default (Spotify), saving, going back to Spotify and a relaunch, 1× as its own choice, its stable key and values, and an unknown saved value.
- `test/library/library_sort_test.dart`: each order's comparison, including the articles ("The ", "A ", "An "), "#" names after Z, case, missing values and ties, Artists by name, and the letters (`indexLetter` and which orders have them). `test/library/library_menus_test.dart` checks that Songs, Albums and Podcasts follow the chosen order, and that an open list reorders when it changes.
- `test/device/backlight_test.dart`: the timer (dimming, input starting it again, fingers held down, changing the timeout), a touch on a dim screen swallowed until every finger lifts, `reset`, a repeated ID and `keepLit`, and in the app: the shade over the screen only, a touch on the screen lighting it, leaving the app forgetting a touch that never ended, the first turn, press, ring button and hold after dimming only waking, and Settings → Backlight (its rows, the check and highlight on the current choice, picking one with one tick, saving and applying at once). `test/settings/rotor_settings_test.dart` checks the default, the saved values and persistence.
- `test/feedback/wheel_feedback_test.dart`: the tick and the click follow the settings.
- `test/feedback/click_sound_test.dart`: the WAV file, the audio session, the rate limit and dropped clicks while loading (with fake voices and a fake clock), and that a sound that can't play never throws.
- `test/settings/settings_store_test.dart`: the `shared_preferences` store on `InMemorySharedPreferencesAsync`, including its allow list, and the fallback to defaults in memory when the device store fails (`openSettingsStore`).
- `test/settings/settings_screen_test.dart` drives the app: the toggles, Settings → Sorting (the orders, the check mark and its color, opening on the current order, picking one with one tick, what a screen reader hears and persistence), Settings → Podcasts → Speed (the row's detail, the choices, opening on the current one, picking a speed and Spotify again with one tick, persistence and what a screen reader hears), persistence across a relaunch (Large Text too, which is large from the first frame), Large Text growing the screen at once, exactly one click per step that moves and none for a refused step or with the setting off, and golden images of the Settings menu, also with Large Text on a 320 x 568 pt phone, and of the orders for Songs.
- `test/theme/rotor_theme_test.dart` checks what `largeText()` grows, by how much, and that it leaves the rest alone.
- `test/screens/list_screen_test.dart` checks Large Text on a 320 x 568 pt phone: whole rows with the highlight in view, ellipsized titles and details, the art panel, and a golden image.
- `test/spotify/spotify_devices_test.dart`: device parsing (IDs that are null or empty, restricted devices, entries skipped), type labels, the requests and the transfer body, 204 from `GET /me/player`, and the Premium, 403, 404 and network errors.
- `test/settings/speakers_menu_test.dart` drives the app: the rows, their types and the check, the None row with no active device, moving playback with and without something playing, the check moving, devices that can't be chosen, the empty message, a new load each time the screen opens, the error messages and the retry, the login row, and golden images of the list and the empty state.
- `test/settings/about_test.dart`: the serial number (made once, its format, kept across a relaunch, a bad saved value made again), the engraving (trimming, cutting, clearing, saving), Settings → About driven in the app (the counts with a fake library, logged out, the version loading, failing and read) and the back of the device (its text, the fade, center and MENU going back), Settings → Engraving (typing both lines, the center button and the wheel moving between them, the length limit, the counts and the hint, and both fitting a narrow phone with Large Text, opening with the saved lines), and a golden image of the back.
- `FakeClickSound`, `FakeSettingsStore` and `FakeSpotifyDevices` are in `test/support/`.

The sound's feel and volume, mixing with Spotify, and the silent switch can only be checked on a phone, and so can moving playback to a real speaker.
