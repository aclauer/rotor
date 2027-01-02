# Similar songs

A song chosen in [Search](menus/search.md) goes on with similar music by other artists. It's an experiment: the service that finds the songs calls its API experimental, and it may change or go away. Without it, the song goes on with [its album](playback.md#playing-a-song-from-search).

The code is in `lib/src/similar/`.

## What is sent

Spotify has no API for similar songs that Rotor can use, so Rotor asks the labs API of [ListenBrainz](https://listenbrainz.org), a free community service.

- **Sent about the song:** its title and its artists' names, and nothing else. Then only IDs that ListenBrainz gave itself.
- **Not sent:** anything about the user, the account, the listening history, the phone or this app. The client name is generic (`ListenBrainzSource.userAgent`). As with any request, the service sees the address it comes from.
- **When:** once a song chosen in Search plays. Never for any other song, and never while typing or browsing.
- **Turning it off:** Settings → Similar Songs → After Search. The screen says what is sent. While it's off, nothing is sent, and the album follows.
- **What is kept:** the last 20 answers, in memory only.

## Finding the songs

`ListenBrainzSource` makes three requests, one after the other:

1. `acr-lookup`: the song's ID, by its title without additions such as "- 2011 Remaster", once with all its artists and once with the first.
2. `similar-recordings`: songs that many people play in the same sitting. That says what's played together, not what sounds alike, so hits lead to other hits of their time.
3. `spotify-id-from-mbid`: the Spotify IDs of the best 50.

Then `PlayableSongs` asks Spotify about the first of them, and goes on to the next, up to the third, until one can play in the user's country and has the same title. The rest aren't checked, which keeps it to one request most of the time. Last, it reads the songs of the album, to know what would follow.

`SimilarPicker` keeps the order, and leaves out the chosen song in any version, repeats, and more than 2 songs by one artist. At most 30 songs follow. With fewer than 3, the album does.

A request fails after 10 seconds, and an answer over 512 KB fails. Nothing is retried. After a 429 or 503, no request goes out for the time asked for, or a minute.

## Playing them

`SimilarPlayback` wraps the app's `Playback`. A `PlayRequest` with `similarTo` asks for it, and everything else passes through. **When in doubt, it does nothing and the album plays on,** since the user pressed nothing.

- **The song starts at once,** in its album, as it would without this. The search begins once it plays.
- **The song is never interrupted.** A new list can't be sent to Spotify while a song plays without a break in it, so the similar songs take over between two songs: in the first 3 seconds of the album's next song (`startWindow`), which may be heard for a moment, or once the music has stopped after the last song of the album.
- **Only the album going on counts.** The song that begins has to be the one right after the last one of the album, by its URI, or by its title and length when Spotify plays another copy. A song the user queued plays, and the plan waits. Another list, or a jump of more than one song within the album, ends it for good. One song back is what ⏮ does.
- **Only on time.** The song before has to be due to end, or be skipped. Up to 5 seconds late is fine (`endWindow`), and anything later means that Rotor was away. Losing the connection ends the plan too, so nothing starts when Rotor is opened again.
- **A pause is never overridden.** Nothing happens for 5 seconds after ⏯ (`afterToggle`), nor for a song that was paused, here or elsewhere.
- **A late answer** waits for the next song of the album.
- **A new selection,** also of a song in [Up Next](up-next.md#playing-a-song) (`PlansAhead`), or turning the setting off, ends the plan at once, with the request that runs. Each step asks again before it sends anything.
- The song itself is first in the new list, so ⏮ goes back to it.

**Going on is not a selection.** `GoesOn.goOn` plays the list where the music plays now and nowhere else. It connects to nothing, opens nothing, gives way to any command, and when Spotify refuses the list, the album plays on without an error and nothing is tried again. Every player that can be in charge needs it.

**Where nothing follows,** or something else does:

- **A song at the end of its album, on a speaker.** A speaker that has stopped is left alone, as someone may have stopped it. Nothing follows.
- **Leaving Rotor without Background Updates.** The connection to the Spotify app ends, and the plan with it.
- **Spotify's Autoplay.** Once it goes on after the album by itself, its songs stay.

One thing can't be told apart: with a song that is the last of its album, a stop right at its end may also come from Spotify's sleep timer.

## Tests

- `test/similar/listenbrainz_test.dart`, on a made-up service: exactly what is sent, the order, what is left out, failures, waits and cancelling.
- `test/similar/similar_playback_test.dart`, in fake time: when the similar songs take over, and everything that keeps them from it.
- `test/playback/play_track_list_test.dart`: going on in the Spotify app, and that it tries nothing else.
- `test/similar/playable_songs_test.dart` and `test/settings/similar_songs_test.dart`.
- Two journeys ([End-to-end tests](end-to-end-tests.md)), on a made-up service too. No test asks the real one.
