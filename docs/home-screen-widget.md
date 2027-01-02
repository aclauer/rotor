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

⏮ ⏯ ⏭ run without opening Rotor, through the same `Playback` as the wheel in the app, so they control whichever player Rotor uses, and [similar songs](similar-songs.md) go on or stop as after a press there. Each icon on the wheel is inside its own touch area; on the small widget, the areas reach out to the edges.

The answer to a button waits until its result is saved, for up to 1.5 seconds (`resultWait`), since iOS redraws the widget as soon as it has the answer. Quick presses all wait for the last one's result. A cover that still loads comes with a later redraw.

They need Rotor connected to the player. In the background it only stays connected while the [keepalive](now-playing.md#background-keepalive) runs, so with Settings → Background Updates off, or 5 minutes after a pause, the widget says "Last Played" and has no buttons.

If a button is pressed and Rotor can't do it, such as when iOS closed Rotor and starts it just for the button, nothing plays. The widget then changes to "Last Played", and the next tap opens Rotor. It never connects for a button pressed in the background, not even when the connection turns out to be gone, since that may switch to the Spotify app (`SpotifyPlayback._press`). On a locked phone, iOS asks to unlock first.

## How fresh it stays

Rotor tells iOS to redraw the widget when something visible changes: a new track, a pause, a resume, a seek or a lost connection. The progress moves by itself in between.

- **iOS decides when.** It gives a widget that's looked at often about 40 to 70 redraws a day. Apple says redraws don't count while the app is open, for a button's own result, or while the app has an active audio session. The keepalive's session may not qualify, as it only plays silence that mixes with other audio, and Apple doesn't say. So don't count on free redraws in the background: once the day's are used up, changes may show late.
- **Without news**, the widget stops saying a track plays 10 seconds after it should have ended, or 15 minutes after Spotify last said what plays (`confirmedLimit`). During a long track, Rotor asks again every 10 minutes (`confirmEvery`), and only an answer counts: being connected isn't enough. It asks whichever player is in charge (`PlaybackSwitch.refresh`): the Spotify app, the speaker, or Rotor itself, whose own player says when it stops, so without news it plays on, unless it's offline. While a speaker plays, nothing keeps Rotor running in the background, so iOS has usually suspended it by then. A player that can't be asked, and says nothing by itself, becomes "Last Played". If Rotor crashes or iOS closes it, the widget can be wrong for up to those 15 minutes. Closing Rotor by hand while it's running changes the widget at once, if iOS tells Rotor in time.
- **While no widget is added**, Rotor saves nothing and loads no covers for it. A widget just added shows what plays at once if Rotor is awake, since the extension tells it so (`emptyNotification`), and otherwise the next time Rotor hears what plays. Rotor answers that at most once for each track and once a minute (`emptyInterval`), and only redraws a widget when it saved or removed a track, so the two can't keep each other going.

## How long the track is kept

One track at a time is saved, on this device only, and each new one replaces it. It's removed:

- when logging out
- when Spotify has nothing loaded
- 8 hours after the last news (`lastPlayedLimit`), the next time iOS lets the widget look, which can be later
- when the song changes after the widget was taken off the home screen. If Rotor isn't used after that, the track stays until it is.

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

- **The bridge** decodes and saves off the main thread, in order, and answers `show` once the track is saved. A failed save is logged by its keychain code only, without the track.
- **The controller** follows `Playback.state` like the Live Activity's does. A new track waits up to a second for its cover (`coverWait`), so both take one redraw.
- **The intents** (`HomeWidgetIntents.swift`) are `LiveActivityIntent`s, which iOS runs in Rotor's process, not the widget's. They go to Dart as `command`.
- **`PodFace`** takes plain values and the buttons' intents, so the [little player on the lock screen](now-playing.md#while-rotor-plays-itself) uses it too, with the same intents.
- **The widget is in the `NowPlayingActivity` extension**, next to the Live Activity, so it needs no App ID of its own.

## Signing

The app and the extension share a keychain group, `com.andrewlauer.rotor.dev.nowplaying` or `com.andrewlauer.rotor.nowplaying` (`SHARED_KEYCHAIN_GROUP` in `Dev.xcconfig` and `Prod.xcconfig`). Unlike an App Group, it needs no registration with Apple: every profile allows the team's own keychain groups, so a free Personal Team signs it from the command line.

- **Only the track is shared:** its names, times, URI and a small cover. Never put a token or account details there.
- **The order in `Runner.entitlements` matters.** iOS saves a keychain item in the first group unless told otherwise, so the app's own group stays first. That's where the Spotify login is. The extension only has the shared group, so it can't read the login.

## Tests

- `test/playback/home_widget_test.dart` covers what the widget is told and when, the buttons, and the channel, with a fake widget and `FakePlayback` in fake time.
- `test/rotor_app_test.dart` covers a tap opening Now Playing.
- `test/playback/spotify_playback_test.dart` covers a button in the background that finds the connection gone.
- The Swift side has no tests, as the Xcode project has no test target. It's checked by hand: the look in the simulator, and the rest on a phone. The rules for what is known when are in `PodProvider.entries`, which only uses Foundation.
- In the iOS 26.5 simulator, the widget gallery's Add Widget button crashes the home screen, also with Apple's own widgets. Hold the app's icon instead, and choose a widget size.
