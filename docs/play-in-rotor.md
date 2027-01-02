# The Play in Rotor setting

Settings → Play in Rotor makes songs play in Rotor itself instead of the Spotify app. It's on until the user turns it off (`PlayInRotor`, `lib/src/settings/play_in_rotor.dart`). Only iOS has a player for it: on Android the row is hidden and the setting counts as off. While it's off, playback works exactly as described in [Playback](playback.md), and nothing below runs.

## Who plays

`PlaybackSwitch` (`lib/src/playback/playback_switch.dart`) is the app's `Playback`. It passes everything to the one player in charge.

| Selected | Plays in |
|---|---|
| A song, album, playlist or Shuffle Songs, from any menu | Rotor ([`RotorPlayback`](rotor-playback.md)) |
| The same, while another device plays, such as a speaker | that device ([`ConnectPlayback`](playback.md)), where the music stays |
| An episode | the Spotify app, which can change its speed |
| A song or list, when Rotor can't play at all | the Spotify app, see below |

- **Looking for a device** is one `GET /me/player` before a selection, unless Rotor has a song loaded. It's given a second. Without an answer, music on a followed device stays there, and otherwise Rotor plays. A paused device, one that takes no commands, a phone (its Spotify app is what Rotor plays in place of) and an earlier Rotor that Spotify still lists don't count.
- **When Rotor can't play a chosen song,** the Spotify app plays it, which may have it downloaded (`RotorPlayback.playChosen`, `CannotPlay`). That may open the Spotify app, so it takes one of two things: the phone has no network at all (`WebPlayer.isOffline`), or Rotor's player doesn't work even after it was loaded again, or took too long to get ready twice in a row. A slow network, a play Spotify doesn't answer or refuses, and a missing Premium or login show their message instead.
  - **Only for a song or list the user chose.** ⏯, ⏭ and ⏮ show an error, and what Rotor does by itself, such as playing on after its page ended, never leads there.
  - **Not if anything came since:** a newer selection plays instead, and after a button, such as a pause, or with Rotor in the background, only the error shows.
  - **After that,** songs go straight to the Spotify app for as long as the phone is offline. When the player didn't work, they do for 5 minutes (`skipsRotorFor`), so each song doesn't wait for it in vain. Being back online after that, or coming back to Rotor after 30 seconds or more, ends it early.
- **The buttons** go to whatever played last. It also looks once when the app opens, so ⏯ pauses a speaker that plays rather than taking its music.
- **When another device takes over** from Rotor, Now Playing and the buttons follow it. Spotify may name it late, so it looks up to three times, over 6 seconds. Rotor is in charge again when it plays, or when no device is active.
- **One change at a time.** The player in charge changes only in a queue, and a selection is handed over in it. A logout, or turning the setting off, ends the selections and buttons that still wait: they neither load the page again nor open Spotify. When Rotor takes over from the Spotify app, `SpotifyPlayback.release` drops what waits there. For a selection it also pauses the music there, if Rotor is connected to it, as no button would reach it any more.
- **Covers** with a web address come from the art cache, and others from the Spotify app.

The setting takes effect with a login that has the `streaming` and `user-read-email` permissions (`PlaysInRotor`). Turning it on with a login that lacks them asks for a [new login](menus/permissions.md) first. If it's on already, choosing a song asks, once per launch; after Not Now, songs play in the Spotify app, and MENU goes back without playing. After a login with another account, the song chosen before it doesn't play, and the screen says "New account. Choose again."

## The keepalive and the Live Activity

The web player must not run beside the [background keepalive](now-playing.md#background-keepalive), whose audio session would interrupt it, and iOS shows its own lock-screen controls for it. So from before the player loads until it's gone, the keepalive and the Live Activity for the Spotify app are held off (`NowPlayingActivityController.hold` and `release`). While Rotor is the player in charge (`PlaybackSwitch.playsHere`), the lock screen can show Rotor's [little player](now-playing.md#while-rotor-plays-itself) below iOS's controls instead. The player never waits for it. For an episode, the player is removed and they work as usual; the next song loads it again.

## Tests

- `test/playback/playback_switch_test.dart`: who plays what, and the order in which the keepalive stops and the player loads, on a fake web player and a fake HTTP client, in fake time.
- `test/settings/play_in_rotor_test.dart`: the row, the default, and the login prompts.
- `test/playback/now_playing_activity_test.dart`: holding the keepalive and the Live Activity, and the little player.
