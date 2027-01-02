# Now Playing

The Now Playing screen lives in `lib/src/now_playing/`. It shows what Spotify plays, from the `Playback` in the `PlaybackScope` (see [Playback](playback.md)).

## What it shows

- The title bar says "Now Playing", and at times for a moment that holding the center button opens options ([the hint](menus/library-options.md#the-hint)).
- The cover on the left, `NowPlayingScreen.artFraction` (0.42) of the content's width, square, only when `DeviceLayout.showsArtPanel` is on. On a short screen it shrinks so the progress bar still fits.
- The title (up to two lines), artist and album on the right, in `nowPlayingTitleStyle`, `nowPlayingArtistStyle` and `nowPlayingAlbumStyle`. Without the art panel they're centered across the screen. An empty line isn't shown.
- **Long names scroll** (`ScrollingNames`, `lib/src/now_playing/scrolling_names.dart`), as on the iPod. A title longer than two lines (one, with [the panel](#the-panel) open on a small screen), or an artist or album longer than one, is a single line. After 2 seconds it scrolls to the left at 30 pt a second, once, until it's back where it started. A name written from right to left starts at the right and moves to the right.
  - Only one name moves at a time: the next long one follows 1.5 seconds later, and after the last one all rest for 6 seconds. A new track starts over.
  - Nothing scrolls while another screen covers Now Playing, the screen is dimmed or the app is in the background. Between scrolls only a timer waits, and when every name fits there's none.
  - With iOS's Reduce Motion or a screen reader on, nothing scrolls: the title keeps its two lines, and long names end with an ellipsis.
  - While [synced lyrics](lyrics.md) show in the panel, the names stand still in the same way, so only the lyrics move. With the panel closed, or with lyrics that don't move by themselves, they scroll.
  - A screen reader reads each name once and whole.
- **An episode** shows the show in place of the artist (`NowPlayingScreen.labelsOf`). App Remote names the show as the episode's artist; if it doesn't, the album's name stands in. The album line shows only what isn't the show, such as a publisher if App Remote names one; the Web API no longer has a show's publisher. The cover is the episode's image from App Remote, as for a song.
- The progress bar below, in `progressBarHeight`, `progressBarRadius`, `progressTrackColor`, `progressTrackBorderColor` and `progressFillGradient`, with the elapsed time on the left (`1:24`) and the remaining time on the right (`-1:58`) in `progressTimeTextStyle`. Between them, two crossing arrows (`ShuffleIcon`) show while shuffle is on (`PlayerState.isShuffling`), which a screen reader calls "Shuffle on". It follows each player state, so also a change made in Spotify or on another device. Nothing shows while shuffle is off or Spotify doesn't say. Past an hour, times show hours (`1:02:03`).
- The content is centered vertically in the screen while the panel is closed, `NowPlayingScreen.margin` (14 pt) from the sides.
- With no track loaded, "Nothing playing".

There's no "1 of N": App Remote's player state has no place in the context or count.

## Progress

Spotify reports a player state only when something changes: a new track, a pause, a seek. Between states the screen works out the position itself (`TrackProgress.positionAt`):

- Each `PlayerState` carries `reportedAt`, when Rotor received it. `SpotifyPlayback` stamps it with `clock.now()` from `package:clock`, so tests control time.
- While playing, the position is the reported position plus the time since, times `playbackSpeed` (for podcasts played faster), kept within the track. While paused, it stays.
- A ticker moves the bar while a track plays, skipping changes under half a pixel. The bar is its own repaint boundary, so the rest of the screen doesn't repaint with it. It stops while paused, and Flutter mutes it while another screen covers Now Playing. The bar repaints on its own; the times and the screen reader value rebuild once a second.
- A new track starts over from its reported position.
- After a disconnect, the position keeps moving from the last state, since Spotify usually keeps playing, and stops at the end of the track.

## The wheel

App Remote's iOS SDK has no volume control, and iOS has no public way to set the system volume, so on Now Playing **the wheel scrubs**. The phone's own volume buttons set the volume.

- The wheel scrubs only while connected to Spotify; otherwise steps do nothing and don't tick, so a scrub never reconnects or switches to the Spotify app.
- Each step moves `TrackProgress.scrubStep` through the track: 5 seconds, or more for tracks over 10 minutes, so 120 steps (five turns) cover any track. A 45-minute episode moves 23 s a step, an hour 30 s, three hours 90 s. A scrub stops `scrubEndMargin` (1 s) before the end, so it doesn't skip to the next track. Each step that moves ticks; a step past the start or that limit doesn't.
- A diamond marks the position on the bar while scrubbing, and the times follow it.
- The seek goes to Spotify (`Playback.seek`) once the wheel rests for `seekDelay` (300 ms), so a fast turn sends one seek, not one per step.
- The marker goes `scrubIdle` (2 s) after the last step. The center button ends scrubbing at once and sends the seek.
- After a seek, the screen shows the seek's position (moving on while playing) until Spotify reports a state within `seekAgreement` (2 s) of it, so a late state from before the seek doesn't move the bar back. If none comes within `seekSettle` (3 s), it trusts Spotify's last state again.
- A new track drops a scrub not sent yet. Leaving the screen sends it.
- A track Spotify won't seek in (`PlayerState.canSeek`, from the SDK's playback restrictions) doesn't scrub, and neither does a track with no length.
- A screen reader hears the time, such as "1:24 of 3:22", and the time a step either way would scrub to.
- ⏯ works as on every screen, through `PlaybackButtons`, and so do ⏮ ⏭ for a song. For an episode, they skip within it (see below). MENU goes back.

## Skipping in an episode

On Now Playing, for an episode, ⏮ skips 15 seconds back (`TrackProgress.skipBack`) and ⏭ 30 seconds forward (`TrackProgress.skipForward`), as the iPod does for podcasts, instead of going to the previous or next track.

- The screen takes them through its `WheelInput`'s `onPrevious` and `onNext` (see [Navigation](menus/navigation.md)). For a song, it leaves them to `PlaybackButtons`, so songs are unchanged.
- The skip starts from the position shown, so a second press right after the first goes on from the first, even before Spotify reports it. `TrackProgress.skipped` keeps it from 0 to `scrubEndMargin` (1 s) before the end, as a scrub does, so ⏭ never ends the episode. At either end, a press does nothing, and it still doesn't go to another track.
- The seek goes to Spotify at once (`Playback.seek`), with no scrub marker, and the screen shows its position as after a scrub, until Spotify reports it or `seekSettle` passes.
- Like scrubbing, a skip needs the connection: without it, the position shown may be stale. While an episode is shown and Rotor isn't connected, ⏮ ⏭ do nothing, and don't go to another episode either.
- An episode Spotify won't seek in (`PlayerState.canSeek`), or with no length, and the moment before a new selection is reported, go to the previous and next track as before.
- Off Now Playing, ⏮ ⏭ always go to the previous and next track, also during an episode.
- While they skip, a screen reader names them "Back 15 seconds" and "Forward 30 seconds" (`NowPlayingScreen.skipBackLabel`, `skipForwardLabel`), through the `WheelInput`'s `previousLabel` and `nextLabel`, which the shell passes to `ClickWheel`. Otherwise they're "Previous" and "Next".

Episodes play at the speed chosen in Settings → Podcasts → Speed ([Playback](playback.md#podcast-speed)). The bar moves on at the speed Spotify reports (`PlayerState.playbackSpeed`).

## Cover art

`AlbumArt` loads the cover with `Playback.fetchImage(imageRef)`, where `imageRef` is the player state's image identifier.

- `SpotifyPlayback` asks the Spotify app through App Remote's image API (`SPTAppRemoteImageAPI.fetchImage(forItem:with:)`), at `imageSize` (384) pixels. The bridge encodes it as JPEG (quality 0.9) off the main thread and answers the bytes over the method channel on the main thread.
- It asks only while connected, and outside the command queue, so a cover never waits behind a play. It doesn't connect for a cover.
- It keeps the last `imageCacheSize` (12) covers by reference, so going back and forth between screens or tracks doesn't ask again. A failure isn't kept: it gives null and is asked for again when the playback state next changes.
- A new track keeps the old cover until the new one arrives. Until a cover loads, or when there's none, the art is a plain square in `progressTrackColor`.

The Web API's `GET /tracks/{id}` could also give a cover URL, but it needs Rotor's own login, a request per track and an image download, while App Remote already has the connection and also covers episodes.

## Getting there

- **The main menu** shows Now Playing as its last row only while Spotify has a track loaded, playing or paused, also after a disconnect. `MenuTree.main` is a `ListSpec.source` over `MenuTree.mainItems`, and `NowPlayingGateSource` leaves out rows that open a `NowPlayingSpec` while there's no track. If the row goes while it's highlighted, the highlight moves to the new last row.
- **After a selection.** Selecting a song, an episode or a followed playlist plays it and then opens Now Playing, like the hardware (`playAndOpenNowPlaying`, which `SpotifyMenus` uses for every play). It opens only if the play didn't fail and the list is still the screen on top. If the play fails, the list stays and the error shows in the error bar.
- **Shuffle Songs** on the main menu opens it the same way once the liked songs start; if they don't, the main menu stays. See [Menus](menus/library.md#shuffle-songs).
- A play of one track, a whole playlist or a shuffle can end before Spotify reports it, so the screen is opened with its URIs (`NowPlayingSpec.startingUris`: for a shuffle, both collection names, the fallback track and any random songs drawn for the Web API) and shows nothing until Spotify reports one of them as the track or context, for up to `startWait` (2 s), rather than the track before. A song in a context was already checked to start.

## The panel

Under the progress bar, a panel can show [Up Next](up-next.md), the songs that play next, the song's [artists and album](#artists-and-album), or its [lyrics](lyrics.md). Now Playing stays one screen: the cover, the names, the bar and the times are always there.

- **The center button** switches what the panel shows, in the order of `NowPlayingPanel`: nothing, Up Next, Artists and Album, the lyrics, and nothing again. One without what it needs is left out, and the rest keep their order: Up Next and Artists and Album without a login, Artists and Album also for an episode or a local file, and the lyrics without a `LyricsScope`. A press while scrubbing ends the scrub instead, as above, and while a row is highlighted, plays that song or opens that artist or album.
- **The names** (`PanelTabs`), Up Next, Album and Lyrics, stand at the top of the panel, with a line under the current one. While the panel is closed, they stay at the bottom of the screen without the line, so it can be found. One that isn't there is left out, and with nothing to show, or nothing playing, there are none. A screen reader hears the choice when it changes, such as "Lyrics, 3 of 3".
- **The slide** (`PanelSlide`) is that of the screens, with the same code (`SideSlide`, 200 ms, ease out). The next panel comes in from the right, and the line under the names moves along, while the song stands still. Opening slides the panel up from the bottom as the cover resizes, and closing goes the other way. Names that have to break into other lines for that fade out and in again. A press counts at once, whatever still moves: the slide under way goes on from there to the new choice, so quick presses never wait, and the wheel and the center button are for the new panel. The panel sliding out stands still. With Reduce Motion, everything is there at once.
- **The choice stays** for the next song, after leaving Now Playing and after a relaunch (`RotorSettings.nowPlayingPanel`, saved under `now_playing_panel`). Until it's made, the panel is closed.
- **Making room.** With the panel open, the cover and the rest move to the top. `NowPlayingPanel.share` is how much of the screen below the title bar a choice takes, with the names: a third for each, also when the artists and album need less. So the song stands still from panel to panel. The cover grows into the rest, up to 62% of the width (`largeArtFraction`), so the names beside it stay readable. There, the title gets up to three lines and the artist two, and the album two if they fit the cover's height. On a tall phone that limit leaves the panel slightly more than a third. A panel that lacks up to 0.4 of a list row gets it, mostly from the gaps, so Up Next shows one more song. A song whose longest line needs more than a third gets just that much, so the panel doesn't change size from line to line. The cover stays at least as high as the names beside it.
- **MENU** leaves Now Playing at once, whatever the panel shows, unless a row is highlighted: then it only takes that highlight away.

### Artists and Album

`ArtistsAndAlbumPanel` (`lib/src/now_playing/artists_and_album_panel.dart`) lists the song's artists and then its album, with "Artist" or "Album" on the right. The screen reader calls it by the same name, "Artists and Album": it says what the rows are, in their order.

- **The highlight** works as in [Up Next](up-next.md#the-wheel), with the same code (`PanelRows`): none until the wheel turns, and MENU, a turn back past the first row, or 5 seconds without a turn take it away. The center button then opens the highlighted artist or album, over Now Playing, so MENU comes back to the panel. Holding it opens the options of the song playing, as ever.
- **The rows** come from the player at first, which names only the first artist and has no Spotify IDs. Once the song has played for 700 ms with the panel in front (`settleDelay`), `RotorSpotify.fullSong` finds the rest: from the liked songs loaded so far, or with one request. Skipping through songs, or past the panel, asks nothing. `SongLookup` keeps the last song found while Now Playing is open, sends one request at a time for a song, and waits as long as Spotify asks after too many requests. A liked song that has loaded needs no request, so it's found meanwhile too. If that fails, the rows stay and nothing is said; without any row, the reason shows.
- **A press before then** asks at once, and its row says "Loading…". It opens what the row said when it was pressed, also when another song has started since. Turning the wheel, MENU, switching the panel or going to another screen calls it off, from the moment that screen starts to slide in. If it fails, the reason shows below the rows, and the next press asks again.
- **A new song** has its own rows, without a highlight. A press that began before it does nothing.
- **The room** is the same as for the other panels. More rows than that scroll.

## Holding the center button

Holding the center button opens the [library options](menus/library-options.md) of the song playing, titled with the song, to add it to the library or remove it, to open its [Get Info](menus/library-options.md#get-info), or to [go to its album or artist](menus/library-options.md#go-to-album-and-go-to-artist). MENU, or the confirmation, goes back to Now Playing. The hold ends a scrub first, as a press does. An episode, a local file, no track, the moment before a new selection is reported, or being logged out (Spotify may still play after a logout) has no options: holding is then a normal press.

## Tests

- `test/now_playing/track_progress_test.dart`: the position between states, speed, the ends, the scrub step, the skip in an episode (its intervals, the start, the end margin) and the times.
- `test/now_playing/now_playing_screen_test.dart`, with a `FakePlayback`: the menu row showing and hiding, opening from the menu and MENU, the times, the bar moving and stopping, a new track, the empty screen, scrubbing (ticks, the seek delay, the ends, no seeking, the center button, the seek shown until Spotify reports, a new track, MENU right after a scrub), the screen reader value, the buttons, the cover (loaded, missing, retried, kept until the next, no art panel) opening after a selection (and not after a failure or once the user moved on, and for a shuffle, on whichever of its URIs Spotify reports), and an episode (its labels, its times, its scrub step, and ⏮ ⏭ skipping within it: from the position shown, the start, the end, no seek while disconnected, an episode Spotify won't seek in, off Now Playing, and the screen reader labels). It has golden images of the screen, of an episode and of scrubbing (`test/now_playing/goldens/`).
- `test/now_playing/scrolling_names_test.dart`: which names scroll, their order, speed and rests, a new track, when nothing may move (another screen, dimmed, the background, Reduce Motion, synced lyrics), names that fit costing nothing, and what a screen reader hears.
- `test/now_playing/artists_and_album_test.dart` drives the app with `FakeQueuePlayer`: the order of the choices and when it's left out, the rows before and after the lookup, late and failed answers, opening each row and coming back, a song that changes during a press or a lookup, the room it takes from 320 pt up in both text sizes, many artists, the screen reader, and golden images.
- `test/now_playing/panel_slide_test.dart`: the slide from panel to panel, opening and closing, quick presses, the wheel and the center button on the way, Reduce Motion, and the names.
- `test/now_playing/now_playing_hold_test.dart`: holding to open the song's library options, adding it, going to its album and artists, MENU, and holding during an episode, a local file, while logged out or without Spotify.
- `test/playback/spotify_playback_test.dart` covers seeking, the receipt time and the cover cache; `test/playback/spotify_remote_test.dart` covers the new channel calls and fields.

## Live Activity

While Spotify plays through Rotor, Rotor shows its own Live Activity on the lock screen and in the Dynamic Island, drawn like the iPod's Now Playing screen. It sits next to Spotify's own media controls: iOS doesn't let one app replace another's, so both show.

### What it shows

- **Lock screen:** a gray gradient title bar with the play state, "Now Playing" and "Spotify"; the cover art, title, artist and album; ⏯ and ⏭ buttons (only while the keepalive runs, see below); and a progress bar with the elapsed and remaining times.
- **Dynamic Island:**
  - compact: the art on the left, the play state on the right
  - minimal: the art
  - expanded (long press): the art, the track, the buttons, the progress bar and "Spotify"
- Tapping the activity opens Rotor. Tapping "Spotify" opens the track in Spotify (its `spotify:` URI), or `https://open.spotify.com` without one. iOS hands links from a Live Activity to the app that owns it, so `NowPlayingActivityBridge` receives them as a scene delegate and opens the Spotify ones.

Spotify's Developer Policy asks for the cover art, the track's details and Spotify's name wherever playback is shown, and for a way back to Spotify.

While playing, the times and the bar run on their own from the start and end dates in the content (`Text(timerInterval:)` and `ProgressView(timerInterval:)`), so Rotor only updates the activity when something changes. While paused they stand still. A playing track is marked stale 10 seconds after it should have ended, in case no update came.

### Layers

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

### When it shows

`NowPlayingActivityController` follows `Playback.state`:

| Event | Activity |
|---|---|
| Spotify plays, Rotor in the foreground, logged in, used at least once since it opened | starts |
| Spotify plays, Rotor in the background | waits: iOS only starts activities from the foreground. It starts on Rotor's return |
| A new player state: a new track, a pause, a seek | updates |
| Paused for 5 minutes (`stopAfterPause`) | ends |
| Logout | ends |
| The user dismissed it | starts again at once if Rotor is in the foreground, otherwise the next time it is while Spotify plays |
| The keepalive starts or stops | updates, showing or hiding the buttons |
| The connection to Spotify drops | stays, with the last state |

The activity only follows playback that Rotor controls: it waits for the first command from Rotor (`SpotifyPlayback.hasCommands`). Opening Rotor while Spotify plays [shows the song](playback.md#showing-what-plays-already), but starts neither the activity nor the keepalive.

### While Rotor plays itself

With [Play in Rotor](play-in-rotor.md), iOS shows its own player for Rotor on the lock screen. It can't be restyled or replaced. Below it, Rotor shows the little player of the [home screen widget](home-screen-widget.md) as its Live Activity: the same drawing (`PodFace`), black on the lock screen even in light mode, with a wheel whose ⏮ ⏯ ⏭ go through the app's `Playback`. A tap elsewhere opens Now Playing. Settings → Lock Screen Card turns it off (on by default, iOS only).

It's the same activity with `playsHere` set in its content, so there's never more than one. What differs from the one for the Spotify app:

| | |
|---|---|
| **Keepalive** | None. The music keeps Rotor running, and the web player must not run beside it |
| **Updates** | Only for a change that shows (`looksSame`), once it has settled for 0.3 seconds, as a new song first loads, and at most once a second. Time passing isn't a change |
| **Ends** | At once when another player takes over, such as a speaker, and when the setting turns off. As usual on logout, and 5 minutes after a pause |
| **Cover** | From `Playback.fetchImage`, like the app's own, sent to the bridge with `setCover`. A thumbnail of at most 2,400 bytes, so it looks a little soft |
| **Buttons** | Only while the player is connected, so not after iOS ended the web page during a pause. A tap then opens Rotor |
| **Swiped away** | It stays away until another song plays, or music starts again after the activity would have ended. The one for the Spotify app comes back at once |
| **Stale** | After a song should have ended, or 6 minutes after a pause without news, it says "Last Played", without buttons |

- **It never holds up the music.** `hold` waits for the keepalive only, and the activity runs its calls to iOS on its own, one at a time.
- **It starts only while Rotor is open,** as iOS requires. Music resumed from the lock screen after it ended brings it back once Rotor is opened.
- **iOS ends it after 8 hours,** but leaves it on the lock screen for some hours more, and tells nobody. So each time Rotor comes to the front, it asks (`check`), removes an ended one, and starts a new one if music plays.
- **At most 160 points high** on the lock screen. That's iOS's limit.
- **On a locked phone,** iOS may ask to unlock before a button works.

### When Rotor quits

An activity outlives the app, and nothing could update it then. So Rotor ends it as it quits (`NowPlayingActivityBridge.finish`), if iOS tells it, and any left over end as soon as Rotor starts again. In between, such as after a crash, it goes stale.

### Background keepalive

iOS suspends Rotor soon after it goes to the background, and a suspended Rotor hears no player states, so the activity would stop following track changes. To stay awake, Rotor plays silence:

- `UIBackgroundModes: audio`, with the audio session in the `.playback` category and `.mixWithOthers`, so it never interrupts or ducks Spotify.
- A looped one-second silent buffer on an `AVAudioEngine`. It only counts as running once the session and engine have started; if they don't, the next check tries again. It stops when an interruption (such as a phone call) begins and starts again when it ends, and restarts after route changes (headphones), engine configuration changes and media services resets.
- It runs while Spotify plays and for 5 minutes after a pause, and only while connected and logged in, once Rotor has been used to control playback. The 5 minutes let the activity follow a resume from the lock screen.
- While it runs, `SpotifyRemoteBridge` stays connected in the background instead of disconnecting. When it stops in the background, the bridge disconnects.
- **Settings → Background Updates** turns it off (on by default). Without it, the activity keeps the last state it was given, its times run on until the track should have ended, and it has no buttons.

The trade-offs:

- **Battery:** an audio engine running silence costs some power, on top of Spotify's own playback. It isn't measured yet.
- **App Store:** guideline 2.5.4 only allows background audio for audio the user hears, so this would be rejected. Rotor is sideloaded, so it's acceptable here; it would need push updates instead in an App Store build.

### Signing

The Live Activity is a widget extension, `NowPlayingActivity`, with its own bundle ID per flavor: `com.andrewlauer.rotor.dev.liveactivity` and `com.andrewlauer.rotor.liveactivity` (`$(inherited).liveactivity` from `Dev.xcconfig` and `Prod.xcconfig`). That's one more App ID per flavor. A free Personal Team allows 10 new App IDs per 7 days.

- Live Activities need no entitlement, only `NSSupportsLiveActivities` in Rotor's `Info.plist`. The extension's keychain group is for the [home screen widget](home-screen-widget.md#signing), which it also holds.
- A free Personal Team signs the extension with automatic signing from the command line.
- It can't use push notifications, so every update is local, from Rotor.
- App Groups didn't work from the command line with the free team: the App ID gets the capability, but the profile lists no group, and the build fails with "Provisioning profile … doesn't match the entitlements file's value for the com.apple.security.application-groups entitlement." Adding the group once in Xcode's Signing & Capabilities may register it, but Rotor doesn't need it.

The extension targets iOS 17 (for `LiveActivityIntent` buttons), like the app. In `Runner`'s build phases, "Embed Foundation Extensions" comes before "Thin Binary".

### Tests

- `test/playback/now_playing_activity_test.dart` covers when the activity starts, updates and ends, and when the keepalive runs, with a fake activity, a fake keepalive and `FakePlayback`, in fake time. It also covers the channel calls and a missing bridge.
- The Swift side is only checked by hand: in the simulator for the views (Spotify can't be installed there), and on a phone for the rest.
