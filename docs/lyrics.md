# Lyrics

[Now Playing](now-playing.md) can show the lyrics of the song playing in the [panel](now-playing.md#the-panel) under the progress bar, with the line being sung highlighted and the lines gliding along in time with it. The code is in `lib/src/lyrics/`; the panel is `LyricsPanel`.

`RotorApp` gets a `LyricsLibrary` and provides it in a `LyricsScope`. Without one, there are no lyrics to switch on.

## What it shows

- Lines are centered, in the list rows' style, and wrap in full, however long. They fade out at the panel's edges when there are more.
- **The line being sung** has the selection gradient and the selected row's text style, and stays in the middle of the panel, also the first and the last. The panel is high enough for the song's longest line, unless that would leave no room for the cover: then a line taller than the panel shows from its top. A line's height fits it with and without the highlight, so nothing moves when the highlight does.
- **Breaks** between verses are half a row high, and nothing is highlighted during one.
- After the last line: "Lyrics from LRCLIB".
- Gliding only moves the lines when they're painted (`Flow`), and the panel is a layer of its own, so it doesn't lay out or paint the rest of the screen, and the time changing each second doesn't paint the lines.
- With the phone's Reduce Motion on, or animations off, the lines change without gliding.

| State | Shows |
|---|---|
| Looking up | "Loading lyrics…" |
| Nothing found, or a song that can't be looked up | "No lyrics found" |
| No words in the song | "Instrumental" |
| Lyrics without times | "Not synced" above the lines, with no highlight |
| An episode | "Podcasts don't have lyrics", with no lookup |
| Offline, busy or a broken answer | What went wrong |

## The wheel

- **Synced lyrics** leave the wheel to scrubbing, and the lines follow the scrub. They can't be scrolled by hand.
- **Lyrics without times** have nothing to follow, so the wheel scrolls them, a row's height a step, with a tick, and none at either end. If they fit the panel whole, the wheel scrubs as ever.

## A new song

A new song shows its own lyrics. If they aren't kept on the phone, they're looked up once the song has played for `settleDelay` (700 ms), so skipping through songs doesn't look each one up. An answer that arrives for an earlier song isn't shown.

## A screen reader

- The wheel's value stays the time in the song, as without lyrics. Nothing is announced as the lines change. The messages above are, and so is the panel when it switches.
- Over lyrics the wheel scrolls, turning it goes to the next line with words, and that line is the value.

## Where the lyrics come from

`LrclibSource` asks [LRCLIB](https://lrclib.net/docs), a free community service without a key.

**What is sent:** the song's title, artist, album and length in whole seconds, and a generic client name, `MusicPlayer/1.0`, as the `User-Agent`. Nothing about the user, the Spotify account, the phone or this repo, and no track URI. LRCLIB's docs ask for a link or an email address in the `User-Agent` too, which Rotor leaves out. As with any request, LRCLIB sees the network address it comes from.

**When:** only while the lyrics are switched on and Now Playing is the screen in front, for the song playing. While another screen covers it, a new song waits. Nothing is loaded ahead. Episodes, ads, local files, and songs with no known length or over an hour (LRCLIB's limit) are never looked up.

**A lookup** is one `GET /api/get` with all four facts. LRCLIB answers it only from a record with that album name, and records often spell albums differently, so after a miss, or a match without times, a second request goes out 300 ms later without the album, and without the parts of a title that name the same recording: a guest ("(feat. …)") and a remaster ("- 2011 Remaster"). Lyrics with times win; otherwise the words of the first match are used, also when the second request fails.

**Matching** (`LrclibSource.matches`). Wrong lyrics are worse than none, so Rotor checks the answer again:

- The title and the artist must be the same, ignoring case, accents, punctuation, a leading article, and the guest and remaster parts. "Live", "Remix", "Acoustic" and the like count, so another version never matches.
- The length must be within 2.5 s when the album matched (LRCLIB's 2 s, and half a second for rounding), and within 1.5 s when it didn't.

**Limits.** A request fails after 10 seconds, and an answer over 512 KB fails; reading stops at once in both cases. After a failure, the panel looks the song up once more, 20 seconds later (`retryDelay`), and otherwise only when it's opened again. After a 429 or a 503, no request goes out until `Retry-After` has passed, plus up to 30% more, as LRCLIB's docs ask; trying again before then shows that the service is busy.

## Kept on the phone

`LyricsLibrary` keeps up to 50 songs (and 200,000 characters), the most recently shown, as one document in `shared_preferences`. A single song over 50,000 characters isn't kept. The document is written when a song is looked up, not each time one is shown, so after a relaunch the order can be slightly out of date. Lyrics are kept for 30 days, so corrections arrive, and "no lyrics" for one day, since someone may add them. The words of a first match are also kept for one day when the second request failed, since it may have found times. Failures aren't kept. Logging out deletes them all, since they tell what the user listened to, and lyrics opened while logged out stay in memory only.

**Lyrics are copyrighted.** They are never logged, and none are in this repo: tests and screenshots use made-up lines.

## The LRC format

`LyricsParser` reads it defensively:

- several times on one line, times with no decimals or up to six, and `[mm:ss:xx]`
- `[offset:…]` in milliseconds, where a positive one shows the lines earlier
- lines out of order, which are sorted; lines at the same time, which become one
- empty lines as breaks, one in a row
- other tags and word times (`<mm:ss.xx>`), which are left out, as are broken times and lines without one

It reads and returns at most 500 lines, of at most 500 characters each, so a broken record can't freeze the app.

If most lines have no time, or every line has the same one, the lyrics count as having no times.

## Timing

The lines use the position Now Playing shows (see [Progress](now-playing.md#progress)): Spotify's last reported position, moved on by the phone's clock, and read again every frame.

- **While playing**, there's no drift to add up over a song beyond the two clocks' own, and every state Spotify reports corrects it. What's left is a constant lag: the time a state takes to reach Rotor, which Rotor doesn't measure or correct.
- **A pause** stops the lines where Spotify reports it stopped.
- **A seek from Rotor** moves the lines at once, before Spotify has done it. Until Spotify reports a position within 2 s of it, for 3 s at most, they follow the seek. A seek made elsewhere shows when Spotify reports it.
- **In the background** nothing is drawn, and the first frame after it uses the time that has passed. If Rotor was disconnected and the song changed meanwhile, the old song's lyrics show until Rotor has reconnected and Spotify reports the new one.
- **If Spotify stalls**, such as on a bad connection, without reporting it, the lines run ahead until its next state.
- **Wireless speakers and headphones** play later than Spotify's position says: a little over Bluetooth, up to about two seconds over AirPlay. The lines are early by that much.
- **The lyrics' own times** are typed in by people, and can be off.

## Tests

- `test/lyrics/lyrics_test.dart`: the LRC format and its broken forms, plain text, and the line at a position.
- `test/lyrics/lrclib_test.dart`, in fake time: exactly what is sent, the second request, matching, the kinds of lyrics, failures, the timeout and the wait after a 429.
- `test/lyrics/lyrics_library_test.dart`, in fake time: one lookup per song, what is kept and for how long, the limits, clearing, and a broken store.
- `test/lyrics/lyrics_panel_test.dart` drives the app with a `FakePlayback` and a `FakeLyricsSource`: switching the panel and keeping the choice, the layout from 320 pt up in both text sizes, following (playing, pausing, scrubbing, the background), Reduce Motion, lyrics without times, new songs, every message, failures, the screen reader, and golden images.
- In the simulator, the "lyrics:" journeys ([End-to-end tests](end-to-end-tests.md)), against a made-up LRCLIB.
