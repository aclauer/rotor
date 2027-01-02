# Playing in Rotor

`RotorPlayback` (`lib/src/playback/rotor_playback.dart`) is a [`Playback`](playback.md#layers) that plays in the app itself and never opens the Spotify app. It's used only with the [Play in Rotor](play-in-rotor.md) setting on. The [web player](web-player.md) makes the sound, and the Web API chooses what it plays, through the same `SpotifyWebPlayer` requests as for the phone's Spotify app, with the web player's device ID.

## Selections

1. The web player is loaded if it isn't ready. `beforeLoad` runs first, for what must not run beside it, such as the background keepalive.
2. `SpotifyWebPlayer.play` sends the selection to the device.
3. The selection ends once the player shows the new track, or 5 seconds after Spotify took it (`startTimeout`), so Now Playing doesn't open on the old one.

A newer selection replaces one that is still starting, and both end when the newest does. Pressing the same song again goes on with its tries and waits, so that never makes its start take longer. Another song starts with fresh ones.

Each play says where to start, 0 unless it resumes. Without it, Spotify may go on from where it has the same track, and that position counts on after an app that was closed while it played.

| Failure (`WebPlayFailure`) | What happens |
|---|---|
| Device not found, server error | Tried again after 0.5, 1 and 2 seconds, unless the track shows meanwhile: Spotify may not know a new device yet, and a server error may have worked. A device that stays unknown is replaced by loading the player again, once |
| Device not found, though Spotify knew it before | Spotify dropped it, as it does with an idle one. The player is loaded again at once, without waiting |
| No answer | It may have worked: if the track shows within 2 seconds it counts as started. Otherwise it's sent once more, unless the phone is offline. That stops as soon as the track shows after all, so it never starts over |
| Premium, login, refused, too many requests | `PremiumRequired`, `LoginNeeded`, `PlayRefused`, `SpotifyBusy` |

Whatever is left over is `ConnectionFailed`. `playChosen` tells it apart when nothing can play here, as the phone is offline or the player doesn't work, so that another player can take the song ([Play in Rotor](play-in-rotor.md)).

**Liked Songs.** Spotify doesn't document whether the player endpoints take a collection. `RotorPlayback` tries it (`SpotifyWebPlayer.triesCollections`), so all the songs follow. If Spotify refuses it, plays another song than the one chosen for over a second, or plays nothing within 8 seconds, the up to 50 listed songs around the chosen one play instead. After two such failures in a row, only listed songs play for as long as the app runs. Songs of a selection that was just replaced don't count as wrong. The log says which: "the whole collection plays", or "Spotify refused the collection" or "the collection didn't play what was asked for", then "… listed tracks play, not the whole collection".

**The track shown** is the one asked for (`originalUri`), when Spotify plays another version of it.

## Buttons

- ⏮ starts the track over from 3 seconds on, or when Spotify allows no skip back. Otherwise it goes back a track.
- ⏯ is decided when it's pressed, from what the screen shows. A pause never starts music.
- With nothing loaded in the player, ⏯ plays on from the last track and position, in the same playlist, album or list, and ⏭ and ⏮ play the track after or before it. Scrubbing only moves where ⏯ goes on. After a shuffle, the rest plays in order. With no last track, ⏯ moves what the account last played to Rotor.
- A `playback` failure of the player shows only within 10 seconds of a selection or a button.
- `unload()` drops every button and selection that still waits.

## Going on by itself

`goOn` plays a list nobody asked for, such as [similar songs](similar-songs.md), on the player as it is: one try, no loading, no error. No button or selection waits for it. On a slow network the list may still start after one, so until it shows (`startTimeout` after the answer), the user's last press decides:

- After a pause, the music pauses again. A second ⏯ means play, and the list stays.
- After a selection, ⏭, ⏮ or a scrub, what played before the list plays on from where it was.

## Keeping the player usable

The player stays loaded from `load()`, or the first command, to `unload()`. When it stops working, `_recover` shows the track paused, loads the player again and, if music was playing, plays on. It stays paused if the user paused or pressed anything meanwhile, if the last song had ended with none after it, and during a call or while another app plays (`WebPlayer.isSoundInUse`, asked again after 2 seconds, since iOS may still count the page before as another app).

| When | Then |
|---|---|
| iOS ends its page in the foreground | It recovers |
| iOS ends it in the background, or the news comes within 3 seconds of returning | It loads on the return and stays paused |
| Music should have moved on 10 seconds ago (`stuckAfter`): the track should have ended, or is still loading | It recovers. Spotify can lose the player's device without saying so, which shows only once the buffer is over. If that comes late, as the app was suspended, it loads but stays paused |
| It comes back online while paused, or is paused after that | It loads again, in the background on the return, since Spotify may have dropped the device. Not once another song has loaded, or it plays again |
| The app comes back to the front after 30 seconds or more (`checksAfter`), with nothing playing in it | It asks Spotify for the devices once. If the player isn't among them, it loads again and stays paused; without an answer it stays. This starts no music and takes none from another device. ⏯, ⏭ and ⏮ wait for the answer, a selection doesn't |
| It never says that it's back online | A selection waits 3 seconds, and loads it again if Spotify can be reached |
| It doesn't start | It is loaded once more after 2 seconds, unless it took 10 seconds to fail or gets ready meanwhile. A selection that waits for it always gets that second try |
| The login is refused | The token is refreshed once and the player loaded again, then `LoginNeeded` |
| Another device takes over | The track stays, paused, and `takeovers` tells after a second |

**Once only.** After one reload by itself, the next needs 30 seconds of music first (`provenAfter`), so a song that ends the page can't load it over and over. A command always loads the player.

## Tests

`test/playback/rotor_playback_test.dart` covers all of this on a `FakeWebPlayer` and a fake HTTP client, in fake time.
