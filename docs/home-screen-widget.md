# Home screen widget

A little iPod for the iPhone's home screen: its screen shows the track, and its click wheel plays, pauses and skips. It's white on a light home screen and black on a dark one, and comes in two sizes. The small one has the wheel below the screen; the wide one has it beside the screen, with the album, the progress bar and the times too.

## What it shows

| Title bar | When | Buttons |
|---|---|---|
| Now Playing ▶ or ⏸ | Rotor is connected and knows what plays | Work |
| Last Played | Rotor no longer knows what plays | None: a tap opens Rotor |
| Rotor, with the main menu | There's no track, after logging out, or 8 hours after the last news | None: a tap opens Rotor |

- **It never guesses.** "Now Playing" needs a player state from the current connection. When the connection goes, the widget says "Last Played", with no play state or progress, even if the music may go on in Spotify.
- **A tap** on anything but a working button opens Now Playing, or the main menu when no track shows.
- **The cover** is whole, uncropped and in its own colors, also on a tinted home screen, and nothing is drawn over it, as Spotify asks. "Spotify" is in the title bar while a track shows; on the wide widget it opens the track in Spotify.
- **Long names** end in "…": the title after two lines, the artist and album after one.
- **Other playback speeds:** iOS runs a widget's timers in real time, so a podcast at another speed shows the bar without the times.
- **Tinted and clear home screens** draw everything from opacity alone, which would turn the body, screen and wheel into one blank shape. There, they are faint panes and lines (`WidgetPalette.accented`).

## The buttons

⏮ ⏯ ⏭ run without opening Rotor, through the same `Playback` as the wheel in the app, so they control whichever player Rotor uses. Each icon on the wheel is inside its own touch area; on the small widget, the areas reach out to the edges.

They need Rotor connected to the player. In the background it only stays connected while the [keepalive](now-playing.md#background-keepalive) runs, so with Settings → Background Updates off, or 5 minutes after a pause, the widget says "Last Played" and has no buttons.

If a button is pressed and Rotor can't do it, such as when iOS closed Rotor and starts it just for the button, nothing plays. The widget then changes to "Last Played", and the next tap opens Rotor. It doesn't connect by itself, since that may switch to the Spotify app. On a locked phone, iOS asks to unlock first.

## How fresh it stays

Rotor tells iOS to redraw the widget when something visible changes: a new track, a pause, a resume, a seek or a lost connection. The progress moves by itself in between.

- **iOS decides when.** It gives a widget that's looked at often about 40 to 70 redraws a day. Redraws don't count while the app is open, for a button's own result, or while the app has an active audio session. The keepalive has one, but Apple doesn't say whether silence that mixes with other audio counts. If it doesn't, changes may show late once the day's redraws are used up.
- **Without news**, the widget stops saying a track plays 10 seconds after it should have ended, or 15 minutes after Rotor last confirmed it (`confirmedLimit`). Rotor confirms a long track every 10 minutes (`confirmEvery`). So if Rotor crashes or iOS closes it, the widget can be wrong for up to that long. Closing Rotor by hand while it's running changes the widget at once, if iOS tells Rotor in time.

## Layers

```
HomeWidgetController       what to show and when, the buttons   lib/src/playback/home_widget.dart
        │  HomeWidget (interface)
MethodChannelHomeWidget    rotor/home_widget
        │
HomeWidgetBridge           saves the track, asks for a redraw   ios/Runner/HomeWidgetBridge.swift
        │  WidgetTrackStore: one keychain item                  ios/NowPlayingActivity/WidgetTrack.swift
PodProvider, HomeWidget    the timeline and the widget          ios/NowPlayingActivity/HomeWidget.swift
PodFace                    the drawing                          ios/NowPlayingActivity/PodFace.swift
```

- **The controller** follows `Playback.state` like the Live Activity's does. A new track waits up to a second for its cover (`coverWait`), so both take one redraw.
- **The intents** (`HomeWidgetIntents.swift`) are `LiveActivityIntent`s, which iOS runs in Rotor's process, not the widget's. They go to Dart as `command`.
- **`PodFace`** takes plain values and the buttons' intents, so something else in the extension can use it too.
- **The widget is in the `NowPlayingActivity` extension**, next to the Live Activity, so it needs no App ID of its own.

## Signing

The app and the extension share a keychain group, `com.andrewlauer.rotor.dev.nowplaying` or `com.andrewlauer.rotor.nowplaying` (`SHARED_KEYCHAIN_GROUP` in `Dev.xcconfig` and `Prod.xcconfig`). Unlike an App Group, it needs no registration with Apple: every profile allows the team's own keychain groups, so a free Personal Team signs it from the command line.

- **Only the track is shared:** its names, times, URI and a small cover. Never put a token or account details there.
- **The order in `Runner.entitlements` matters.** iOS saves a keychain item in the first group unless told otherwise, so the app's own group stays first. That's where the Spotify login is. The extension only has the shared group, so it can't read the login.

## Tests

- `test/playback/home_widget_test.dart` covers what the widget is told and when, the buttons, and the channel, with a fake widget and `FakePlayback` in fake time.
- `test/rotor_app_test.dart` covers a tap opening Now Playing.
- The Swift side is only checked by hand: the look in the simulator, and the rest on a phone.
- In the iOS 26.5 simulator, the widget gallery's Add Widget button crashes the home screen, also with Apple's own widgets. Hold the app's icon instead, and choose a widget size.
