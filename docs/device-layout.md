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

- **Title.** Centered in `titleTextStyle`, on one line, with an ellipsis when it's too long. Each side of the bar keeps `TitleBar.sideWidth` (34 pt) for its icon whether the icon shows or not, so the title stays centered and doesn't move when an icon appears. A screen can give a fuller title as well (`TitleBar.longTitle`, from `ListSpec.longTitle`), such as an artist's list with the artist, "Queen · All Albums"; it shows only when it fits on the line whole, measured with the title style, else the screen's own title shows, so the context never pushes the screen's name into the ellipsis.
- **The hint.** For a moment, "Hold center for options" stands in the title's place (`TitleBar.showsHoldHint`), or "Hold for options" where that doesn't fit whole. It's in `titleHintTextStyle`, regular weight in gray, so it isn't taken for a title; the gray keeps a contrast of at least 4.5:1 on the bar. When it shows, and how often, is in [Library options](menus/library-options.md#the-hint).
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

`RotorApp` builds one `DeviceShell` (`lib/src/navigation/device_shell.dart`), which puts the app's `Navigator` in the `DeviceFrame` as the screen, next to one `ClickWheel` with the `WheelFace`. Screens are routes on that navigator and draw only what's inside the screen. See [Menus and navigation](menus/index.md).

## Art panel

`DeviceLayout.showsArtPanel` says whether list screens show an art panel. `ListScreen` shows it on the right, `ListScreen.artPanelFraction` (106/256) of the screen's width, from under the title bar to the bottom, only when `showsArtPanel` is on. The rows and the highlight then fill the rest of the width, and scroll by whole rows as before. With the setting off, the rows fill the width and no art loads. The panel is a `ListArtPanel` for the highlighted row, unless the screen passes its own `artPanel`.

**Shape on the tall screen.** The screen is tall, so the panel is a narrow column, about 143 × 440 pt on an iPhone 17 Pro. Filling it with the cover, as on the 4:3 hardware, would crop away about two thirds of each cover, and a panel across the top would cost three or four rows. So the panel stays a full-height column: the cover is a square as wide as the panel, centered, and above and below it the same image fills the column, soft and a little darker, so the column still reads as one block of art. The soft copy is the decoded cover drawn once into a tiny image `ArtPanel.softWidth` (16) pixels across, with a plain dark fill (`ArtPanel.backgroundShade`) over it, then scaled up to the panel with smooth filtering: it looks like a heavy blur, with no filter to run each frame, and draws the same with Impeller and Skia. It's made again only when the cover or the panel's shape changes, and not at all when the panel is about square. Decoded covers are cached by URL. The panel is its own repaint boundary, so moving the highlight doesn't repaint it. The trade-off is a cover smaller than the column. On a squarer screen the soft bands shrink away.

**Which art** (`ListArtPanel`, `lib/src/art/list_art_panel.dart`):

- A row with `ListItem.art`: its image. The Spotify rows (songs, episodes, albums, artists, playlists and shows, in the library, Stats and Search result lists), and the rows of an artist's menu, with the artist's photo, have a `SpotifyArt` with the item's Web API images; the panel takes the smallest image at least as wide as the panel in physical pixels (`SpotifyImage.pick`). An item with no images shows the placeholder.
- Any other row, such as in the main menu, Music, Settings or the Search kinds: the cover of what Spotify has loaded, from `Playback.fetchImage`, the same as Now Playing. With nothing loaded, the placeholder.
- No rows yet, while a list loads: the placeholder.

**Loading and showing** (`ArtPanel`, `lib/src/art/art_panel.dart`):

- A new image loads only once the highlight has rested for `ArtPanel.defaultDebounce` (150 ms), so a spin loads nothing until it stops. The old image stays meanwhile, so nothing flickers. Going back to the image on show before the wait ends loads nothing.
- Until a panel has shown an image, one already in memory shows at once, with no wait and no fade, so a newly opened screen starts on its art rather than the placeholder. The last playing cover is kept for this, so every menu opens on it.
- Each later image, or the placeholder, fades in over `ArtPanel.defaultFade` (200 ms).
- An image that fails to load, or whose bytes aren't an image, shows the placeholder. Showing the row again tries again; the playing cover is also tried again when the playback state changes.
- The placeholder is the theme's `progressTrackColor` with a faint disc in `progressTrackBorderColor`, like Now Playing's empty cover.
- Screen readers skip the panel; the rows say what's highlighted.

**Cache** (`ArtCache`, `lib/src/art/art_cache.dart`): list images load with a plain GET through the app's `http.Client` (`ArtCache.http`, made in `main.dart` and held by `RotorSpotify.art`; Spotify's image URLs need no login). The most recently used images stay in memory, up to 120 images and 12 MB of encoded bytes. The decoded images live in Flutter's own image cache, outside that limit. Two loads of a URL at once share one request, and a failure isn't kept. Without `RotorSpotify.art`, list rows show the placeholder.

