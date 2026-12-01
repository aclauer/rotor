# Now Playing Live Activity

While Spotify plays through Rotor, Rotor shows its own Live Activity on the lock screen and in the Dynamic Island, drawn like the iPod's Now Playing screen. It sits next to Spotify's own media controls: iOS doesn't let one app replace another's, so both show.

## What it shows

- **Lock screen:** a gray gradient title bar with the play state, "Now Playing" and "Spotify"; the cover art, title, artist and album; ⏯ and ⏭ buttons (only while the keepalive runs, see below); and a progress bar with the elapsed and remaining times.
- **Dynamic Island:**
  - compact: the art on the left, the play state on the right
  - minimal: the art
  - expanded (long press): the art, the track, the buttons, the progress bar and "Spotify"
- Tapping the activity opens Rotor. Tapping "Spotify" opens the track in Spotify (its `spotify:` URI), or `https://open.spotify.com` without one. iOS hands links from a Live Activity to the app that owns it, so `NowPlayingActivityBridge` receives them as a scene delegate and opens the Spotify ones.

Spotify's Developer Policy asks for the cover art, the track's details and Spotify's name wherever playback is shown, and for a way back to Spotify.

While playing, the times and the bar run on their own from the start and end dates in the content (`Text(timerInterval:)` and `ProgressView(timerInterval:)`), so Rotor only updates the activity when something changes. While paused they stand still. A playing track is marked stale 10 seconds after it should have ended, in case no update came.

## Layers

```
NowPlayingActivityController   when to start, update, end; the keepalive   lib/src/playback/now_playing_activity.dart
        │  NowPlayingActivity, BackgroundKeepalive (interfaces)
MethodChannel…                 rotor/now_playing_activity, rotor/background_keepalive
        │
NowPlayingActivityBridge       Swift, ActivityKit                          ios/Runner/NowPlayingActivityBridge.swift
BackgroundKeepalive            Swift, AVAudioEngine                        ios/Runner/BackgroundKeepalive.swift
        │
NowPlayingActivity extension   the SwiftUI views                           ios/NowPlayingActivity/
```

- **`NowPlayingAttributes`** (`ios/NowPlayingActivity/NowPlayingAttributes.swift`) is the activity's content: title, artist, album, duration, the position at a date, paused, and the art. It's built into both the app and the extension.
- **The art** comes from the Spotify app through App Remote (`SpotifyRemoteBridge.fetchImage`) and arrives in a later update. If a fetch fails, the next update for the same image tries again. The extension can't use the network, so the art travels in the content as a JPEG thumbnail of at most 2,400 bytes (96 px or smaller). Rotor doesn't use an App Group file for it: with a free Personal Team, command-line builds can't register an App Group (see below).
- **The 4 KB limit.** ActivityKit refuses content over 4 KB. Before every request, the bridge measures the encoded content and, while it's over 3,800 bytes, shortens the title, artist and album to 120 characters, then drops the art, then shortens the text further. An update is never dropped for its size.
- **Order.** Each request to ActivityKit waits for the one before, so the latest content always wins. A stale activity still takes updates.
- **The buttons** are `LiveActivityIntent`s (`ios/NowPlayingActivity/NowPlayingIntents.swift`), which iOS runs in Rotor's process. They call `SpotifyRemoteBridge` directly, not Dart, and need a connection to Spotify: connecting may need a switch to the Spotify app, which a lock screen button can't make. Rotor only stays connected in the background while the keepalive runs, so the content's `controlsEnabled` hides the buttons whenever the keepalive isn't running (Background Updates off, or it failed to start). A tap on the activity then opens Rotor.

## When it shows

`NowPlayingActivityController` follows `Playback.state`:

| Event | Activity |
|---|---|
| Spotify plays, Rotor in the foreground, logged in | starts |
| Spotify plays, Rotor in the background | waits: iOS only starts activities from the foreground. It starts on Rotor's return |
| A new player state: a new track, a pause, a seek | updates |
| Paused for 5 minutes (`stopAfterPause`) | ends |
| Logout | ends |
| The user dismissed it | starts again at once if Rotor is in the foreground, otherwise the next time it is while Spotify plays |
| The keepalive starts or stops | updates, showing or hiding the buttons |
| The connection to Spotify drops | stays, with the last state |

Player states only come while Rotor is connected to Spotify, so the activity only follows playback that Rotor controls.

## Background keepalive

iOS suspends Rotor soon after it goes to the background, and a suspended Rotor hears no player states, so the activity would stop following track changes. To stay awake, Rotor plays silence:

- `UIBackgroundModes: audio`, with the audio session in the `.playback` category and `.mixWithOthers`, so it never interrupts or ducks Spotify.
- A looped one-second silent buffer on an `AVAudioEngine`. It only counts as running once the session and engine have started; if they don't, the next check tries again. It stops when an interruption (such as a phone call) begins and starts again when it ends, and restarts after route changes (headphones), engine configuration changes and media services resets.
- It runs while Spotify plays and for 5 minutes after a pause, and only while connected and logged in. The 5 minutes let the activity follow a resume from the lock screen.
- While it runs, `SpotifyRemoteBridge` stays connected in the background instead of disconnecting. When it stops in the background, the bridge disconnects.
- **Settings → Background Updates** turns it off (on by default). Without it, the activity keeps the last state it was given, its times run on until the track should have ended, and it has no buttons.

The trade-offs:

- **Battery:** an audio engine running silence costs some power, on top of Spotify's own playback. It isn't measured yet.
- **App Store:** guideline 2.5.4 only allows background audio for audio the user hears, so this would be rejected. Rotor is sideloaded, so it's acceptable here; it would need push updates instead in an App Store build.

## Signing

The Live Activity is a widget extension, `NowPlayingActivity`, with its own bundle ID per flavor: `com.andrewlauer.rotor.dev.liveactivity` and `com.andrewlauer.rotor.liveactivity` (`$(inherited).liveactivity` from `Dev.xcconfig` and `Prod.xcconfig`). That's one more App ID per flavor. A free Personal Team allows 10 new App IDs per 7 days.

- Live Activities need no entitlement, only `NSSupportsLiveActivities` in Rotor's `Info.plist`.
- A free Personal Team signs the extension with automatic signing from the command line.
- It can't use push notifications, so every update is local, from Rotor.
- App Groups didn't work from the command line with the free team: the App ID gets the capability, but the profile lists no group, and the build fails with "Provisioning profile … doesn't match the entitlements file's value for the com.apple.security.application-groups entitlement." Adding the group once in Xcode's Signing & Capabilities may register it, but Rotor doesn't need it.

The extension targets iOS 17 (for `LiveActivityIntent` buttons), like the app. In `Runner`'s build phases, "Embed Foundation Extensions" comes before "Thin Binary".

## Tests

- `test/playback/now_playing_activity_test.dart` covers when the activity starts, updates and ends, and when the keepalive runs, with a fake activity, a fake keepalive and `FakePlayback`, in fake time. It also covers the channel calls and a missing bridge.
- The Swift side is only checked by hand: in the simulator for the views (Spotify can't be installed there), and on a phone for the rest.
