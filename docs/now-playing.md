# Now Playing

The Now Playing screen lives in `lib/src/now_playing/`. It shows what Spotify plays, from the `Playback` in the `PlaybackScope` (see [Playback](playback.md)).

## What it shows

- The title bar says "Now Playing".
- The cover on the left, `NowPlayingScreen.artFraction` (0.42) of the content's width, square, only when `DeviceLayout.showsArtPanel` is on. On a short screen it shrinks so the progress bar still fits.
- The title (up to two lines), artist and album on the right, in `nowPlayingTitleStyle`, `nowPlayingArtistStyle` and `nowPlayingAlbumStyle`, which grow with Large Text (see [Feedback and settings](feedback-and-settings.md#large-text)). Without the art panel they're centered across the screen. An empty line isn't shown.
- **An episode** shows the show in place of the artist (`NowPlayingScreen.labelsOf`). App Remote names the show as the episode's artist; if it doesn't, the album's name stands in. The album line shows only what isn't the show, such as a publisher if App Remote names one; the Web API no longer has a show's publisher. The cover is the episode's image from App Remote, as for a song.
- The progress bar below, in `progressBarHeight`, `progressBarRadius`, `progressTrackColor`, `progressTrackBorderColor` and `progressFillGradient`, with the elapsed time on the left (`1:24`) and the remaining time on the right (`-1:58`) in `progressTimeTextStyle`. Past an hour, times show hours (`1:02:03`).
- The content is centered vertically in the screen, `NowPlayingScreen.margin` (14 pt) from the sides.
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
- ⏯ ⏮ ⏭ work as on every screen, through `PlaybackButtons`. MENU goes back.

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
- **Shuffle Songs** on the main menu opens it the same way once the liked songs start; if they don't, the main menu stays. See [Menus](menus.md#shuffle-songs).
- A play of one track, a whole playlist or a shuffle can end before Spotify reports it, so the screen is opened with its URIs (`NowPlayingSpec.startingUris`: for a shuffle, both collection names and the fallback track) and shows nothing until Spotify reports one of them as the track or context, for up to `startWait` (2 s), rather than the track before. A song in a context was already checked to start.

## Tests

- `test/now_playing/track_progress_test.dart`: the position between states, speed, the ends, the scrub step and the times.
- `test/now_playing/now_playing_screen_test.dart`, with a `FakePlayback`: the menu row showing and hiding, opening from the menu and MENU, the times, the bar moving and stopping, a new track, the empty screen, scrubbing (ticks, the seek delay, the ends, no seeking, the center button, the seek shown until Spotify reports, a new track, MENU right after a scrub), the screen reader value, the buttons, the cover (loaded, missing, retried, kept until the next, no art panel) opening after a selection (and not after a failure or once the user moved on, and for a shuffle, on whichever of its URIs Spotify reports), and an episode (its labels, its times and its scrub step). It has golden images of the screen, of an episode and of scrubbing (`test/now_playing/goldens/`).
- `test/playback/spotify_playback_test.dart` covers seeking, the receipt time and the cover cache; `test/playback/spotify_remote_test.dart` covers the new channel calls and fields.