## Tests

- `test/device/device_layout_test.dart` checks the geometry at phone and tablet sizes, including that nothing overlaps or leaves the safe area.
- `test/device/device_frame_test.dart` checks the same in the widget tree, and compares golden images of the device on the main menu at 320 x 568, 375 x 667, 402 x 874 and 440 x 956 pt at 2x, and on an 800 x 1280 tablet at 1x (`test/device/goldens/`).
- `test/art/art_cache_test.dart` checks the cache: keeping images, shared requests, failures, the image and byte limits, and the HTTP requests. `test/art/art_panel_test.dart` drives the app with fake images: the highlighted row's image and its size, the wait during a spin, the cache, the fade, failures, bytes that aren't an image and rows without images showing the placeholder, the playing cover in menus (on the first frame of a newly opened menu, a new track, a retry), the panel off, and which rows carry art. It has golden images of a list with art and of the main menu with the playing cover (`test/art/goldens/`).
- `test/device/title_bar_test.dart` checks that the play indicator follows the player state, the battery level, fill and charging bolt through a `FakeBatterySource` (`test/support/fake_battery.dart`), the `BatteryMonitor`'s reads, the `PluginBatterySource` on a mock channel, and that the title stays centered and ellipsizes between the icons at 320 x 568, 402 x 874 and 440 x 956 pt, and that a fuller title shows only when it fits whole.
- The device goldens show a track playing and the battery at 73%, except `classic_device_idle_iphone_17_pro_402x874.png`, the main menu with nothing loaded and no battery, as on first launch or in the Simulator. `title_bar_paused_charging.png` shows ❚❚ and the battery with its charging bolt.
- `test/screens/list_screen_test.dart` and `test/screens/clock_screen_test.dart` have golden images of list screens and the clock (`test/screens/goldens/`), made and compared the same way.

### Golden images

- **Linux only.** Golden images are made and checked on Linux, as in CI. macOS draws text with different anti-aliasing: several hundred pixels per image, as many as a missing icon. So the golden tests (tagged `golden`) are skipped on other platforms, and `flutter test` on a Mac reports them as skipped.
- **Making them.** After a deliberate change to the look, push the branch. The `Analyze and test` check fails and uploads a `golden-failures` artifact. Its `*_testImage.png` files are the new Linux images: check them, then copy each over its golden in the test's `goldens/` folder and commit. A golden that doesn't exist yet fails without writing a `*_testImage.png`, so new goldens come from the `Update goldens` workflow. Or run the `Update goldens` workflow (`.github/workflows/update-goldens.yml`) by hand on the branch (Actions, Update goldens, Run workflow; it can be started once the workflow file is on `main`). It runs `flutter test --update-goldens --tags golden` on Linux and uploads all the images as a `goldens` artifact. Don't commit images made with `--update-goldens` on a Mac.
- **Comparing them.** The golden tests use `ThresholdGoldenFileComparator` (`test/support/golden_comparator.dart`): a pixel counts as different only if a color channel differs by more than 48 of 255, and a golden fails if more than 0.01% of its pixels differ. That leaves room for small rendering changes, such as after a Flutter upgrade. A missing shape or a changed color is far over: one missing transport icon is about three times the limit on the 402 x 874 golden.
- **Logging.** Whenever any pixel changed, the comparator prints how many pixels changed and how many crossed the threshold, so the CI log shows how much of the allowance is used.
- **Scope.** The comparator applies only where a test group calls `useThresholdGoldenComparator()`. Other golden tests would use Flutter's exact comparator. `test/device/golden_comparator_test.dart` runs on every platform and proves the threshold still catches a missing play/pause icon and a changed icon or label color.
