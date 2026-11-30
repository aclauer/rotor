# Device layout

The device lives in `lib/src/device/`. It draws the body, the screen in its frame and the click wheel, with every color and size from the `RotorTheme` and every position from a `DeviceLayout`.

## Pieces

- `DeviceLayout` (`device_layout.dart`) is data: margins, the wheel's size and position, and the center button's size. `DeviceLayout.classic` is the default. `RotorApp` provides it to the widget tree, and widgets read it with `DeviceLayout.of(context)`. Make a variant with `copyWith`.
- `DeviceLayout.resolve(size, safeArea)` turns the layout into a `DeviceGeometry`: the body, screen frame and wheel rectangles for a window. It's plain Dart, so the geometry is unit-tested without widgets.
- `DeviceFrame` (`device_frame.dart`) takes a `screen` widget and a `wheel` widget and places them where the geometry says. The screen can be any widget. It fills the screen, is clipped to its rounded corners, and gets a `MediaQuery` with no padding, since the screen is already clear of the safe area.
- `ScreenFrame` draws the light bezel, the thin dark border and the screen background.
- `TitleBar` (`title_bar.dart`) is the bar across the top of the screen with the title centered.
- `WheelFace` (`wheel_face.dart`) is the look of the wheel, passed as `ClickWheel.child`: the ring, the center button, MENU in `wheelLabelStyle`, and the previous, next and play/pause icons in `wheelIconColor`.
- `transportIconPath` (`transport_icons.dart`) draws the three icons as filled paths on a 12-unit-tall grid. They are drawn shapes, not text or font glyphs.

## How it scales

- **Phones.** When the window is no wider than `maxAspectRatio` (0.6, width / height), the body fills the window. The phone's own rounded corners are the body's corners, so there's no outline.
- **The wheel** is `wheelWidthFraction` (2/3) of the width inside `sideMargin` (24 pt on each side), rounded down to whole points so its edges stay crisp: 236 pt on a 402 pt-wide phone. It's centered under the screen (the middle of the safe area, so unequal side insets don't push it off-center) and sits `wheelBottomMargin` (28 pt) above the bottom of the safe area, within thumb reach, and clear of the home indicator gesture. Its size depends only on the width, so it's the same size on phones of the same width, whatever their height.
- **The screen frame** fills the space above: from `screenTopMargin` (12 pt) below the top of the safe area down to `screenWheelGap` (32 pt) above the wheel, with `sideMargin` on each side. Taller phones get a taller screen.
- **Short windows.** If the screen would be shorter than `minScreenHeight` (120 pt), the wheel shrinks instead.
- **Wide windows.** On a window wider than `maxAspectRatio`, such as a tablet or an unfolded foldable, where Android may not keep the app in portrait, the body becomes a rounded, outlined device of that aspect ratio. It's centered in the safe area, `letterboxMargin` (16 pt) from its edges, on `backdropColor`. The screen and wheel are laid out inside the body by the same rules.

## The wheel

- `WheelFace` reads `centerButtonFraction` from `DeviceLayout.of(context)`, the same value the app passes to `ClickWheel` (0.38 of the wheel's radius), so the drawn center button matches its touch area.
- The labels and icons sit at fixed fractions of the wheel's radius, and both scale with the wheel: at a 112 pt radius, MENU is the theme's `wheelLabelStyle` size. MENU doesn't follow the system text size, since it's printed on the hardware.
- `DeviceFrame` puts the screen and the wheel in their own repaint boundaries, so a change on the screen, such as a step count, doesn't repaint the wheel or the body.
- `ClickWheel` hides its look from screen readers and adds a button over each part of the ring: Menu, Previous, Next, Play/Pause, and Select for the center button. A screen reader tap calls the same callback as a real tap. See [Click wheel](click-wheel.md).
- The wheel claims every touch inside its circle, so gestures that belong to the page, such as swipes or back gestures, must start outside the wheel.

## Placeholder screen

`PlaceholderScreen` (`lib/src/placeholder_screen.dart`) is the first screen until the menus exist. It shows the device with a "Rotor" title bar, the number of wheel steps and the last button pressed, for trying the wheel on a phone.

## Tests

- `test/device/device_layout_test.dart` checks the geometry at phone and tablet sizes, including that nothing overlaps or leaves the safe area.
- `test/device/device_frame_test.dart` checks the same in the widget tree, and compares golden images of the device at 320 x 568, 375 x 667, 402 x 874 and 440 x 956 pt at 2x, and on an 800 x 1280 tablet at 1x (`test/device/goldens/`).

### Golden images

- **Linux only.** Golden images are made and checked on Linux, as in CI. macOS draws text with different anti-aliasing: several hundred pixels per image, as many as a missing icon. So the golden tests (tagged `golden`) are skipped on other platforms, and `flutter test` on a Mac reports them as skipped.
- **Making them.** After a deliberate change to the look, push the branch. The `Analyze and test` check fails and uploads a `golden-failures` artifact. Its `*_testImage.png` files are the new Linux images: check them, then copy each over its golden in `test/device/goldens/` and commit. Or run the `Update goldens` workflow (`.github/workflows/update-goldens.yml`) by hand on the branch (Actions, Update goldens, Run workflow; it can be started once the workflow file is on `main`). It runs `flutter test --update-goldens --tags golden` on Linux and uploads all the images as a `goldens` artifact. Don't commit images made with `--update-goldens` on a Mac.
- **Comparing them.** The golden tests use `ThresholdGoldenFileComparator` (`test/support/golden_comparator.dart`): a pixel counts as different only if a color channel differs by more than 48 of 255, and a golden fails if more than 0.01% of its pixels differ. That leaves room for small rendering changes, such as after a Flutter upgrade. A missing shape or a changed color is far over: one missing transport icon is about three times the limit on the 402 x 874 golden.
- **Logging.** Whenever any pixel changed, the comparator prints how many pixels changed and how many crossed the threshold, so the CI log shows how much of the allowance is used.
- **Scope.** The comparator applies only where a test group calls `useThresholdGoldenComparator()`. Other golden tests would use Flutter's exact comparator. `test/device/golden_comparator_test.dart` runs on every platform and proves the threshold still catches a missing play/pause icon and a changed icon or label color.
