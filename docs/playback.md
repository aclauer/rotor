# Playback

Rotor doesn't play audio itself. It controls the Spotify app on the phone through Spotify's App Remote SDK, and Spotify plays the music. This needs the Spotify app installed and a Premium account. It doesn't work in the iOS Simulator, where Spotify can't be installed: there, playing shows "Spotify isn't installed."

## Layers

```
Menus, wheel, Now Playing  SpotifyMenus, PlaybackButtons, PlaybackMessage, NowPlayingScreen
        │  Playback (interface, from PlaybackScope)
SpotifyPlayback            connecting, fallbacks, errors      lib/src/playback/spotify_playback.dart
        │  SpotifyWebPlayer (Web API player endpoints)        lib/src/playback/spotify_web_player.dart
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
- **`PlayerState`:** the track URI and name, artist, album, image reference (`imageRef`, Spotify's image identifier), position, duration, paused, episode or not, the context URI and title, the playback speed, whether Spotify allows seeking (`canSeek`), whether shuffle is on (`isShuffling`, from the SDK's `playbackOptions`, or null when unknown), and `reportedAt`, when Rotor received it, so the position can move on between states. An empty track URI means no track is loaded (`hasTrack`).
- **`PlayRequest`** is one of:
  - `track(uri, resumeAt:)`: one track or episode on its own.
  - Both `track` and `inContext` take `resumeAt`, an episode's resume point. See [Resuming an episode](#resuming-an-episode).
  - `inContext(contextUri, trackUri, index)`: a playlist, album or collection from the track at `index`.
  - `trackList(uris, index:)`: a list Spotify has no URI for, in order, from the track at `index`. See [Playing a list of tracks](#playing-a-list-of-tracks).
  - `context(uri)`: a whole playlist.
  - `shuffle(contextUri, alternativeContextUri, fallbackTrackUri)`: a whole playlist, album, artist or collection with shuffle on. See [Shuffle Songs](#shuffle-songs).
- **`SpotifyRemote`** is a thin wrapper over the SDK. All the logic lives in `SpotifyPlayback`, which is unit-tested on a fake remote. `MethodChannelSpotifyRemote` turns bridge errors into `SpotifyRemoteException`s. Where there's no bridge (Android, and tests), every call fails as `unavailable`, so no platform check is needed.

## Playing through the Web API first

A selection made while App Remote isn't connected first goes through the Web API player endpoints (`SpotifyWebPlayer`). Spotify reactivates an idle phone that is sent a play command directly, as long as the Spotify app's process is still alive, so this starts music without switching apps. It needs Premium and the `user-modify-playback-state` scope, which the login asks for.

1. **The saved device.** `PUT /me/player/play?device_id=<id>` with the phone's saved device ID. With no saved device and no saved name, such as on the first play after installing, the selection goes straight to the fallback without a request.
2. **A lookup.** If the saved ID gets a 404 (it goes stale when Spotify restarts), Rotor reads `GET /me/player/devices` once. It takes the one device of type `Smartphone` with the saved name, saves its new ID and plays on it. A phone with another name is never used, so another phone of the same account isn't picked. If the 404 was about the device, the saved ID is forgotten first and the name kept; with a saved name but no ID, the lookup comes first.
3. **The fallback.** If that fails too, or the answer is a 403 (no Premium) or a server error, the login is missing, or 2 seconds have passed (`SpotifyWebPlayer.timeout`), the selection connects as below, which may switch to Spotify. Whatever the Web API answered, only a failure of the fallback shows an error. Once the time is up or a newer selection replaced this one, the attempt sends no more requests, the retries included, so a late one can't replace what plays.

**Server errors.** Spotify answers 5xx for a phone that is asleep or briefly unreachable. `SpotifyWebApi` waits 300 ms and retries once (`serverErrorRetryDelay`, `maxServerErrorRetries`), for every GET, PUT and DELETE, library requests included. If the player endpoints still answer one, the attempt ends at once, with no lookup and no other way to start, and the saved device is kept.

What each selection sends:

| Request | Body of `PUT /me/player/play` |
|---|---|
| `track(uri)`, a song or episode | `{"uris": [uri]}` |
| `context(uri)` | `{"context_uri": uri}`, after shuffle off as for `inContext` |
| `inContext(...)` in an album or playlist | `{"context_uri": contextUri, "offset": {"uri": trackUri}}`, which starts at exactly that track. If refused, or if the track is in the loaded list more than once (`PlayInContext.trackRepeats`), `"offset": {"position": index}`, unless the index isn't certain (`isIndexCertain`): then the tracks around it play as a list (`queueUris`), or without one, the track on its own |
| `inContext(...)` in another context, such as a show | `{"context_uri": contextUri, "offset": {"position": index}}` |
| `trackList(uris, index:)` | `{"uris": uris, "offset": {"position": index}}`, after shuffle off as for `inContext`. While App Remote is connected, on the active device, without `device_id` |
| `inContext(...)` in a collection, such as Liked Songs | `{"uris": queueUris, "offset": {"position": queueIndex}}`: up to 50 liked songs around the track in saved order, with up to 10 before it, more near the end (`PlayInContext.queueUris`), since `context_uri` only takes albums, artists, playlists and shows. Without a queue, the track on its own |

- **Refusals.** A 400, or a 404 that isn't about the device, moves on: to the position offset, then `alternativeContextUri`, then the track on its own. Only a 404 for the track on its own, or one about the device, counts as a stale device and starts a lookup; the saved ID is forgotten only when the 404 is about the device. Whether a 404 is about the device comes from Spotify's `error.reason` (such as `NO_ACTIVE_DEVICE`), or from its message when the reason is missing or `UNKNOWN`.
- **Shuffling** (`shuffle(...)`) asks for shuffle on, then plays the context, or random tracks when Spotify refuses. See [Shuffle Songs](#shuffle-songs).
- **Any device.** `SpotifyWebPlayer.play(request, deviceId: …)` sends the same requests to a given device of any type. It never looks another one up, and leaves the saved phone alone. The app doesn't use it yet.
- **The index** is the track's place in the Web API list, which is what `offset.position` counts.
- **Shuffle.** For `inContext` and `trackList`, Rotor first sends `PUT /me/player/shuffle?state=false&device_id=<id>` and waits for it, so the selected track plays on in order. An idle device may refuse it; then the play goes on. Once the play has succeeded, shuffle off is asked once more on its own: its answer never turns the play into a fallback, it isn't bound by the 2 seconds, and it isn't sent after a newer selection or a login change.

**Newer selections.** The selection stays replaceable while the Web API tries it and while Rotor connects after it. If a newer one replaced it, the newer one plays next, the same way.

**After it plays**, Rotor connects App Remote with its own token, without a switch and without an error if it fails, so the player state, cover art and wheel buttons work as before. While App Remote is connected, selections go through it only, except a list of tracks, which only the Web API plays (see [Playing a list of tracks](#playing-a-list-of-tracks)).

**The saved device** (`PhoneDeviceCache`) is the device ID and name, in the settings store (`spotify_phone_device_id`, `spotify_phone_device_name`). It's learned only after a selection plays through App Remote: 2 seconds later (`SpotifyWebPlayer.rememberDelay`), Rotor reads `GET /me/player` and saves the device if it's an active `Smartphone` playing that selection. A lookup updates its ID. It's removed whenever the login changes, logout included, and a save that started before the change is skipped.

**The Web API client** for playback has its own limits: 1.5 seconds per request and no waiting after a 429, so a slow answer falls back quickly.

**Logs.** Each selection logs which way it played, in release builds too (`debugPrint`, which goes to the device log). The logs name no URIs or IDs:

- `Playback: played through the Web API on the saved device`
- `Playback: played through the Web API after a device lookup`
- `Playback: played through the Web API on the active device` (a list of tracks while connected)
- `Playback: played through the Web API on the given device`
- `Playback: played through App Remote`
- `Playback: shuffle: …`, for how Shuffle Songs went: the context plays or how it was refused, shuffle refused, or how many drawn tracks play
- `Playback: played after switching to Spotify`

**Limits.**
- The Web API adds about 300–800 ms before music starts, more when it falls back.
- Spotify doesn't guarantee the order of player commands. Rotor waits for each answer before the next request, but Spotify may still apply shuffle after the play.
- A request already sent when the time runs out may still reach Spotify, so the fallback can start the same selection a second time.
- The first selection after installing, or after a logout, always goes through the Spotify app, since the device is only learned from it.
- Two phones of one account with the same name can't be told apart.

## Connecting

Every command connects first if it isn't connected:

1. If Spotify isn't installed, it fails with "Spotify isn't installed."
2. It connects with Rotor's own access token from the login (`SpotifyAuth.accessToken()`). The login asks for the `app-remote-control` scope, so the user doesn't sign in twice. This doesn't leave Rotor, but only works while the Spotify app is running.
3. If that fails (Spotify isn't running, the token is refused, Rotor isn't logged in, or no answer within 5 seconds, `connectTimeout`, as when Spotify is suspended), it switches to the Spotify app with `authorizeAndPlayURI`:
   - The bridge first ends any token connect still running, so it can't finish this one.
   - Spotify starts what was asked for (or what it last played, for ⏯ ⏮ ⏭). Rotor doesn't send a track again after that, so it doesn't restart. A whole playlist it sends again, with shuffle off, unless Spotify already plays it with shuffle off: otherwise it may have started at a random song.
   - It returns to Rotor at the flavor's redirect URI (`SpotifyConfig.redirectUri`: `rotor-dev://callback` or `rotor://callback`) with a token of its own.
   - The bridge connects with that token.
   - If the user comes back to Rotor without Spotify returning, Rotor stops waiting 3 seconds later (`authorizationGrace`, started from the same lifecycle states as the reconnect below) with "Spotify didn't connect."
