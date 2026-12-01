# Feedback and settings

Each wheel step that moves plays a haptic tick and a soft click. Both can be turned off in Settings, and both are on by default. Settings also has Large Text, off by default.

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

- `RotorSettings` (`lib/src/settings/rotor_settings.dart`) holds the on/off settings, each a `BoolSetting` with a key and a default: `haptics` and `click_sound`, both on, and `large_text`, off. Changes notify listeners at once and save in the background.
- They're saved in a `SettingsStore` (`lib/src/settings/settings_store.dart`). The app uses `SharedPreferencesSettingsStore` ([`shared_preferences`](https://pub.dev/packages/shared_preferences): `NSUserDefaults` on iOS, `DataStore` on Android), opened by `openSettingsStore` in `main` before the first frame, so settings persist across launches. If it can't be opened, the app starts with the defaults in memory.
- `RotorSettingsScope` provides the settings to the screens, and rebuilds rows that show a setting when it changes.

### The Settings menu

`MenuTree.settings` lists the rows. A `ListItem` with `toggles` set to a `BoolSetting` is a toggle row:

- its detail text is On or Off, and it has no chevron
- the center button turns it the other way, then plays one tick that follows the new value: turning Click Sound on plays a click, and turning Haptics off plays only the click
- a screen reader hears the value with the row, such as "Haptics, On"

To add a setting, add a `BoolSetting` and a row to `MenuTree.settings`. Other rows go in the same list, such as Spotify, which opens the account screen.

## Large Text

Settings → Large Text makes the text on the screen bigger. It's a theme transform: `RotorTheme.largeText()` returns a copy of the theme with these grown by `RotorTheme.largeTextScale` (1.3 / 1.1, about 1.18):

- the list rows' title, selected title and detail text, and `listRowHeight` (24 → 28 pt)
- the title bar's text and `titleBarHeight` (22 → 26 pt)
- the Now Playing title, artist, album and times

Classic itself is already 1.1 times the hardware's proportions (`RotorTheme.textScale`), since those read a little small on a phone: 13.2 pt list text in 24 pt rows, and a 22 pt title bar. Large Text keeps the text sizes it had before that, 1.3 times the hardware's (15.6 pt list text), so it multiplies Classic by 1.3 / 1.1 rather than 1.3. Multiplying by 1.3 again would make it about 1.43 times the hardware's, which fits only 8 rows on a 320 x 568 pt phone and crowds Now Playing.

The heights are rounded to whole points, so the highlight and the title bar keep crisp edges. Everything else stays as it is: MENU and the wheel icons are printed on the hardware, the status icons and progress bar keep their size, and the Clock is already large.

`RotorApp` listens to the settings and provides `theme.largeText()` in the `RotorThemeScope` while the setting is on, so every screen gets it through `RotorTheme.of`, and changes at once when the setting does. No screen checks the setting itself. List screens fit fewer, taller rows, still whole ones, and long titles and detail text still end with an ellipsis.

The text doesn't follow the phone's own text size: rows and the title bar have fixed heights, so they use `TextScaler.noScaling`, and following the system would need a three-way setting (Off, On, Follow System) and layouts for every system size. The explicit toggle keeps the look predictable.

## Tests

- `test/settings/rotor_settings_test.dart`: defaults (Large Text off), toggling, saving and a relaunch on the same fake store, and a failed save.
- `test/feedback/wheel_feedback_test.dart`: the tick and the click follow the settings.
- `test/feedback/click_sound_test.dart`: the WAV file, the audio session, the rate limit and dropped clicks while loading (with fake voices and a fake clock), and that a sound that can't play never throws.
- `test/settings/settings_store_test.dart`: the `shared_preferences` store on `InMemorySharedPreferencesAsync`, including its allow list, and the fallback to defaults in memory when the device store fails (`openSettingsStore`).
- `test/settings/settings_screen_test.dart` drives the app: the toggles, persistence across a relaunch (Large Text too, which is large from the first frame), Large Text growing the screen at once, exactly one click per step that moves and none for a refused step or with the setting off, and golden images of the Settings menu, also with Large Text on a 320 x 568 pt phone.
- `test/theme/rotor_theme_test.dart` checks what `largeText()` grows, by how much, and that it leaves the rest alone.
- `test/screens/list_screen_test.dart` and `test/now_playing/now_playing_screen_test.dart` check Large Text on a 320 x 568 pt phone: whole rows with the highlight in view, ellipsized titles and details, the art panel, Now Playing with long names and nothing outside the screen, and golden images.
- `FakeClickSound` and `FakeSettingsStore` are in `test/support/`.

The sound's feel and volume, mixing with Spotify, and the silent switch can only be checked on a phone.
