# Up Next

Up Next shows the songs Spotify plays after the current one, in the [panel](now-playing.md#the-panel) under the progress bar on Now Playing. The code is `UpNextPanel` (`lib/src/now_playing/up_next_panel.dart`), `UpNextSource` (`lib/src/now_playing/up_next.dart`), `UpNextJump` (`lib/src/now_playing/up_next_jump.dart`) and `SpotifyWebQueue` (`lib/src/spotify/spotify_queue.dart`).

## What it shows

- Rows like every song list: the title, and the artist (or an episode's show) on the right. Only whole rows show.
- **Everything Spotify plays next**, in order: songs the user queued, then the rest of the playlist or album, shuffled if shuffle is on. Spotify doesn't say which is which.
- **At most 20 songs**, which is all Spotify sends. Its docs don't mention the limit.
- With nothing left, "Nothing up next". Spotify fills a short list up to 20 by repeating it. `SpotifyWebQueue` cuts that off, but when only one or two entries repeat, it can't tell them from songs that are in the list twice, and leaves them.
- Entries Rotor can't show, such as local files, have no row.

## The wheel

- **Nothing is highlighted** when it opens, so the center button goes on to the next choice of the panel.
- **Turning the wheel** highlights the first row and then moves the highlight, with a tick, and none at the end. While the list loads, it does nothing. While a row is highlighted, the center button [plays that song](#playing-a-song), and holding it opens that song's [library options](menus/library-options.md) rather than those of the song playing. [The hint](menus/library-options.md#the-hint) about holding it stays away meanwhile.
- **Leaving the list.** Turning back past the first row takes the highlight away, and so does MENU, wherever the highlight is. The list goes back to its top, and the center button goes on to the next choice again. Another press of MENU then leaves Now Playing, and holding MENU always goes to the main menu. A song that is starting still starts.
- **5 seconds after the last turn** (`highlightDelay`) the highlight also goes by itself, but never while a finger is on the wheel, nor with a screen reader on.
- **A press or a hold goes by what was highlighted when it began.** If that song has started by itself meanwhile, it does nothing. Neither does one that begins within half a second after the highlight went by itself (`pressRest`), since it was meant for the row. The same goes for MENU.
- With no rows, the wheel scrubs as ever.

## Staying current

The list is read with `GET /me/player/queue`, for whichever device plays, with a permission every login has.

- **When:** once when the panel opens, and once after each new song, when it has played for 700 ms (`settleDelay`), so skipping through songs reads it once. It's never polled. A pause, a seek or a song that starts over, such as with ⏮, reads nothing and leaves the rows alone, unless the same song also comes next: then it may have ended, so the list is read again. So a song queued elsewhere shows only after the next song starts, or when the panel is opened again. While another screen covers Now Playing, or Rotor isn't in front, a new song waits.
- **Shuffle** turned on or off, here or in Spotify, changes what comes next (`PlayerState.isShuffling`), so the list is read once more 700 ms later. The rows stay until the answer comes. If Spotify asked Rotor to wait, that read waits too, and a new song meanwhile takes its place.
- **A new song that was the first row** leaves the list at once, and the highlight stays on its song. If another one plays, the rows go, and "Loading…" shows.
- **Late answers.** The Web API can be behind the player. An answer counts only if the song it says is playing is the one Rotor knows of, by its URI or its name, since Spotify can play a song under another URI. Otherwise Rotor asks again after 1 and after 2 more seconds, and then says "Spotify's list doesn't match this song yet." rather than showing a wrong list. An answer that arrives after another song started is dropped.
- **Errors** show Spotify's message, or if the rows are still right, below them in the last row's place. The list is read once more by itself, 20 seconds later (`retryDelay`), and otherwise when the panel is opened again, but never sooner than Spotify asked. The center button doesn't try again, unlike on list screens: it goes on to the next choice of the panel, so an error never stands in the way.

## Playing a song

The center button plays the highlighted song, and what follows it still does. The row says "Starting…", also to a screen reader, and leaves the list once the song plays. The panel stays open.

Neither the Web API nor App Remote can jump to a place in the queue. How a song plays depends on who put it there (`upNextPlan`):

- **The very next song** is a skip (⏭), which changes nothing else.
- **A song below the ones the user queued starts directly,** in one command, so no other song is heard on the way, however slow the connection is. Spotify keeps the queued songs, and plays them right after it, each once, before the list goes on. The panel shows that as soon as the song starts.
- **A song the user queued is skipped to.** Started directly, it would play again when Spotify comes to it in its queue, and so would those before it. Each skip goes out as soon as the one before is answered, not once its song sounds, so little or nothing is heard of the songs passed. There's no way to mute them: iOS lets no web page set its volume, and App Remote can't either.

**Who queued a song,** Spotify doesn't say. Queued songs always come first, so Rotor looks for the place where the playlist or album that plays, or the list last chosen in Rotor, goes on: what stands before it was queued. Where that can't be told, such as when Spotify shuffles, the songs at the top count as queued that Rotor added since it started (`RotorSpotify.queuedByRotor`), or that aren't in the playlist or album. When Rotor can't tell at all, such as for a song of the shuffled playlist that was queued in the Spotify app, it counts as part of the list: it starts directly, and plays once more when Spotify comes to it in its queue.

**Starting directly** is the first of these ways that fits:

1. **The playlist, album or Liked Songs that plays, from that song on,** if the songs Rotor has loaded of it go on as shown. Without word from Spotify on shuffle, at least three songs have to, with no more than two missing in between. A song that isn't among the loaded ones is looked for there too if it plays in order and there may be more. The song is named by its URI, never by its place alone, so a list that changed since it was loaded can't start another song.
2. **The list last chosen in Rotor,** such as search results, if it goes on as shown.
3. **A list of its own:** the song, the ones shown after it, and then the rest of the playlist or album, up to 100 songs (`maxUpNextList`), but without the queued ones, which Spotify plays anyway. Shuffled music plays this way: the order shown stays, and the other songs follow mixed, those heard already among them. Spotify then plays a list in order, so shuffle is off from there. Such a list leaves out local files, and episodes unless it starts with one.

**What really follows is up to Spotify.** The list is read again once the song has started, and shows what Spotify says. Spotify's docs don't promise that it keeps queued songs when something new starts. If it doesn't, they go from the list, and nothing plays twice. If nothing of what should follow is there, such as when only App Remote could play the song, "Spotify didn't keep the songs after this one." shows.

**It checks what plays.** Another song may show for a moment. Once the command is answered, the song has 2.5 s to start (`startsWithin`). If another one plays for 1.5 s after that (`wrongAfter`), or nothing new shows for 6 s (`startTimeout`), or the song doesn't stay for 700 ms (`settle`), it's started once more, the next way that fits. When it was skipped to and a song on the way plays, as some skips got lost, the remaining ones follow instead. If that fails as well, "Spotify didn't start that song." shows, and the list is read again. Before the same song again, the one playing goes on for 1.5 s (`repeatDelay`), since only the position then shows that it started over.

**It can be stopped.** Right before every command, it checks that it's still wanted. These end it, but don't take back a command already sent:

- any other command: ⏯, ⏮, ⏭, or playing something else. `CountedPlayback`, which `RotorApp` puts around its `Playback`, counts them, wherever they come from in the app
- leaving Now Playing with MENU, switching the panel, opening a song's options, or anything else that covers or leaves Now Playing
- leaving Rotor

Choosing another row meanwhile starts that one instead. A ⏭ from headphones or the lock screen doesn't go through Rotor's buttons: pressed just before the chosen song starts, it may be taken for a wrong song and corrected.

[Similar songs](similar-songs.md) that were about to follow don't, once a song is chosen here.

**At the end,** music that was paused plays. That waits until the song stayed, because Spotify can report a pause while a song only loads.

## Adding a song

[Add to Up Next](menus/library-options.md#add-to-up-next) in a song's options adds it to Spotify's queue. An open Up Next panel reads the list again after 700 ms, and if the song isn't in it yet, after 1 and 2 more seconds. A panel opened within 10 seconds of adding one waits for it the same way. The highlight stays on its song (`UpNextSource.rowIds`).

Spotify puts the song after the ones the user queued before it, and has no way to put it first, to take a song off, or to move one. So Rotor offers no Play Next, which would be untrue while other songs are queued. That a queued song plays before the rest of the playlist or album is how the Spotify app works; the Web API's docs don't say it.

## Tests

- `test/spotify/spotify_queue_test.dart`: reading the answer, entries that can't be shown, a filled-up list, and nothing loaded.
- `test/now_playing/up_next_test.dart` drives the app with `FakeQueuePlayer`: the panel and its dots, the highlight, a 320 pt phone in both text sizes, new songs, late, wrong and failed answers, choosing a song and everything that stops it, songs added, episodes, being covered or in the background, the screen reader, and golden images.
- `test/now_playing/up_next_jump_test.dart`: which songs the user queued, and which ways there are to start one, best first.
- `test/now_playing/up_next_start_test.dart`: what is heard on a made-up web player with realistic timings (`FakeWebSpotify`), on a slow connection, shuffled, with songs Spotify can't play, a changed playlist, songs the user queued, a wrong song that starts, skips that get lost, and with similar songs about to follow.
- `test/library/add_to_up_next_test.dart`: the row, the confirmation, pressing it several times, errors, and leaving meanwhile.
- In the simulator, the "Up Next:" journeys ([End-to-end tests](end-to-end-tests.md)): what follows in an album, shuffled and at the end, songs ending, a late answer, a failure, adding a song, and playing one in an album and from a shuffled list.
