# Device layout

The device lives in `lib/src/device/`. It draws the body, the screen in its frame and the click wheel, with every color and size from the `RotorTheme` and every position from a `DeviceLayout`.

## Pieces

- `DeviceLayout` (`device_layout.dart`) is data: margins, the wheel's size and position, and the center button's size. `DeviceLayout.classic` is the default. `RotorApp` provides it to the widget tree, and widgets read it with `DeviceLayout.of(context)`. Make a variant with `copyWith`.
- `DeviceLayout.resolve(size, safeArea)` turns the layout into a `DeviceGeometry`: the body, screen frame and wheel rectangles for a window. It's plain Dart, so the geometry is unit-tested without widgets.
- `DeviceFrame` (`device_frame.dart`) takes a `screen` widget and a `wheel` widget and places them where the geometry says. The screen can be any widget. It fills the screen, is clipped to its rounded corners, and gets a `MediaQuery` with no padding, since the screen is already clear of the safe area.
- `ScreenFrame` draws the light bezel, the thin dark border and the screen background.
- `TitleBar` (`title_bar.dart`) is the bar across the top of the screen: the title centered, the play indicator on the left and the battery on the right. See [Title bar](#title-bar).
- `WheelFace` (`wheel_face.dart`) is the look of the wheel, passed as `ClickWheel.child`: the ring, the center button, MENU in `wheelLabelStyle`, and the previous, next and play/pause icons in `wheelIconColor`.
- `transportIconPath` (`transport_icons.dart`) draws the three icons as filled paths on a 12-unit-tall grid. They are drawn shapes, not text or font glyphs.

## Title bar

- **Title.** Centered in `titleTextStyle`, on one line (bigger, in a taller bar, with Large Text), with an ellipsis when it's too long. Each side of the bar keeps `TitleBar.sideWidth` (34 pt) for its icon whether the icon shows or not, so the title stays centered and doesn't move when an icon appears.
- **Play indicator.** ▶ while a track plays, ❚❚ while one is paused, and nothing when no track is loaded, read from `Playback.state` in the `PlaybackScope` (see [Playback](playback.md)). After a disconnect it keeps showing the last known state. It's a drawn shape (`playIndicatorPath` in `status_icons.dart`), 6 x 8 pt, `TitleBar.playIndicatorInset` (9 pt) from the left, in `statusIconColor`.
- **Battery.** A 19 x 9 pt rounded outline with a terminal, `TitleBar.batteryInset` (6.5 pt) from the right, in `statusIconColor`, filled up to the charge in `batteryFillColor` (15 pt wide when full). On the charger (charging, or full), a bolt in `statusIconColor` is drawn over it. Screen readers hear "Battery 73%" or "Battery 73%, charging".
- **Where the level comes from.** `RotorApp(battery: …)` takes a `BatterySource` (`lib/src/battery/battery.dart`). The app makes a `BatteryMonitor` from it and provides it in a `BatteryScope`. The monitor reads the source when the app starts, whenever the charger is plugged in or out or the battery fills, every 60 seconds (`BatteryMonitor.defaultRefreshInterval`) while the app is visible, and when the app comes back to the foreground. iOS and Android don't announce level changes on their own, hence the timer; iOS reports the level in steps of 5% anyway.
- **The real source.** `main.dart` passes a `PluginBatterySource`, which uses the `battery_plus` plugin (on iOS, `UIDevice.batteryLevel` and `batteryState` with battery monitoring on). It supports Swift Package Manager and also works on Android.
- **No battery.** Where the phone reports none, such as the iOS Simulator, or without a source, as in most tests, the battery is hidden rather than shown full, so it never shows a level that isn't real.

## How it scales

- **Phones.** When the window is no wider than `maxAspectRatio` (0.6, width / height), the body fills the window. The phone's own rounded corners are the body's corners, so there's no outline.
- **The wheel** is `wheelWidthFraction` (2/3) of the width inside `sideMargin` (24 pt on each side), rounded down to whole points so its edges stay crisp: 236 pt on a 402 pt-wide phone. It's centered under the screen (the middle of the safe area, so unequal side insets don't push it off-center) and sits `wheelBottomMargin` (28 pt) above the bottom of the safe area, within thumb reach, and clear of the home indicator gesture. Its size depends only on the width, so it's the same size on phones of the same width, whatever their height.
- **The screen frame** fills the space above: from `screenTopMargin` (12 pt) below the top of the safe area down to `screenWheelGap` (32 pt) above the wheel, with `sideMargin` on each side. Taller phones get a taller screen.
- **Short windows.** If the screen would be shorter than `minScreenHeight` (120 pt), the wheel shrinks instead.
- **Wide windows.** On a window wider than `maxAspectRatio`, such as a tablet or an unfolded foldable, where Android may not keep the app in portrait, the body becomes a rounded, outlined device of that aspect ratio. It's centered in the safe area, `letterboxMargin` (16 pt) from its edges, on `backdropColor`. The screen and wheel are laid out inside the body by the same rules.

