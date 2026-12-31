# Up Next

Up Next is the last [page](now-playing.md#pages) of Now Playing: the songs Spotify plays after the current one. The code is `UpNextSource` (`lib/src/now_playing/up_next.dart`), `SpotifyWebQueue` (`lib/src/spotify/spotify_queue.dart`) and `skipAhead` (`lib/src/playback/skip_ahead.dart`).

## What it shows

- Rows like every song list: the title, the artist (or an episode's show) on the right, and the cover in the art panel. Holding the center button opens a song's [library options](menus/library-options.md).
- **Everything Spotify plays next**, in order: songs the user queued, then the rest of the playlist or album, shuffled if shuffle is on. Spotify doesn't say which is which.
- **At most 20 songs**, which is all Spotify sends. Its docs don't mention the limit.
- With nothing left, "Nothing up next". Spotify fills a short list up to 20 by repeating it. `SpotifyWebQueue` cuts that off, but when only one or two entries repeat, it can't tell them from songs that are in the list twice, and leaves them.
- Entries Rotor can't show, such as local files, have no row but keep their place, so the count to the others stays right.

## Staying current

The list is read with `GET /me/player/queue`, for whichever device plays, with a permission every login has.

- **When:** once when the page opens, and once after each new song, when it has played for 700 ms (`settleDelay`), so skipping through songs reads it once. It's never polled. A pause or a seek reads nothing. So a song queued elsewhere shows only after the next song starts, or when the page is opened again.
- **A new song that was the first row** leaves the list at once, and the highlight stays on its song. If another one plays, the rows go, and "Loading…" shows.
- **Late answers.** The Web API can be behind the player. An answer counts only if the song it says is playing is the one Rotor knows of, by its URI or its name, since Spotify can play a song under another URI. Otherwise Rotor asks again after 1 and after 2 more seconds, and then says "Spotify's list doesn't match this song yet." rather than showing a wrong list. An answer that arrives after another song started is dropped.
- **Errors** show Spotify's message, below the rows if they're still right. A turn past the end tries again, but not within 2 seconds, or sooner than Spotify asked.

## Playing from a song

The center button plays the highlighted song. The row says "Starting…", and once it plays, the cover shows.

Neither the Web API nor App Remote can jump to a place in the queue, so `skipAhead` skips forward one song at a time. The other ways lose something:

| Way | What follows | Lost |
|---|---|---|
| **Skip forward to it** | Everything after it, as listed | The songs passed leave the queue, as with ⏭. Each may sound for a moment |
| Start the playlist or album at the song | The rest of it | The shuffle order. Can't start a song the user queued, a list without a URI, or the right one of two the same |
| Send the listed songs | At most the 20 listed | Everything after those |

- After each skip it waits until Spotify reports the song, for 2 s at most (`stepTimeout`), so it counts right when Spotify passes a song it can't play. If none of the listed songs is reported, it stops, and the list is read again.
- ⏮, ⏭ and another choice do nothing until it's there. MENU goes to the cover, and the skipping goes on.
- Paused music plays once it's there.
- On another device, each skip is a Web API request, so a song far down takes a while.

How fast real skips are, and how much of the songs passed can be heard, hasn't been tried.

## Tests

- `test/spotify/spotify_queue_test.dart`: reading the answer, entries that can't be shown, a filled-up list, and nothing loaded.
- `test/playback/skip_ahead_test.dart`, in fake time: the count, repeats, songs Spotify passes, no reports, paused music and errors.
- `test/now_playing/up_next_test.dart` drives the app with `FakeQueuePlayer`: the pages and dots, choosing a song, new songs, late, wrong and failed answers, episodes, and golden images.
