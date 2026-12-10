# Stats

Main → Stats (`StatsMenu` in `lib/src/stats/stats_menu.dart`) is built like the Spotify library menus, on the same `RotorSpotify`, which also holds the `SpotifyStats` (see [Spotify stats](../../README.md#spotify-stats)).

- **Logged out:** Stats shows the "Log in to Spotify" row (`SpotifyMenus.loginGate`), as Music does.
- **Stats:** Top Tracks, Top Artists and Recently Played.
- **Top Tracks** and **Top Artists:** 4 Weeks, 6 Months and 1 Year (the `SpotifyTimeRange` labels; 1 Year is Spotify's long-term range, about the last year of data), each a ranked list. Rows start with the rank (`1. Title`); song rows show the artists on the right.
- **Recently Played:** the last songs, newest first, with how long ago each played and the artists on the right, such as "5m ago · Queen", so two plays of one title tell apart. The time is "Now", "5m ago", "2h ago", "3d ago" or "2w ago" (`StatsMenu.timeAgo`, using `RotorSpotify.clock`); it comes first, so a long artist name is what ends with an ellipsis.
- **Selecting a song** in a top tracks list or in Recently Played plays it on its own, as a song from Search does (the row's `onSelect` is `SpotifyMenus.trackRow`'s). If the play fails, the list stays and the error shows in the error bar. Song rows have no chevron, as elsewhere. A top list has no Spotify context, and Rotor doesn't know where a recently played song sits in the playlist or album it played from, which `PlayRequest.inContext` needs (see [Playback](../playback.md#playing-a-selection)), so both play the song alone.
- **Selecting an artist** in a top artists list opens their albums, then the songs, as in Music → Artists (the row opens what `SpotifyMenus.artistRow`'s does, titled with the artist's name).
- **Holding the center button** on a song in Top Tracks or Recently Played opens its [library options](library-options.md).
- **Loading.** The lists are `CachedListSource`s, so they page, show errors and wait out the retry gap like the library lists, and a login that ended switches the menus to logged out. Top lists are kept in the `LibraryCache` for the session, by type and range. Recently Played is never kept: each time it opens, `LibraryCache.uncached` makes a new list that loads again, so it's always current, and logging out or in still stops it.

## Tests

- `test/stats/stats_menu_test.dart` drives the Stats menus with a fake `SpotifyStats` and `SpotifyAuth`: logging in from the Log in row, the ranked lists and recently played times, what selecting a song plays (on a `FakePlayback`), a failed play staying on the list, a top artist opening their albums, paging, errors and the retry gap, caching, and a lost login, with golden images of a top tracks list, Recently Played and the logged-out row (`test/stats/goldens/`). `test/spotify/spotify_stats_test.dart` checks the Web API requests and parsing against made-up JSON fixtures.