## The wheel

- `WheelFace` reads `centerButtonFraction` from `DeviceLayout.of(context)`, the same value the app passes to `ClickWheel` (0.38 of the wheel's radius), so the drawn center button matches its touch area.
- The labels and icons sit at fixed fractions of the wheel's radius, and both scale with the wheel: at a 112 pt radius, MENU is the theme's `wheelLabelStyle` size. MENU doesn't follow the system text size or the Large Text setting, since it's printed on the hardware.
- `DeviceFrame` puts the screen and the wheel in their own repaint boundaries, so a change on the screen, such as the highlight moving, doesn't repaint the wheel or the body.
- `ClickWheel` hides its look from screen readers. It is an adjustable control that steps the screen, with a button over each part of the ring: Menu, Previous, Next, Play/Pause, and Select for the center button. See [Click wheel](click-wheel.md).
- The wheel claims every touch inside its circle, so gestures that belong to the page, such as swipes or back gestures, must start outside the wheel.

## Screens

`RotorApp` builds one `DeviceShell` (`lib/src/navigation/device_shell.dart`), which puts the app's `Navigator` in the `DeviceFrame` as the screen, next to one `ClickWheel` with the `WheelFace`. Screens are routes on that navigator and draw only what's inside the screen. See [Menus and navigation](menus.md).

## Art panel

`DeviceLayout.showsArtPanel` says whether list screens may show an art panel. `ListScreen` takes an optional `artPanel` widget and shows it on the right, `ListScreen.artPanelFraction` (106/256) of the screen's width, from under the title bar to the bottom, only when `showsArtPanel` is on. The rows and the highlight then fill the rest of the width. With no panel, or the setting off, the rows fill the width. No screen passes a panel yet; a screen that shows album art passes it as `artPanel`.

## Tests

- `test/device/device_layout_test.dart` checks the geometry at phone and tablet sizes, including that nothing overlaps or leaves the safe area.
- `test/device/device_frame_test.dart` checks the same in the widget tree, and compares golden images of the device on the main menu at 320 x 568, 375 x 667, 402 x 874 and 440 x 956 pt at 2x, and on an 800 x 1280 tablet at 1x (`test/device/goldens/`).
- `test/device/title_bar_test.dart` checks that the play indicator follows the player state, the battery level, fill and charging bolt through a `FakeBatterySource` (`test/support/fake_battery.dart`), the `BatteryMonitor`'s reads, the `PluginBatterySource` on a mock channel, and that the title stays centered and ellipsizes between the icons at 320 x 568, 402 x 874 and 440 x 956 pt.
- The device goldens show a track playing and the battery at 73%, except `classic_device_idle_iphone_17_pro_402x874.png`, the main menu with nothing loaded and no battery, as on first launch or in the Simulator. `title_bar_paused_charging.png` shows ❚❚ and the battery with its charging bolt.
- `test/screens/list_screen_test.dart` and `test/screens/clock_screen_test.dart` have golden images of list screens and the clock (`test/screens/goldens/`), made and compared the same way.

### Golden images

- **Linux only.** Golden images are made and checked on Linux, as in CI. macOS draws text with different anti-aliasing: several hundred pixels per image, as many as a missing icon. So the golden tests (tagged `golden`) are skipped on other platforms, and `flutter test` on a Mac reports them as skipped.
- **Making them.** After a deliberate change to the look, push the branch. The `Analyze and test` check fails and uploads a `golden-failures` artifact. Its `*_testImage.png` files are the new Linux images: check them, then copy each over its golden in the test's `goldens/` folder and commit. A golden that doesn't exist yet fails without writing a `*_testImage.png`, so new goldens come from the `Update goldens` workflow. Or run the `Update goldens` workflow (`.github/workflows/update-goldens.yml`) by hand on the branch (Actions, Update goldens, Run workflow; it can be started once the workflow file is on `main`). It runs `flutter test --update-goldens --tags golden` on Linux and uploads all the images as a `goldens` artifact. Don't commit images made with `--update-goldens` on a Mac.
- **Comparing them.** The golden tests use `ThresholdGoldenFileComparator` (`test/support/golden_comparator.dart`): a pixel counts as different only if a color channel differs by more than 48 of 255, and a golden fails if more than 0.01% of its pixels differ. That leaves room for small rendering changes, such as after a Flutter upgrade. A missing shape or a changed color is far over: one missing transport icon is about three times the limit on the 402 x 874 golden.
- **Logging.** Whenever any pixel changed, the comparator prints how many pixels changed and how many crossed the threshold, so the CI log shows how much of the allowance is used.
- **Scope.** The comparator applies only where a test group calls `useThresholdGoldenComparator()`. Other golden tests would use Flutter's exact comparator. `test/device/golden_comparator_test.dart` runs on every platform and proves the threshold still catches a missing play/pause icon and a changed icon or label color.
