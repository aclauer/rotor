# Feedback and settings

Each wheel step that moves plays a haptic tick and a soft click. Both can be turned off in Settings, and both are on by default.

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

- `RotorSettings` (`lib/src/settings/rotor_settings.dart`) holds the on/off settings, each a `BoolSetting` with a key and a default: `haptics` and `click_sound`, both on. Changes notify listeners at once and save in the background.
- They're saved in a `SettingsStore` (`lib/src/settings/settings_store.dart`). The app uses `SharedPreferencesSettingsStore` ([`shared_preferences`](https://pub.dev/packages/shared_preferences): `NSUserDefaults` on iOS, `DataStore` on Android), opened by `openSettingsStore` in `main` before the first frame, so settings persist across launches. If it can't be opened, the app starts with the defaults in memory.
- `RotorSettingsScope` provides the settings to the screens, and rebuilds rows that show a setting when it changes.

### The Settings menu

`MenuTree.settings` lists the rows. A `ListItem` with `toggles` set to a `BoolSetting` is a toggle row:

- its detail text is On or Off, and it has no chevron
- the center button turns it the other way, then plays one tick that follows the new value: turning Click Sound on plays a click, and turning Haptics off plays only the click
- a screen reader hears the value with the row, such as "Haptics, On"

To add a setting, add a `BoolSetting` and a row to `MenuTree.settings`. Other rows go in the same list, such as Spotify, which opens the account screen.

## Tests

- `test/settings/rotor_settings_test.dart`: defaults, toggling, saving and a relaunch on the same fake store, and a failed save.
- `test/feedback/wheel_feedback_test.dart`: the tick and the click follow the settings.
- `test/feedback/click_sound_test.dart`: the WAV file, the audio session, the rate limit and dropped clicks while loading (with fake voices and a fake clock), and that a sound that can't play never throws.
- `test/settings/settings_store_test.dart`: the `shared_preferences` store on `InMemorySharedPreferencesAsync`, including its allow list, and the fallback to defaults in memory when the device store fails (`openSettingsStore`).
- `test/settings/settings_screen_test.dart` drives the app: the toggles, persistence across a relaunch, exactly one click per step that moves and none for a refused step or with the setting off, and a golden image of the Settings menu.
- `FakeClickSound` and `FakeSettingsStore` are in `test/support/`.

The sound's feel and volume, mixing with Spotify, and the silent switch can only be checked on a phone.
