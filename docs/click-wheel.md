# Click wheel

The click wheel lives in `lib/src/click_wheel/`.

## Pieces

- `WheelStepper` (pure Dart) turns touch points, relative to the wheel's center, into signed steps. Clockwise is +1 and counter-clockwise is -1.
- `ClickWheel` is the widget. It reports steps through `onStep`, and taps through `onMenu` (top), `onNext` (right), `onPlayPause` (bottom), `onPrevious` (left) and `onCenter`, and a held center button or MENU through `onCenterHold` and `onMenuHold`.
- `Haptics` (`lib/src/haptics/`) plays the tick. `SystemHaptics` uses `HapticFeedback.selectionClick`. Tests use `FakeHaptics` from `test/support/`, which counts ticks. In the app, the wheel's `Haptics` is a `WheelFeedback`, which plays the tick and the click sound as the settings allow (see [Feedback and settings](feedback-and-settings.md)).

## Steps

- Each touch sample is converted to an angle. The change from the previous sample is wrapped into (-180°, 180°], so crossing the left side of the wheel is a small move, not a jump of 360°.
- Detents sit every `degreesPerStep` (default 15°, so 24 steps per turn), and the touch-down point is the middle of one.
- A step fires when the finger passes the halfway line to the next detent by more than `hysteresisDegrees` (default 3°). The first step fires after 10.5°, and later steps every 15°. Going back fires after twice the hysteresis past the line (about 6° just after a step), so reversing is quick, but a finger wobbling on a line doesn't tick repeatedly.
- A fast move between two samples can produce several steps at once. `onStep` is still called once per step.
- While the finger is closer to the center than half the center button's radius, its angle isn't reliable, so tracking pauses. It resumes, without producing steps for the jump, when the finger moves back out.

## Acceleration

A fast, sustained spin through a long list moves several rows per step. Normal turning is unchanged: one row per 15° step.

- `WheelAcceleration` (`lib/src/click_wheel/wheel_acceleration.dart`, pure Dart) is told about each step and returns how many rows it moves. The wheel and `WheelStepper` don't know about it: the list screen applies it (see [Menus](menus/navigation.md#wheel-input)).
- It measures speed from when the steps arrive. Steps are a fixed 15° apart, so steps per second is the wheel's angular speed: 24 steps per second is one turn per second.
- The speed is taken over the steps of the last 150 ms (`window`). It counts only once those steps span at least 100 ms (`minSpan`); until then, each step moves one row. So a spin has to last a moment before it speeds up, and a burst of steps that arrive together, such as from one fast touch sample, never does.
- Speed bands (`levels`), at 15° per step:

  | Speed | Rows per step |
  |---|---|
  | below about 1.7 turns per second (40 steps per second) | 1 |
  | from about 1.7 turns per second (40) | 2 |
  | from 2.5 turns per second (60) | 3 |

