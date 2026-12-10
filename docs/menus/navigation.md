# Navigation

## Wheel input

The shell owns a `WheelRouter` (`lib/src/navigation/wheel_router.dart`).

- Each screen wraps itself in a `WheelInput` with its step and center button callbacks. The input registers with the router together with its route.
- The router sends each step and center press to the input whose route is current. A screen that is covered, or sliding out after going back, gets nothing.
- **Steps.** Clockwise (+1) moves the highlight down. The step callback returns whether the highlight moved, so the wheel plays exactly one tick per move, and none at the top or bottom of a list or on a screen with nothing to move.
- **Acceleration.** On a list of more than 100 loaded rows and more than two screenfuls, the list screen asks a `WheelAcceleration` how many rows each step moves, so a fast spin moves up to 3 rows per step (see [Click wheel](../click-wheel.md#acceleration)). It's still one tick per step. A step that would pass the first or last row stops on it; a step that starts there does nothing and doesn't tick, as before, and past the last loaded row it asks for more. Menus and other short lists always move one row per step. A list that is still loading counts once more than 100 rows are in: until then, the wheel's speed is measured but each step moves one row, and once the list qualifies the rows per step climb 2, then 3, never jumping straight from 1 to 3. `ListScreen.acceleration` holds the tuning.
- **The letter on a fast spin.** On a list in alphabetical order, the highlighted row's letter shows large in the middle of the rows (beside the art panel, when it shows) while a step moves several rows, as on later iPod firmware: a dark, see-through rounded square (`LetterOverlay`, 2.75 rows on a side, so it grows with Large Text) with the letter in white. Each step that moves several rows shows the letter of the row it lands on and keeps it up for 600 ms (`ListScreen.letterHold`); once the spin slows to one row per step or stops, it fades out over 250 ms (`ListScreen.letterFade`), still following the highlight until it's gone. Screen reader adjustments hide it. A list is alphabetical when its source gives each row a letter (`ListRows.letters`); lists without letters, such as menus, Liked Songs, playlists and lists sorted by date, never show one. See [Sorting](../feedback-and-settings.md#sorting) for which orders have letters.
- **Loading ahead of a fast spin.** While the wheel turns at least as fast as the first acceleration band, the screen asks its source for 32 steps' worth of rows at the fastest band past the highlight (about half a second of spinning), on top of the usual screenful. This starts before a loading list is long enough to accelerate, so a long Spotify list loads its first pages early and qualifies within the first dozen or so rows of a fast spin. A source that loads more slowly than the spin moves can still make it stop on the last loaded row until the next page arrives.
- **Screen reader adjustments** go to the input's `onAdjust`. A list moves exactly one row for each, so the row the screen reader announced as the next value is right, and they never count towards the wheel's speed.
- **Center button.** Runs the highlighted item's `onSelect`, changes the setting a toggle row names, or else opens its `opens` spec. A row with none of these does nothing.
- **Holding the center button.** The wheel's `onCenterHold` goes to the input's `onHold` (see [Click wheel](../click-wheel.md#touch-areas)). A list runs the highlighted row's `onHold` and reports it handled, so the wheel ticks once and letting go doesn't also select the row. A row without one, or a screen without `onHold`, reports it unhandled, and letting go selects the row as for a normal press, so a slow press on a menu still opens it.
- **Screen readers.** A `WheelInput` also gives the wheel's screen reader value: the highlighted row, with the rows above and below as the decreased and increased values. The router tells the shell after the frame, and the shell updates the wheel.
- **Previous, Next and Play/Pause** go to `PlaybackButtons`, not to the screen, so they work the same on every screen. See [Playback](../playback.md#wheel-buttons).

## Going back

- MENU calls `Navigator.maybePop`, which is also what the Android back gesture does, so the two always behave the same. A screen that needs to handle going back itself can use a `PopScope`, and both MENU and back follow it.
- The root route is wrapped in `PopScope(canPop: false)`. On the main menu, MENU and the back gesture do nothing, and the back gesture doesn't close the app.

## Tests

- `test/navigation/navigation_test.dart` drives the whole app with simulated wheel turns and taps: every menu item opens and MENU comes back, one tick per move and none at the ends, steps reach only the screen on top, MENU and the Android back gesture at the root, and the screen reader adjustments. Empty screens are checked on a small test tree, since the menus have none.
