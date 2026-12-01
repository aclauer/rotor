# Playback

Rotor doesn't play audio itself. It controls the Spotify app on the phone through Spotify's App Remote SDK, and Spotify plays the music. This needs the Spotify app installed and a Premium account. It doesn't work in the iOS Simulator, where Spotify can't be installed: there, playing shows "Spotify isn't installed."

## Layers

```
Menus, wheel, Now Playing  SpotifyMenus, PlaybackButtons, PlaybackMessage, NowPlayingScreen
        │  Playback (interface, from PlaybackScope)
SpotifyPlayback            connecting, fallbacks, errors      lib/src/playback/spotify_playback.dart
        │  SpotifyRemote (interface, one call per SDK command)
MethodChannelSpotifyRemote platform channels                  lib/src/playback/spotify_remote.dart
        │  rotor/spotify_remote, rotor/spotify_remote/events
SpotifyRemoteBridge        Swift, passes calls to the SDK     ios/Runner/SpotifyRemoteBridge.swift
        │
SpotifyiOS (App Remote SDK) → the Spotify app
```

- **`Playback`** (`lib/src/playback/playback.dart`) is all the UI knows. `RotorApp(playback: …)` provides it in a `PlaybackScope`, and `main.dart` builds the real one. It has:
  - `state`: the connection (`disconnected`, `connecting`, `connected`) and the last `PlayerState`.
  - `playerStates`: every player state Spotify reports.
  - `errors`: each failed command's `PlaybackError`.
  - `play(PlayRequest)`, `togglePlayPause()`, `skipNext()`, `skipPrevious()` and `seek(position)`. They never throw: failures go to `errors`.
  - `fetchImage(imageRef)`: a cover as image bytes, or null. It never throws and reports no errors. See [Now Playing](now-playing.md#cover-art).
- **`PlayerState`:** the track URI and name, artist, album, image reference (`imageRef`, Spotify's image identifier), position, duration, paused, episode or not, the context URI and title, the playback speed, whether Spotify allows seeking (`canSeek`), and `reportedAt`, when Rotor received it, so the position can move on between states. An empty track URI means no track is loaded (`hasTrack`).
- **`PlayRequest`** is one of:
  - `track(uri, resumeAt:)`: one track or episode on its own.
  - Both `track` and `inContext` take `resumeAt`, an episode's resume point. See [Resuming an episode](#resuming-an-episode).
  - `inContext(contextUri, trackUri, index)`: a playlist, album or collection from the track at `index`.
  - `context(uri)`: a whole playlist.
  - `shuffle(contextUri, alternativeContextUri, fallbackTrackUri)`: a whole playlist or collection with shuffle on. See [Shuffle Songs](#shuffle-songs).
- **`SpotifyRemote`** is a thin wrapper over the SDK. All the logic lives in `SpotifyPlayback`, which is unit-tested on a fake remote. `MethodChannelSpotifyRemote` turns bridge errors into `SpotifyRemoteException`s. Where there's no bridge (Android, and tests), every call fails as `unavailable`, so no platform check is needed.

## Connecting

Every command connects first if it isn't connected:

1. If Spotify isn't installed, it fails with "Spotify isn't installed."
2. It connects with Rotor's own access token from the login (`SpotifyAuth.accessToken()`). The login asks for the `app-remote-control` scope, so the user doesn't sign in twice. This doesn't leave Rotor, but only works while the Spotify app is running.
3. If that fails (Spotify isn't running, the token is refused, Rotor isn't logged in, or no answer within 5 seconds, `connectTimeout`, as when Spotify is suspended), it switches to the Spotify app with `authorizeAndPlayURI`:
   - The bridge first ends any token connect still running, so it can't finish this one.
   - Spotify starts what was asked for (or what it last played, for ⏯ ⏮ ⏭). Rotor doesn't send a track or a whole playlist again after that, so it doesn't restart.
   - It returns to Rotor at the flavor's redirect URI (`SpotifyConfig.redirectUri`: `rotor-dev://callback` or `rotor://callback`) with a token of its own.
   - The bridge connects with that token.
   - If the user comes back to Rotor without Spotify returning, Rotor stops waiting 3 seconds later (`authorizationGrace`, started from the same lifecycle states as the reconnect below) with "Spotify didn't connect."
4. Once connected, it asks whether the account can choose what to play (Premium), and reads the player state.

While connecting, the bar at the bottom of the screen says "Connecting to Spotify…".

**Several presses while connecting.** A selection that hasn't started yet is replaced by a newer one, so only the newest plays, as long as nothing was queued after it. A button pressed between two selections keeps its place: select A, ⏭, select B runs as A, ⏭, B. If connecting fails, the commands that queued up behind it are dropped: one failure shows one message and doesn't switch to Spotify again. The next press tries again.

**The return to Rotor.** The bridge registers as a plugin scene delegate (`FlutterPluginRegistrar.addSceneDelegate`), so `FlutterSceneDelegate` passes it `scene(_:openURLContexts:)`. It only takes a URL while it waits for Spotify, and only one with the redirect's scheme and host; it leaves any other URL for other plugins. The login uses the system auth session, which never comes through here. `Info.plist` lists `spotify` under `LSApplicationQueriesSchemes`, which the SDK needs to tell whether Spotify is installed.

**Disconnects.** The bridge disconnects when Rotor goes to the background (`sceneDidEnterBackground`), as Spotify's SDK asks, unless it is waiting for Spotify's return. `SpotifyPlayback` marks itself `disconnected` at the same time, so it doesn't depend on when the bridge's event arrives. Spotify can also drop the connection itself. The state goes back to `disconnected` without a message, and the next command connects again. A command that finds the connection gone reconnects and retries once. If that fails too, it shows "Lost the connection to Spotify."

## Coming back to the foreground

When Rotor returns to the foreground, it reconnects quietly, so Now Playing and the buttons work straight away after unlocking the phone or switching back from another app.

- **The lifecycle** comes from Flutter's `AppLifecycleListener` on the Dart side (`SpotifyPlayback.appLifecycleStates()`, passed as `appLifecycle`), not from the bridge's scene callbacks, so all the logic stays in `SpotifyPlayback` and is unit-tested. The bridge is unchanged.
- **When.** Only after a resume that followed a real background (`hidden`, `paused` or `detached`), and only if Rotor was connected, or Spotify was playing, when it left the foreground. That is read at the first `inactive`, while the bridge is still connected. Control Center and notifications only make Rotor `inactive`; the connection stays, and nothing reconnects. A background that started while Rotor switched to Spotify doesn't count: Spotify's return (or refusal) decides.
- **Settling.** It waits `resumeSettle` (500 ms) after the resume, and going to the background again cancels it, so quick flips don't each connect. A short background still reconnects, since the bridge disconnects on every background.
- **Only the token connect.** If Spotify is installed and Rotor is logged in, it connects with Rotor's token, with the same 5 s `connectTimeout`. It never switches to the Spotify app.
- **Leaving again.** If Rotor went to the background again by the time the connection is made, and hasn't come back yet, it disconnects at once, as the bridge does in the background, and the next return reconnects. Control Center or notifications meanwhile don't count: the connection stays.
- **Quiet.** While nobody waits, the state stays `disconnected` until connected, so no "Connecting to Spotify…" bar, and a failure shows no error. The next command connects as usual, which may switch to Spotify.
- **A command meanwhile** waits for it, and shows "Connecting to Spotify…" from when it's pressed. If the quiet connect times out, Spotify is likely suspended: the next command switches to Spotify at once rather than trying the token and waiting a second 5 s. This holds only until Rotor leaves the foreground; after that, Spotify may be running again, so the token is tried first. The timed-out attempt isn't ended with a `disconnect`, whose late answer in the bridge could fail the next connect; switching to Spotify ends it, and a late success only leaves the bridge connected, so its next `connect` answers at once.
- **Other paths.** It's skipped while waiting for Spotify's return, while a connection is being made, while it's already reconnecting, and without a Client ID. It runs in the command queue, so a command pressed meanwhile finds the connection made. It doesn't count as a queued command: a selection still waiting can be replaced by a newer one as before, and its failure drops nothing queued behind it.
- Once connected, it reads the player state, like every connect, and the bridge subscribes to player states, so Now Playing shows the fresh state.

## Playing a selection

`SpotifyMenus` gives each song row an `onSelect` that plays it:

| Selected | Plays |
|---|---|
| A song in a playlist | the playlist from that song |
| A song in an album | the album from that song |
| A song in Liked Songs or Songs | Liked Songs from that song, in saved order, also from Songs (which is A–Z). Rotor tries `spotify:user:<id>:collection`, then `spotify:collection:tracks`, since it isn't documented which one App Remote takes; debug builds log a refused one |
| A podcast episode | the episode on its own (in a playlist, the playlist from it) |
| A song in Search, a Stats top tracks list or Recently Played | the song on its own: these lists have no context Rotor can play from that song |
| A playlist Spotify won't share the songs of | the whole playlist (`SpotifyMenus.unreadablePlaylist`) |

- **The index** is the track's `SpotifyTrack.position`: its place in the Web API list, counting the entries Rotor skips (local files, unplayable tracks). It should match Spotify's own index.
- **Without a position or a user ID** (no profile loaded), the song plays on its own.
- **Shuffle off first.** `inContext` turns shuffle off first (`setShuffle`), in the same command, so the selected song plays on in order even after Shuffle Songs left shuffle on. That matches the hardware: choosing a song plays in order; Shuffle Songs shuffles. If Spotify refuses to turn it off, the song plays anyway. A track on its own or a whole playlist leaves shuffle as it is.
- **Checking the start.** `inContext` uses `contentAPI.fetchContentItem(forURI:)` and `playerAPI.play(_:skipToTrackIndex:)`. Then Rotor watches the player states, from before the command, for the selected track, matched by URI or, for relinked tracks, by name.
  - If Spotify reports another track of the same context (not the one that played before), its index differs, and Rotor plays the selected track on its own right away.
  - If nothing decides within 3 seconds (`startCheckTimeout`), Rotor reads the player state once and decides from that.
  - If Spotify refuses the context, Rotor tries the alternative context, if any, then plays the selected track on its own.
  - A lost connection ends the check and leaves playback as it is.

## Resuming an episode

An episode row's `PlayRequest` carries `resumeAt`, the Web API's `resume_position_ms` (`SpotifyResumePoint.resumeAt`). It's null for an episode played to the end (`fully_played`) or never started, which play from where Spotify starts them, with no seek.

App Remote's `play(_:)` has no position, and Spotify doesn't document whether it resumes an episode played by URI. So after the play, `SpotifyPlayback` checks where Spotify started it, in the same queued command:

1. It counts only the player states sent after the play: one from before, such as the episode already loaded at its resume point (read while connecting) or the state after a song's shuffle off, says nothing about where the play started it. After a switch to Spotify that started the episode, Rotor doesn't play it again, so every state since the switch counts. States reach listeners a little after they're sent, so `SpotifyPlayback` counts the states it sends (`_statesSent`) to know which come after the play.
2. It takes the last of those states of the episode. If there's none yet, it waits for one up to `startCheckTimeout` (3 s), then reads the player state once. Another track, or a lost connection, leaves playback as it is.
3. If Spotify started more than `resumeTolerance` (10 s) before the resume point, it waits `episodeSettle` (1 s) or for the episode's next state, since Spotify may report the start at 0:00 just before it applies its own resume. If the latest state is still that far behind, it seeks there (`seekTo`). If Spotify resumed it itself, or is further along (the user listened on after the Web API's data), it never seeks. A track Spotify won't seek in (`canSeek`) isn't sought, and a lost connection while settling leaves it. If another track is playing by then, such as one started from the lock screen, Control Center or headphones, it doesn't seek: only the episode is ever sought.
4. A refused seek is only logged: the episode plays from where Spotify started it, with no error.

Now Playing opens once the command ends, so it opens on the resumed position.

## Shuffle Songs

Main → Shuffle Songs plays a `PlayRequest.shuffle` of Liked Songs (see [Menus](menus.md#shuffle-songs)). `SpotifyPlayback` runs it as one command:

1. It connects as for any selection. If it has to switch to Spotify, Spotify starts the collection then.
2. It turns shuffle on (`playerAPI.setShuffle(_:callback:)`, the bridge's `setShuffle`). If Spotify refuses, nothing plays and the error shows.
3. It plays the collection with `playerAPI.play(_:callback:)`, also after a switch, since that start came before shuffle was on. Shuffle goes first so Spotify starts at a random song; played first, the collection would start at the most recently liked song and only shuffle after it.
4. It checks that the collection starts, since `play(_:)` isn't documented to fail for a URI Spotify can't start: it watches the player states, from before the command, for one from that context or with another track than before. If none comes within 3 seconds (`startCheckTimeout`), it reads the player state once and decides from that. A lost connection ends the check and leaves playback as it is.
5. If Spotify refuses the collection (`contextFailed` or `requestFailed`) or doesn't start it, it tries `spotify:collection:tracks` the same way, then plays the fallback track, with shuffle still on. Debug builds log each one. If no collection starts and there's no fallback track, it shows "Spotify couldn't play that."

It's one request rather than a separate shuffle command, so it connects once, switches to Spotify at most once, replaces a selection still waiting like any other, and fails with one message. Shuffle stays on in Spotify afterwards, until a song in a playlist, album or Liked Songs is chosen, which turns it off (see [Playing a selection](#playing-a-selection)).

The start check and the context check of a song share `SpotifyPlayback._checkStart`.

## Wheel buttons

`PlaybackButtons` (`lib/src/playback/playback_buttons.dart`) is the one place the buttons are wired. `DeviceShell` uses it on every screen:

- **⏯** pauses, or resumes when paused or when nothing is known yet. If connecting switched to Spotify, Spotify is already playing, so nothing more happens.
- **⏮** is Spotify's previous: the previous track, or the start of this one after a few seconds.
- **⏭** skips to the next track.

On Now Playing, the wheel scrubs with `seek`; see [Now Playing](now-playing.md#the-wheel).

Commands run one at a time, in order. A command never fails: an unexpected error shows as "Spotify couldn't play that." and the next command still runs.

## Errors

`PlaybackMessage` (in `DeviceShell`, over the screen) shows each `PlaybackError`'s message in a bar along the bottom of the screen for 4 seconds, and "Connecting to Spotify…" while connecting. The bar looks like the title bar. A new error replaces the one shown, an error shows over the connecting message, and the wheel keeps working.

| Error | Message |
|---|---|
| `SpotifyNotInstalled` | Spotify isn't installed. |
| `PlaybackUnavailable` (no bridge, such as on Android) | Spotify isn't available on this device. |
| `PremiumRequired` | Playing needs Spotify Premium. |
| `ConnectionFailed` | Couldn't connect to Spotify. |
| `ConnectionCancelled` (declined in Spotify, or came back without approving) | Spotify didn't connect. |
| `ConnectionLost` | Lost the connection to Spotify. |
| `PlayRefused` (also any unexpected error) | Spotify couldn't play that. |
| `PlaybackNotSetUp` (no Client ID) | the login's "No Spotify Client ID…" message |

## The iOS SDK

The bridge uses Spotify's official iOS SDK, `SpotifyiOS`, as a Swift package from `https://github.com/spotify/ios-sdk`, pinned to exactly 5.0.1 in `Runner.xcodeproj`. `Package.resolved` is committed twice, in `ios/Runner.xcworkspace/xcshareddata/swiftpm/` (which Flutter builds through) and in `ios/Runner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/`. When the SDK version changes, update both. Xcode fetches it on the first build, so iOS builds need network access to GitHub once. Nothing from the SDK is committed.

Rotor doesn't use the `spotify_sdk` package from pub.dev. Its published iOS package ships an empty `SpotifyiOS.xcframework`, which is filled in only by a CocoaPods step, so it can't build with Swift Package Manager.

## Android

Android has no App Remote bridge. Without one, playing shows "Spotify isn't available on this device." The app still builds.

## Tests

- `test/playback/spotify_playback_test.dart` covers `SpotifyPlayback` on a `FakeSpotifyRemote`: connecting with the token, the switch to Spotify, the connect timeout, not installed, no bridge, no Client ID, declining, coming back without approving, Premium, the newest selection while connecting, dropping commands after a failed connection, dispose, an unexpected error, reconnecting and a disconnect during a command, the context checks and fallbacks (including the second Liked Songs URI), shuffling (the order, after a switch, the fallbacks, a context accepted but never started, a refused shuffle, Premium), shuffle off for a song in a context, the buttons, the order of commands, seeking, resuming an episode (from the start, resumed by Spotify or further along, no resume point, the player state read, another track, after a switch, in a playlist, a state from before the play, Spotify resuming just after reporting 0:00, another track starting while settling, no seeking, a refused seek, a lost connection while waiting or settling), the receipt time, the cover cache and the quiet reconnect after a background, in fake time (`fake_async`): no app switch, no error, the background alone marking it disconnected, a late disconnect event, `detached`, no Client ID, none while waiting for Spotify's return, after a refusal or while connecting, a timeout (and its end once Rotor leaves), leaving again while connecting, Control Center while connecting, settling and quick flips, Control Center, a command and a newer selection waiting for it, and dispose.
- `test/playback/spotify_remote_test.dart` covers the channel calls (including `setShuffle`), their arguments, the answers, the error codes and a missing bridge.
- `test/playback/playback_wiring_test.dart` covers ⏯ ⏮ ⏭ on any screen, the error bar and the connecting message. It has a golden image of the bar (`test/playback/goldens/`).
- `test/library/library_menus_test.dart` covers what each selection plays, with a `FakePlayback` (`test/support/fake_playback.dart`).
- The Swift bridge can only be tested on a phone with Spotify.
