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

Then `PlayableSongs` asks Spotify about them in one request, and leaves out what can't play in the user's country or has another title. If Spotify doesn't answer, they all stay.

`SimilarPicker` keeps the order, and leaves out the chosen song in any version, repeats, and more than 2 songs by one artist. At most 30 songs follow. With fewer than 3, the album does.

A request fails after 10 seconds, and an answer over 512 KB fails. Nothing is retried. After a 429 or 503, no request goes out for the time asked for, or a minute.

## Playing them

`SimilarPlayback` wraps the app's `Playback`. A `PlayRequest` with `similarTo` asks for it, and everything else passes through.

- **The song starts at once,** in its album, as it would without this. The search begins once it plays.
- **The song is never interrupted.** A new list can't be sent to Spotify while a song plays without a break in it, so the similar songs take over between two songs: in the first 3 seconds of the album's next song (`startWindow`), which may be heard for a moment, or once the music has stopped after the song.
- **Songs the user queued** play first. They come from another album, so they're not taken for the album going on. One queued from the same album is, as Spotify doesn't tell them apart.
- **A late answer** waits for the next start of a song of the album.
- **A new selection** ends the search for the one before it, its request included.
- **Nothing is opened for it.** While Rotor isn't connected, such as when iOS has suspended it, the album plays on.
- **A pause is not an end.** Music starts after a stop only when the song had reached its end, nobody pressed a button in Rotor just before, and the stop lasts a second.
- The song itself is first in the new list, so ⏮ goes back to it.

It works with whichever player is in charge, since it only uses `Playback`.

## Tests

- `test/similar/listenbrainz_test.dart`, on a made-up service: exactly what is sent, the order, what is left out, failures, waits and cancelling.
- `test/similar/similar_playback_test.dart`, in fake time: when the similar songs take over and when they don't.
- `test/similar/playable_songs_test.dart` and `test/settings/similar_songs_test.dart`.
- Two journeys ([End-to-end tests](end-to-end-tests.md)), on a made-up service too. No test asks the real one.