- The rows per step climb at most one band per step, so they grow 1, 2, 3 rather than jumping.
- A band is kept until the speed falls below 80% of the speed that reached it (`holdFactor`), so a speed near a band's edge doesn't flicker. Below that, it drops at once, so slowing down to stop on a row doesn't overshoot.
- After a pause longer than the window, the next step moves one row. Reversing direction starts over at one row, and so does the clock going backwards (the phone's clock can be corrected).
- `step` takes `enabled: false` for a list that is too short: the speed is still measured (`isFast`), but each step moves one row, so when the list qualifies the rows per step climb from 1 again.
- The list screen decides which lists accelerate and how far ahead to load, using `minRows`, `minListScreens` and `lookaheadSteps` from the same config; the policy itself doesn't use them. See [Menus](menus/navigation.md#wheel-input).
- Screen reader adjustments don't go through the policy: they use the wheel's `onAdjust`, and a list moves exactly one row for each.

All the numbers are in `WheelAccelerationConfig`. One turn per second (24 rows a second) is already about as fast as rows can be read, so acceleration starts well above it, at a speed reached only on a deliberate fast spin. The bands are small steps, at most three rows per step, so a fast spin stays readable and easy to stop on a row. `WheelAccelerationConfig.off` turns acceleration off.

Time comes from `package:clock`, so widget tests control it with `tester.pump`. `test/click_wheel/wheel_acceleration_test.dart` tests the policy. In widget tests, `turnWheel` (`test/support/`) makes all its moves at the same instant, so it never accelerates; `spinWheel` turns the wheel at a given speed.

## Haptics

`onStep` returns whether the step did something. The wheel ticks only when it returns `true`, so a step that can't move the selection (for example at the end of a list) is silent. There is exactly one tick per accepted step and none between steps. A step that moves several rows, on a fast spin, still plays one tick, as the hardware does: the ticks follow the wheel, not the rows.

## Touch areas

- The wheel is square, but only the circle inside it responds to touches. Touches in the corners pass through to whatever is behind it.
- The center button is a circle with a radius of `centerButtonFraction` (default 0.38) of the wheel's radius.
- The ring is split into four 90° quadrants for the buttons. A touch that starts in the ring and moves less than the touch slop (18 pt) is a tap on the quadrant it started in, and it never steps. Once it moves past the slop, it becomes a drag, and any steps owed since touch-down fire at once. So a drag starts stepping after 18 pt or the first step's angle, whichever comes later.
- A touch that starts on the center button is a center tap and never scrolls.
- **Holding the center button.** Held for `holdDuration` (`ClickWheel.defaultHoldDuration`, 600 ms) without moving past the touch slop, it calls `onCenterHold`. When that returns true, the wheel plays one tick and letting go does nothing more, so a hold is never also a press. When it returns false, or there is no `onCenterHold`, letting go calls `onCenter` as for a tap, however long the button was held. A finger that slides past the slop cancels both. MENU has a hold too. Previous, Next and Play/Pause are taps, whatever their length.
- **Holding MENU.** Held as long in the same way, it calls `onMenuHold`, or `onMenu` on letting go when that returns false. After a hold that did something, turning the same finger does nothing. In the app, it goes to the main menu (see [Navigation](menus/navigation.md#going-back)).
- Once a drag has started in the ring, it keeps scrolling if the finger slips outside the wheel.
- Only the first finger on the wheel drives steps and taps. Other fingers that land inside the circle are claimed too, so they never reach parents or scrollables, but they are ignored. Once the first finger lifts or is cancelled, the next finger to land takes over. A finger that was already down stays ignored.
- The wheel claims any touch that lands inside its circle in the gesture arena as soon as the finger lands. Parent tap detectors don't fire for wheel taps, and an enclosing scrollable doesn't scroll while the ring turns. If another recognizer wins the touch anyway, or the touch is cancelled, the wheel stops at once, with no more steps, ticks or taps from that touch.

## Look

`ClickWheel.child` sets what the wheel looks like. The app passes `WheelFace` (see [Device layout](device-layout.md)). Without a child, the wheel draws a plain debug ring, which takes its colors from the `RotorTheme`.

## Screen readers

The wheel's look is hidden from screen readers. Instead:

- The wheel is an adjustable control labeled Click wheel. A screen reader's increase calls `onStep(1)` and decrease calls `onStep(-1)`, so a list can be scrolled without a drag. Its value is `ClickWheel.semanticsValue`: the app sets it to the highlighted row, and the rows a step away as the increased and decreased values.
- Inside it, a button over each part of the ring is labeled Menu, Previous, Next, Play/Pause and Select (the center button). A screen reader tap on one calls the same callback as a real tap, and a screen reader long press on Select calls `onCenterHold`. When that returns false, such as on a row with no options, the long press calls `onCenter`, as letting go of a real hold does. A long press on Menu calls `onMenuHold` the same way, which Menu also offers as a named action, Main Menu (`menuHoldLabel`). None of these plays a tick.
- Screen reader actions play no haptic tick. These nodes don't take part in hit testing, so touches still reach the wheel.

## Size and position

The wheel's size and position on the screen come from `DeviceLayout`: 2/3 of the width inside the side margins, low on the screen above the bottom safe area. See [Device layout](device-layout.md).
