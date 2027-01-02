# Web player

Rotor has a player that plays Spotify in the app itself, without the Spotify app. It runs Spotify's [Web Playback SDK](https://developer.spotify.com/documentation/web-playback-sdk) in a hidden `WKWebView`, which becomes a Spotify Connect device named "Rotor". [`RotorPlayback`](rotor-playback.md) uses it, and until its first `load` there is no web view, no request and no change to the audio session. [Playback](playback.md) goes through the Spotify app.

```
WebPlayer (interface)      load, commands, events                lib/src/playback/web_player.dart
        │  WebViewWebPlayer: tokens, collapsing states, errors
        │  rotor/web_player (method channel, both ways)
WebPlayerBridge            Swift, the web view and its limits    ios/Runner/WebPlayerBridge.swift
        │  callAsyncJavaScript, the `rotor` message handler
player.html                Spotify's SDK                         assets/web_player/player.html
```

It needs iOS, a Premium account and a login with the `streaming` scope, which logins made before Rotor asked for it lack. On Android there is no bridge: `load` answers false and nothing else happens.

## Using it

Make one `WebViewWebPlayer` for the app's life. It owns the channel and the one page behind it.

- **`load(accessToken)`** loads the page. `SpotifyAuth.accessToken` fits as the token callback. `WebPlayerReady` follows, and `deviceId` is then the ID for `PUT /me/player/play?device_id=`. The SDK can't choose music, only control it. Each load gets a new ID, so it's kept in memory only.
- **`unload()`** pauses, closes the connection and removes the page. The SDK doesn't say when the connection is closed, so the page stays half a second longer, and 1.5 seconds at most. A `load` doesn't wait for the page before it.
- **`pause`, `resume`, `seek`, `next`, `previous`** answer a `WebPlayerCommandResult`: `sent`, `nothingLoaded` (such as after another device took over), `notReady` (no page, one that hasn't been ready yet, or one iOS ended; the web view isn't called) or `failed`. The SDK doesn't say whether a sent command worked: a refusal arrives as a `playback` failure. They also work offline, on what is buffered. A page that doesn't answer within 3 seconds (`answerTimeout`) counts as `failed`, and doesn't hold up `unload` either. `previous` always goes to the track before, unlike the lock screen's button, which first restarts a track that has played for 3 seconds.
- **`isSoundInUse()`** tells whether there is a call or another app plays, for music that would start without a press. It answers true when that isn't known.
- **`isOffline()`** tells whether the phone has no network at all, from iOS's network monitor. A network without internet, or one that is slow, doesn't count, and it answers false when it isn't known.
- **`events`**:

| Event | Meaning |
|---|---|
| `WebPlayerReady(deviceId)` | It can play. Also after coming back online; the music isn't restarted. Spotify may not have reconnected by then, so a play sent to the device can still fail at first |
| `WebPlayerNotReady` | Offline. The buffer plays on, and `WebPlayerReady` follows once online. The SDK can give up reconnecting without an event: if Spotify still doesn't know the device after that, `load` again |
| `WebPlayerStateChanged(state)` | A new `WebPlayerState`, or null when nothing is loaded, such as after another device took over |
| `WebPlayerFailed(error, message)` | See below |
| `WebPlayerEnded` | iOS ended the page's process. The device is gone; `load` again, at once if needed |

| `WebPlayerError` | From |
|---|---|
| `login` | No login, or `authentication_error`, such as for a missing scope. Reported once until the player is ready again, though the SDK keeps trying |
| `account` | `account_error`: no Premium |
| `start` | `initialization_error`, the script or page not loading, a refused connection, or not ready after 25 seconds (`readyTimeout`) |
| `playback` | `playback_error` or `autoplay_failed` |

## When iOS ends the page

This is normal, such as after a few silent minutes in the background. iOS may only say so when the app returns to the foreground. The bridge treats the page as gone when WebKit reports it, or when the page doesn't answer a check, which runs on each return to the foreground and after any failed script call. It then removes the web view and sends one `WebPlayerEnded`. Every script the bridge runs returns a value WebKit can pass on, since WebKit may report one without as failed.

## States

The SDK sends bursts of states that differ only in the position. One is passed on only if anything else changed, or if the position is over a second (`positionTolerance`) from where playback should have got to since the last one passed on. While paused or loading, the position is expected to stand still.

The page reads `duration` and `loading`, which the SDK sends but its reference doesn't describe. `isShuffling` is the SDK's `shuffle`, or null if it isn't there. If `duration` is missing, the track's own length is used. `contextUri` is what the track plays from, and `originalUri` the track asked for when Spotify plays another version of it; `nextUri` and `previousUri` are the tracks around it. Each is null when Spotify names none. `canSeek`, `canSkipNext` and `canSkipPrevious` come from the SDK's `disallows`. A state that names no track is dropped, so it isn't mistaken for another device taking over. The reference doesn't say in which order the covers come, so the page takes the widest.

## Tokens

The SDK asks for a token when it connects and when it needs a new one, then waits for the answer.

- After the first token, each request forces a refresh. The SDK assumes every token lasts an hour, and refuses to be given the same one twice.
- If getting a token fails for a reason that can pass, such as no network, it is tried again after 1 second, then after twice as long each time, up to 30 seconds, until the page is gone.
- Without a login, the answer is an empty token, which ends that request. The SDK may ask a few more times, but one `login` failure is reported.

## Security

- The page comes from the app. Only it may load in the web view, plus the SDK's own frame from `sdk.scdn.co`.
- Messages are taken only from the page itself, not from frames inside it.
- Tokens go into the page as arguments of a call, never as part of a script.
- Nothing is logged, in the page, in Swift or in Dart.

## Audio and the lock screen

- The bridge sets the audio session's category to `.playback` but never activates the session: the web view has its own, and activating the app's interrupts it. The [background keepalive](now-playing.md#background-keepalive) does activate it, so it must not run while the player is loaded.
- The SDK's `enableMediaSession` gives iOS the track, the cover and the lock-screen buttons.
- **Times on the lock screen.** The SDK gives the Media Session its times in milliseconds, but the API takes seconds, so iOS would show a five-minute song as many hours long, and scrubbing there would send a position far past the end. The SDK does this in its own frame, on another origin, so `assets/web_player/media_session.js` runs in every frame before the frame's own scripts and corrects the call. The page tells the frame the track's length: times are converted only if they match it in milliseconds, and pass unchanged if they match it in seconds. For a new track they wait for its length, and move on meanwhile. After a second without one, no times show until it arrives, rather than ones that may be wrong.
- The web view stays in the app's window, 2 points wide and nearly transparent, since WebKit suspends a page outside one.

## Tests

`test/playback/web_player_test.dart` covers `WebViewWebPlayer` on a mock channel, in fake time: the commands and when none is sent, ready and not ready, collapsing states, tokens, failures, an ended page and loading after it, and late messages of an earlier page. `test/playback/fake_web_player.dart` is a `WebPlayer` for tests of what uses it. `test/playback/media_session_test.dart` runs `media_session.js` in Node over a made-up Media Session, and is skipped where there is no Node, except in CI. The page and the bridge run in the simulator, with a made-up SDK, in the end-to-end checks (`integration_test/web_player_page.dart`, run by `tool/e2e.sh`), which CI doesn't run. Only a phone plays Spotify's protected audio.

A hot restart, in debug builds only, leaves the old page running until the next `load`.
