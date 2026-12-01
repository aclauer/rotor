# Click wheel

The click wheel lives in `lib/src/click_wheel/`.

## Pieces

- `WheelStepper` (pure Dart) turns touch points, relative to the wheel's center, into signed steps. Clockwise is +1 and counter-clockwise is -1.
- `ClickWheel` is the widget. It reports steps through `onStep`, and taps through `onMenu` (top), `onNext` (right), `onPlayPause` (bottom), `onPrevious` (left) and `onCenter`.
- `Haptics` (`lib/src/haptics/`) plays the tick. `SystemHaptics` uses `HapticFeedback.selectionClick`. Tests use `FakeHaptics` from `test/support/`, which counts ticks. In the app, the wheel's `Haptics` is a `WheelFeedback`, which plays the tick and the click sound as the settings allow (see [Feedback and settings](feedback-and-settings.md)).

## Steps

- Each touch sample is converted to an angle. The change from the previous sample is wrapped into (-180°, 180°], so crossing the left side of the wheel is a small move, not a jump of 360°.
- Detents sit every `degreesPerStep` (default 15°, so 24 steps per turn), and the touch-down point is the middle of one.
- A step fires when the finger passes the halfway line to the next detent by more than `hysteresisDegrees` (default 3°). The first step fires after 10.5°, and later steps every 15°. Going back fires after twice the hysteresis past the line (about 6° just after a step), so reversing is quick, but a finger wobbling on a line doesn't tick repeatedly.
- A fast move between two samples can produce several steps at once. `onStep` is still called once per step.
- While the finger is closer to the center than half the center button's radius, its angle isn't reliable, so tracking pauses. It resumes, without producing steps for the jump, when the finger moves back out.

## Haptics

`onStep` returns whether the step did something. The wheel ticks only when it returns `true`, so a step that can't move the selection (for example at the end of a list) is silent. There is exactly one tick per accepted step and none between steps.

## Touch areas

- The wheel is square, but only the circle inside it responds to touches. Touches in the corners pass through to whatever is behind it.
- The center button is a circle with a radius of `centerButtonFraction` (default 0.38) of the wheel's radius.
- The ring is split into four 90° quadrants for the buttons. A touch that starts in the ring and moves less than the touch slop (18 pt) is a tap on the quadrant it started in, and it never steps. Once it moves past the slop, it becomes a drag, and any steps owed since touch-down fire at once. So a drag starts stepping after 18 pt or the first step's angle, whichever comes later.
- A touch that starts on the center button is a center tap and never scrolls.
- Once a drag has started in the ring, it keeps scrolling if the finger slips outside the wheel.
- Only the first finger on the wheel drives steps and taps. Other fingers that land inside the circle are claimed too, so they never reach parents or scrollables, but they are ignored. Once the first finger lifts or is cancelled, the next finger to land takes over. A finger that was already down stays ignored.
- The wheel claims any touch that lands inside its circle in the gesture arena as soon as the finger lands. Parent tap detectors don't fire for wheel taps, and an enclosing scrollable doesn't scroll while the ring turns. If another recognizer wins the touch anyway, or the touch is cancelled, the wheel stops at once, with no more steps, ticks or taps from that touch.

## Look

`ClickWheel.child` sets what the wheel looks like. The app passes `WheelFace` (see [Device layout](device-layout.md)). Without a child, the wheel draws a plain debug ring, which takes its colors from the `RotorTheme`.

## Screen readers

The wheel's look is hidden from screen readers. Instead:

- The wheel is an adjustable control labeled Click wheel. A screen reader's increase calls `onStep(1)` and decrease calls `onStep(-1)`, so a list can be scrolled without a drag. Its value is `ClickWheel.semanticsValue`: the app sets it to the highlighted row, and the rows a step away as the increased and decreased values.
- Inside it, a button over each part of the ring is labeled Menu, Previous, Next, Play/Pause and Select (the center button). A screen reader tap on one calls the same callback as a real tap.
- Screen reader actions play no haptic tick. These nodes don't take part in hit testing, so touches still reach the wheel.

## Size and position

The wheel's size and position on the screen come from `DeviceLayout`: 2/3 of the width inside the side margins, low on the screen above the bottom safe area. See [Device layout](device-layout.md).
