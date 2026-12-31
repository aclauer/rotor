# Playing in Rotor

`RotorPlayback` (`lib/src/playback/rotor_playback.dart`) is a [`Playback`](playback.md#layers) that plays in the app itself and never opens the Spotify app. It's used only with the [Play in Rotor](play-in-rotor.md) setting on. The [web player](web-player.md) makes the sound, and the Web API chooses what it plays, through the same `SpotifyWebPlayer` requests as for the phone's Spotify app, with the web player's device ID.

## Selections

1. The web player is loaded if it isn't ready. `beforeLoad` runs first, for what must not run beside it, such as the background keepalive.
2. `SpotifyWebPlayer.play` sends the selection to the device.
3. The selection ends once the player shows the new track, or 5 seconds after Spotify took it (`startTimeout`), so Now Playing doesn't open on the old one.

A newer selection replaces one that is still starting, and both end when the newest does.

| Failure (`WebPlayFailure`) | What happens |
|---|---|
| Device not found | Tried again after 0.5, 1 and 2 seconds, since Spotify may not know a new device yet. Then the player is loaded again, once |
| Server error | Tried again in the same way, then `ConnectionFailed` |
| No answer | It may have worked, so nothing is sent again: if the track shows within a moment it counts as started, else `ConnectionFailed` |
| Premium, login, refused | `PremiumRequired`, `LoginNeeded`, `PlayRefused` |

**Liked Songs.** Spotify doesn't document whether the player endpoints take a collection. `RotorPlayback` tries it (`SpotifyWebPlayer.triesCollections`), so all the songs follow. If Spotify refuses it, or starts another song than the one chosen, only the up to 50 listed songs around it play, for as long as the app runs. The log says which: "the whole collection plays", or "Spotify refused the collection" and "… listed tracks play, not the whole collection".

**The track shown** is the one asked for (`originalUri`), when Spotify plays another version of it.

## Buttons

- ⏮ starts the track over from 3 seconds on, or when Spotify allows no skip back. Otherwise it goes back a track.
- With nothing loaded in the player, a button plays on from the last track and position, in the same playlist, album or list. After a shuffle, the rest plays in order. With no last track, it moves what the account last played to Rotor.
- A `playback` failure of the player shows only within 10 seconds of a selection or a button.

## Keeping the player usable

The player stays loaded from `load()`, or the first command, to `unload()`.

| When | Then |
|---|---|
| iOS ends its page in the foreground | It loads at once, and plays on if it was playing |
| iOS ends it in the background, or the news comes within 3 seconds of returning | It loads on the return and stays paused |
| It doesn't start | It is loaded once more after 2 seconds, unless it took 10 seconds to fail; then by the next command |
| The login is refused | The token is refreshed once and the player loaded again, then `LoginNeeded` |
| Another device takes over | The track stays, paused, and `takeovers` tells after a second |

**Reconnecting can fail silently.** After being offline, the player gets ready again although Spotify may have dropped its device. `RotorPlayback` then looks for the device in `GET /me/player/devices`, but not while music plays from the buffer: it looks 3 seconds after coming back, when the music is paused, after 10 seconds of loading, or 5 seconds after the track should have ended. If the device is gone, the player is loaded again and plays on if it was playing.

## Tests

`test/playback/rotor_playback_test.dart` covers all of this on a `FakeWebPlayer` and a fake HTTP client, in fake time.