4. Once connected, it asks whether the account can choose what to play (Premium), and reads the player state.

While connecting, the bar at the bottom of the screen says "Connecting to Spotify…".

**Several presses while connecting.** A selection that hasn't started yet is replaced by a newer one, so only the newest plays, as long as nothing was queued after it. A button pressed between two selections keeps its place: select A, ⏭, select B runs as A, ⏭, B. If connecting fails, the commands that queued up behind it are dropped: one failure shows one message and doesn't switch to Spotify again. The next press tries again.

**The return to Rotor.** The bridge registers as a plugin scene delegate (`FlutterPluginRegistrar.addSceneDelegate`), so `FlutterSceneDelegate` passes it `scene(_:openURLContexts:)`. It only takes a URL while it waits for Spotify, and only one with the redirect's scheme and host; it leaves any other URL for other plugins. The login uses the system auth session, which never comes through here. `Info.plist` lists `spotify` under `LSApplicationQueriesSchemes`, which the SDK needs to tell whether Spotify is installed.

**Disconnects.** The bridge disconnects when Rotor goes to the background (`sceneDidEnterBackground`), as Spotify's SDK asks, unless it is waiting for Spotify's return or the background keepalive runs ([Now Playing](now-playing.md#background-keepalive)). In that case it disconnects when the keepalive stops in the background. `SpotifyPlayback` marks itself `disconnected` as Rotor goes to the background, so it doesn't depend on when the bridge's event arrives, unless `staysConnectedInBackground` says the keepalive runs. Spotify can also drop the connection itself. The state goes back to `disconnected` without a message, and the next command connects again. A command that finds the connection gone reconnects and retries once. If that fails too, it shows "Lost the connection to Spotify."

## Showing what plays already

If music already plays in the Spotify app when Rotor opens, Now Playing and the play indicator show it without a press (`SpotifyPlayback.showWhatPlays`, called from `main.dart` after the first frame). The same happens once on each return to Rotor that doesn't [reconnect](#coming-back-to-the-foreground), such as after starting a song in Spotify.

- **It asks first.** One `GET /me/player` says whether something plays on the [saved phone](#playing-through-the-web-api-first). Without a saved phone, Rotor can't tell this phone from another, so it asks nothing.
- **Then it connects** with its own token: never through a switch to Spotify, never starting anything, and without an error. With nothing playing, no login or no answer within 2 seconds, nothing happens.
- **A press waits 1.5 seconds at most.** No command waits for the question, and one that comes meanwhile connects itself. Only the connection is in the command queue, with its own short limit (`showTimeout`). Running out of it doesn't make the next command switch to Spotify. The device log says how long each quiet connection took (`Playback: connected quietly in … ms`), also when it came after the limit.
- **It only shows.** The Live Activity and the background keepalive wait for the next command from Rotor, also when Rotor was used earlier: this music was started elsewhere. A plain reconnect changes nothing about them.
- **Not covered:** a phone that casts to a speaker. Spotify then names the speaker as the device.

## Coming back to the foreground

When Rotor returns to the foreground, it reconnects quietly, so the buttons work straight away after unlocking the phone or switching back from another app.

- **The lifecycle** comes from Flutter's `AppLifecycleListener` on the Dart side (`SpotifyPlayback.appLifecycleStates()`, passed as `appLifecycle`), not from the bridge's scene callbacks, so all the logic stays in `SpotifyPlayback` and is unit-tested. The bridge is unchanged.
- **When.** Only after a resume that followed a real background (`hidden`, `paused` or `detached`), and only if Rotor was connected, or Spotify was playing, when it left the foreground. That is read at the first `inactive`, while the bridge is still connected. Control Center and notifications only make Rotor `inactive`; the connection stays, and nothing reconnects. A background that started while Rotor switched to Spotify doesn't count: Spotify's return (or refusal) decides.
- **Settling.** It waits `resumeSettle` (500 ms) after the resume, and going to the background again cancels it, so quick flips don't each connect. A short background still reconnects, since the bridge disconnects on every background without the keepalive. With it, the connection stays and nothing reconnects.
- **Only the token connect.** If Spotify is installed and Rotor is logged in, it connects with Rotor's token, with the same 5 s `connectTimeout`. It never switches to the Spotify app.
- **Leaving again.** If Rotor went to the background again by the time the connection is made, and hasn't come back yet, it disconnects at once, as the bridge does in the background, and the next return reconnects. Control Center or notifications meanwhile don't count: the connection stays.
- **Quiet.** While nobody waits, the state stays `disconnected` until connected, so no "Connecting to Spotify…" bar, and a failure shows no error. The next command connects as usual, which may switch to Spotify.
- **A command meanwhile** waits for it, and shows "Connecting to Spotify…" from when it's pressed. If the quiet connect times out, Spotify is likely suspended: the next command switches to Spotify at once rather than trying the token and waiting a second 5 s. This holds only until Rotor leaves the foreground; after that, Spotify may be running again, so the token is tried first. The timed-out attempt isn't ended with a `disconnect`, whose late answer in the bridge could fail the next connect; switching to Spotify ends it, and a late success only leaves the bridge connected, so its next `connect` answers at once.
- **Other paths.** It's skipped while waiting for Spotify's return, while a connection is being made, while it's already reconnecting, and without a Client ID. It runs in the command queue, so a command pressed meanwhile finds the connection made. It doesn't count as a queued command: a selection still waiting can be replaced by a newer one as before, and its failure drops nothing queued behind it.
- Once connected, it reads the player state, like every connect, and the bridge subscribes to player states, so Rotor shows the fresh state.

## Playing a selection

`SpotifyMenus` gives each song row an `onSelect` that plays it:

| Selected | Plays |
|---|---|
| A song in a playlist | the playlist from that song |
| A song in an album | the album from that song |
| Music → [Album of the Day](menus/library.md#album-of-the-day) | the album from its first song, as selecting that song in the album does |
| A song in Liked Songs, Songs, or the Recently Added and Liked This Year [smart playlists](menus/library.md#smart-playlists) | Liked Songs from that song, in saved order, also from Songs (which is A–Z). Rotor tries `spotify:user:<id>:collection`, then `spotify:collection:tracks`, since it isn't documented which one App Remote takes; debug builds log a refused one |
| A podcast episode | the episode on its own (in a playlist, the playlist from it) |
| A song in Search | its album from that song. See [Playing a song from Search](#playing-a-song-from-search) |
| A song in a Stats top tracks list, Recently Played, a History session, or the Top 25 and Recently Played smart playlists | the list in order from that song, as a list of tracks: these lists have no context Rotor can play. See [Playing a list of tracks](#playing-a-list-of-tracks) |
| A playlist Spotify won't share the songs of | the whole playlist (`SpotifyMenus.unreadablePlaylist`) |

- **The index** is the track's `SpotifyTrack.position`: its place in the Web API list, counting the entries Rotor skips (local files, unplayable tracks). It should match Spotify's own index.
- **Without a position or a user ID** (no profile loaded), the song plays on its own.
- **Shuffle off first.** `inContext` and `context` turn shuffle off first (`setShuffle`), in the same command, so the selected song or the whole playlist plays in order even after a shuffle left it on. That matches the hardware: choosing a song plays in order; Shuffle Songs shuffles. If Spotify refuses to turn it off, the song plays anyway. A track on its own leaves shuffle as it is.
- **Checking the start.** `inContext` uses `contentAPI.fetchContentItem(forURI:)` and `playerAPI.play(_:skipToTrackIndex:)`. Then Rotor watches the player states, from before the command, for the selected track, matched by URI or, for relinked tracks, by name.
  - If Spotify reports another track of the same context (not the one that played before), its index differs, and Rotor plays the selected track on its own right away.
  - If nothing decides within 3 seconds (`startCheckTimeout`), Rotor reads the player state once and decides from that.
  - If Spotify refuses the context, Rotor tries the alternative context, if any, then plays the selected track on its own.
  - A lost connection ends the check and leaves playback as it is.

## Playing a list of tracks

Some lists have no Spotify URI to play them by: the Stats top tracks and Recently Played, History sessions, and the Top 25 and Recently Played smart playlists. A song there plays the list in order from it, as a `PlayRequest.trackList` (`PlayTrackList`). `SpotifyMenus.playInList` makes it from the list as shown when the song is selected:

- **The window.** Up to 50 songs around the selected one (`SpotifyMenus.maxQueue`), with up to 10 before it, more near the end, the same window as Liked Songs' queue. Only Spotify track URIs are listed besides the selected song. A list with the same song twice, such as Stats → Recently Played, keeps both.
- **The selected row.** The song is found in the list by the row selected, so a song listed twice starts at the one chosen. Failing that, such as for a list loaded again since, it's the first with the same URI and position (`SpotifyMenus._indexOf`).
- **On its own.** An episode, a local file, or a song no longer in the list plays as `PlayRequest.track`, as before.
- **While not connected, the Web API plays it** on the saved phone, with `{"uris": window, "offset": {"position": index}}` after shuffle off, the same way as any selection ([Playing through the Web API first](#playing-through-the-web-api-first)).
- **While App Remote is connected, the Web API plays it too**, since App Remote can't start a list of tracks, but on Spotify's **active device**: the play and shuffle requests have no `device_id`, so a list plays wherever Spotify plays now, such as a speaker the phone casts to, as every other selection does through App Remote. There's no saved phone and no lookup. The attempt has a shorter limit, `SpotifyWebPlayer.activeDeviceTimeout` (1 second), since App Remote is there to fall back on. A refused shuffle is asked again before the selection ends, not after, so a command after it, such as Shuffle Songs, can't be undone by a late `shuffle=false`. App Remote stays connected and goes on reporting the player state.
- **A newer selection** during the attempt stops it, and the newer one plays the usual way: a list through the Web API, anything else through App Remote. The shuffle retry isn't sent after a newer selection.
- **The fallback.** If the Web API doesn't play it (no saved phone, no active device, a refusal, the time limit), App Remote plays the selected song on its own, leaving shuffle as it is, as for `PlayRequest.track`. Spotify then goes on with what it picks next, not with the list. App Remote has a queue call, but Rotor doesn't use it here: songs queued in Spotify stay ahead of whatever plays next, even after another selection, and App Remote can't remove them.

## Playing a song from Search

[Similar songs](similar-songs.md) follow a song from Search. Until they're found, or without them, this does:

Search results share words, not a style, so they never follow a song chosen among them. `SpotifyMenus.playInAlbum` plays the song's album from that song instead, as `PlayRequest.inContext`, with the place from Spotify's `track_number`. An album is the one context Spotify documents that starts at a chosen song, and both the Web API and App Remote can play it, so it also works before the phone's device is known.

- **Always the chosen song.** The Web API starts the album at the song's URI. If Spotify refuses that, the song plays on its own, never whatever is at the position its number suggests (`PlayInContext.isIndexCertain` is false).
- **App Remote** can only start an album at a position. For a song on the first disc, that is likely its number less one, and Rotor [checks the start](#playing-a-selection) as for any context. Spotify numbers the songs of each disc from 1, so on a later disc the place isn't known (`index` is null). Such a song goes through the Web API also while connected, as a list of tracks does, and App Remote plays it on its own if that fails. A song of [Up Next](up-next.md#playing-a-song) never has a place, since a playlist may have changed since it was loaded.
- **Without an album,** the song plays as `PlayRequest.track`.
- **After the album.** Spotify decides what follows the album's last song, as for any album. Its documentation promises nothing for a player that is started from outside.

## Resuming an episode

An episode row's `PlayRequest` carries `resumeAt`, the Web API's `resume_position_ms` (`SpotifyResumePoint.resumeAt`). It's null for an episode played to the end (`fully_played`) or never started, which play from where Spotify starts them, with no seek.

Through the Web API, the play itself starts there: each body for a request with `resumeAt` adds `"position_ms"`, and no seek follows.

App Remote's `play(_:)` has no position, and Spotify doesn't document whether it resumes an episode played by URI. So after the play, `SpotifyPlayback` checks where Spotify started it, in the same queued command:

1. It counts only the player states sent after the play: one from before, such as the episode already loaded at its resume point (read while connecting) or the state after a song's shuffle off, says nothing about where the play started it. After a switch to Spotify that started the episode, Rotor doesn't play it again, so every state since the switch counts. States reach listeners a little after they're sent, so `SpotifyPlayback` counts the states it sends (`_statesSent`) to know which come after the play.
2. It takes the last of those states of the episode. If there's none yet, it waits for one up to `startCheckTimeout` (3 s), then reads the player state once. Another track, or a lost connection, leaves playback as it is.
3. If Spotify started more than `resumeTolerance` (10 s) before the resume point, it waits `episodeSettle` (1 s) or for the episode's next state, since Spotify may report the start at 0:00 just before it applies its own resume. If the latest state is still that far behind, it seeks there (`seekTo`). If Spotify resumed it itself, or is further along (the user listened on after the Web API's data), it never seeks. A track Spotify won't seek in (`canSeek`) isn't sought, and a lost connection while settling leaves it. If another track is playing by then, such as one started from the lock screen, Control Center or headphones, it doesn't seek: only the episode is ever sought.
4. A refused seek is only logged: the episode plays from where Spotify started it, with no error.

Now Playing opens once the command ends, so it opens on the resumed position.

## Playing on another device

`ConnectPlayback` (`lib/src/playback/connect_playback.dart`) is a `Playback` for another Spotify Connect device, such as a speaker, through the Web API only. It never opens the Spotify app. It's used only with the [Play in Rotor](play-in-rotor.md) setting on.

- **Following.** `read()` asks once what plays where. `start` follows it, from that answer or from a new read, and `stop` ends it: no more requests, and late answers are dropped. `device` is the device the music plays on, which may change. The caller decides which devices to follow.
- **Reading the player.** It reads `GET /me/player` every 5 seconds, sooner when the track is about to end, and every 15 seconds while paused. It reads only while the app is in the foreground, and at once when it comes back. After a failure it waits twice as long each time, up to a minute, and after a rate limit at least as long as Spotify asked. `playerStates` gets only what's new: another track, a pause, or a position more than a second off.
- **Commands** run one at a time on the active device, and it reads the player a second after each. If Spotify still says what was before the command, it reads again, up to 3 more times, before it believes that. A pause, a resume and a seek show at once. ⏮ starts the track again from 3 seconds on. A selection plays on the followed device, through a function it's given; a newer one replaces those before it.
- **Failures.** A selection that doesn't play shows "Spotify couldn't play that.", and a refused button "The device didn't accept that." Others say that Premium is needed, that the device isn't available any more, or "Couldn't connect to Spotify." It goes on following.

## Shuffle Songs

Main → Shuffle Songs plays a `PlayRequest.shuffle` of Liked Songs (see [Menus](menus/library.md#shuffle-songs)). `SpotifyPlayback` runs it as one command.

**While App Remote isn't connected**, the Web API tries it first on the saved phone, as for any selection, within the same 2 seconds:

1. It sends `PUT /me/player/shuffle?state=true&device_id=<id>` and waits for the answer. Played first, the collection would start at the most recently liked song. Spotify doesn't guarantee the order of player commands, so an answer doesn't prove that shuffle applies before the play.
2. It plays the collection, `{"context_uri": "spotify:user:<id>:collection"}`. Spotify documents `context_uri` only for albums, artists and playlists, so it may refuse this.
3. If Spotify refuses the collection (a 400, a 403 or a 404) or shuffle (a refusal or a server error, as an idle phone may answer), Rotor draws random songs itself (`PlayShuffled.queue`, `RandomLikedSongs`) and plays them as `{"uris": [...]}` with shuffle off, so the order is random whatever Spotify does. After refusing the collection, Spotify is asked for shuffle off while the songs load; after refusing shuffle, once the songs play.
4. With no saved phone, no answer in time, or any other failure, it goes on through App Remote as below. A 403 about Premium or a missing scope ends the attempt at once.

**Drawing the songs.** `RandomLikedSongs` picks 4 random pages of 50 across all of Liked Songs, mixes them and keeps 50. The number of pages comes from the first page, usually loaded already. Pages already loaded aren't asked for again and the rest load at the same time, so a draw is at most 5 requests, 4 of them in parallel. A page that fails is left out. After 700 ms (`RandomLikedSongs.pageWait`), Rotor goes on with the pages that are in, or waits for the first one. The requests use the Web API client for playback, so they don't go on long after the attempt has ended.

**A play without an answer.** Spotify may have taken it, and App Remote would then start a second, different song. So if a play was sent and not answered, Rotor reads `GET /me/player` once, for up to 500 ms (`SpotifyWebPlayer.checkTimeout`). If the phone just started the shuffle, that counts as played. A play that starts after this check still leads to two songs, one after the other.

**Shuffle isn't left on when nothing shuffled plays.** An attempt that may have turned shuffle on but played nothing leaves it to `SpotifyPlayback`. If App Remote or a newer Shuffle Songs then shuffles, it stays on, with no request in between. If App Remote fails too, or a newer selection that isn't a shuffle replaced this one, Rotor turns it off, waiting up to a second (`undoShuffle`, `undoTimeout`). Rotor doesn't know whether shuffle was already on before, so it ends up off then too.

**The added wait.** Before App Remote starts, the attempt takes at most 2 seconds, plus the 500 ms check when a play wasn't answered. Without a saved phone it takes no time.

**Through App Remote:**

1. It connects as for any selection. If it has to switch to Spotify, Spotify starts the collection then.
2. It turns shuffle on (`playerAPI.setShuffle(_:callback:)`, the bridge's `setShuffle`). If Spotify refuses, nothing plays and the error shows.
3. It plays the collection with `playerAPI.play(_:callback:)`, also after a switch, since that start came before shuffle was on. Shuffle goes first so Spotify starts at a random song; played first, the collection would start at the most recently liked song and only shuffle after it.
4. It checks that the collection starts, since `play(_:)` isn't documented to fail for a URI Spotify can't start: it watches the player states, from before the command. Another track, that context when another one played before, a track that started over (`restartTolerance`, 2 seconds behind where it would be), or a paused player that plays now counts as started at once. If none of that comes within 3 seconds (`startCheckTimeout`), it reads the player state once. Spotify may shuffle what already plays and let the song play on, so that context playing counts as started too, unless Spotify reports shuffle off. Another context, or a player still paused, doesn't. A lost connection ends the check and leaves playback as it is.
5. If Spotify refuses the collection (`contextFailed` or `requestFailed`) or doesn't start it, it tries `spotify:collection:tracks` the same way, then plays the fallback track, with shuffle still on. Debug builds log each one. If no collection starts and there's no fallback track, it shows "Spotify couldn't play that."

It's one request rather than a separate shuffle command, so it connects once, switches to Spotify at most once, replaces a selection still waiting like any other, and fails with one message. Shuffle stays on in Spotify afterwards, until a song in a playlist, album or Liked Songs is chosen, which turns it off (see [Playing a selection](#playing-a-selection)).

The start check and the context check of a song share `SpotifyPlayback._checkStart`.

**An artist, a playlist or an album** shuffles the same way (see [Menus](menus/library.md#shuffling-an-artist-a-playlist-or-an-album)): a `PlayRequest.shuffle` of its URI, with no second URI and no fallback track. Rotor needs none of its songs for that, so it also works for a playlist whose songs Spotify won't share.

## Wheel buttons

`PlaybackButtons` (`lib/src/playback/playback_buttons.dart`) is the one place the buttons are wired. `DeviceShell` uses it on every screen:

- **⏯** pauses, or resumes when paused or when nothing is known yet. If connecting switched to Spotify, Spotify is already playing, so nothing more happens.
- **⏮** is Spotify's previous: the previous track, or the start of this one after a few seconds.
- **⏭** skips to the next track.

On Now Playing, the wheel scrubs with `seek`; see [Now Playing](now-playing.md#the-wheel). There, for an episode, ⏮ and ⏭ skip 15 s back and 30 s forward with `seek` instead; see [Now Playing](now-playing.md#skipping-in-an-episode).

Commands run one at a time, in order. A command never fails: an unexpected error shows as "Spotify couldn't play that." and the next command still runs.

## Podcast speed

Episodes play at the speed chosen in Settings → Podcasts → Speed ([Feedback and settings](feedback-and-settings.md#podcast-speed)). The default choice, Spotify's Setting, leaves the speed to Spotify: Rotor sends nothing. Songs aren't affected: the SDK's podcast speed applies to podcasts only.

- **Where it's set.** `main` sets `SpotifyPlayback.podcastSpeed` from `RotorSettings.podcastSpeed` at launch and whenever the settings change. The Spotify choice is null, as is the default in `SpotifyPlayback`: nothing is sent, so Spotify's own speed, including one chosen in the Spotify app, stays. Choosing Spotify after a speed stops sending, without restoring anything: the episode keeps the last speed sent until it's changed in Spotify.
- **When it's sent.** Only while App Remote is connected, outside the command queue, so it never connects or switches to Spotify itself:
  - once a connection is made (`_connected`, also after the quiet reconnect and after a selection that played through the Web API), whether or not an episode is playing
  - when a player state reports a new episode (`PlayerState.isEpisode` with another track URI than the one it was last sent for)
  - when the setting changes while connected.

  It isn't sent again for the same episode on the same connection, so a pause or a seek sends nothing. A dropped connection resets this, and the next connection sends it again. A playback that started through the Web API while App Remote wasn't connected gets it once App Remote connects.
- **The bridge** (`setPodcastPlaybackSpeed`, with `speed` as a number) asks `playerAPI.getAvailablePodcastPlaybackSpeeds`, since the SDK only takes the speed objects it lists, and sets the closest one with `playerAPI.setPodcastPlaybackSpeed(_:callback:)`. With no speeds offered it fails as `requestFailed`.
- **Failures are quiet.** A refused or unavailable call (no bridge, not connected, no Premium) shows no error and is only logged. The episode's next player state tries once more (`_speedRetriedFor`); after that it isn't retried for that episode, and the episode plays at the speed Spotify has.
- A numeric speed replaces one chosen in the Spotify app itself.

## Live Activity

Rotor shows its own Live Activity on the lock screen and in the Dynamic Island while Spotify plays, and keeps running in the background to update it. Its buttons call the bridge directly (`activityTogglePlayPause`, `activitySkipNext`) and its art comes from `fetchImage`. See [Now Playing](now-playing.md#live-activity).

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
| `LoginNeeded` (only from [`RotorPlayback`](rotor-playback.md)) | Log in to Spotify again in Settings. |
| `PlaybackNotSetUp` (no Client ID) | the login's "No Spotify Client ID…" message |

## The iOS SDK

The bridge uses Spotify's official iOS SDK, `SpotifyiOS`, as a Swift package from `https://github.com/spotify/ios-sdk`, pinned to exactly 5.0.1 in `Runner.xcodeproj`. `Package.resolved` is committed twice, in `ios/Runner.xcworkspace/xcshareddata/swiftpm/` (which Flutter builds through) and in `ios/Runner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/`. When the SDK version changes, update both. Xcode fetches it on the first build, so iOS builds need network access to GitHub once. Nothing from the SDK is committed.

Rotor doesn't use the `spotify_sdk` package from pub.dev. Its published iOS package ships an empty `SpotifyiOS.xcframework`, which is filled in only by a CocoaPods step, so it can't build with Swift Package Manager.

## Android

Android has no App Remote bridge. Without one, playing shows "Spotify isn't available on this device." The app still builds.

## Tests

- `test/playback/spotify_playback_test.dart` covers `SpotifyPlayback` on a `FakeSpotifyRemote`: connecting with the token, the switch to Spotify, the connect timeout, not installed, no bridge, no Client ID, declining, coming back without approving, Premium, the newest selection while connecting, dropping commands after a failed connection, dispose, an unexpected error, reconnecting and a disconnect during a command, the context checks and fallbacks (including the second Liked Songs URI), shuffling (the order, after a switch, the fallbacks, a context accepted but never started, a refused shuffle, Premium), shuffle off for a song in a context, the buttons, the order of commands, seeking, the podcast speed (none by default, switching to a speed and back to Spotify's, sent once connected and never connecting, once per new episode, at once on a change, again after a dropped connection, a refusal retried once per episode and shown as no error, no bridge), resuming an episode (from the start, resumed by Spotify or further along, no resume point, the player state read, another track, after a switch, in a playlist, a state from before the play, Spotify resuming just after reporting 0:00, another track starting while settling, no seeking, a refused seek, a lost connection while waiting or settling), the receipt time, the cover cache and the quiet reconnect after a background, in fake time (`fake_async`): no app switch, no error, the background alone marking it disconnected, a late disconnect event, `detached`, no Client ID, none while waiting for Spotify's return, after a refusal or while connecting, a timeout (and its end once Rotor leaves), leaving again while connecting, Control Center while connecting, settling and quick flips, Control Center, a command and a newer selection waiting for it, and dispose.
- `test/playback/spotify_web_player_test.dart` covers the Web API path on a fake HTTP client: the saved device, shuffle off before playing and a refused shuffle, shuffling (the order, refused contexts, a refused shuffle or a server error, late songs, a play without an answer, undoing shuffle, a given device), each kind of selection and its refusals, a stale ID's lookup and retry, which devices count, no Premium, no login, the timeout and the requests it stops, saving the active device only when it plays the selection, forgetting it on logout, and in `SpotifyPlayback` the fallbacks, the path each one logs, and a newer selection during the Web API attempt.
- `test/playback/spotify_web_player_test.dart` also covers showing what plays already: when it connects, when it only asks, and a command that comes first.
- `test/playback/play_track_list_test.dart` covers a list of tracks: the Web API body and shuffle off, a refused shuffle, saving the phone that plays it, and in `SpotifyPlayback` the Web API while disconnected and while connected, the App Remote fallback without a saved phone, after a refusal and without the Web API, the active device while connected (no device ID, no lookup, its time limit, the shuffle retry before the play ends and not after a newer selection, a newer list), a newer selection during the attempt, and a switch to Spotify that started the track. It runs in fake time (`test/support/fake_time.dart`).
- `test/playback/connect_playback_test.dart` covers `ConnectPlayback` on a fake speaker, in fake time: what it reads, how often, the foreground, rate limits and failures, commands and their errors, answers that come too late, and covers.
- `test/playback/spotify_remote_test.dart` covers the channel calls (including `setShuffle` and `setPodcastPlaybackSpeed`), their arguments, the answers, the error codes and a missing bridge.
- `test/playback/playback_wiring_test.dart` covers ⏯ ⏮ ⏭ on any screen, the error bar and the connecting message. It has a golden image of the bar (`test/playback/goldens/`).
- `test/library/library_menus_test.dart` covers what each selection plays, with a `FakePlayback` (`test/support/fake_playback.dart`).
- `test/playback/now_playing_activity_test.dart` covers the Live Activity and the keepalive ([Now Playing](now-playing.md#live-activity)).
- The Swift bridge can only be tested on a phone with Spotify.
