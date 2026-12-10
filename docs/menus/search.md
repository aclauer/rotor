# Search

Music → Search opens `SearchScreen` (`lib/src/search/search_screen.dart`) on its own `SearchRoute`, with the same slide as other screens (`ScreenRoute.slide`). It uses the phone keyboard (an owner decision, though the classic iPod had none), so it's the one screen with a text field: a rounded field with a magnifier and a "Search" placeholder, in the list's text styles, below the title bar.

**Typing.** The field has focus when the screen opens, so the keyboard comes up. A search starts once typing pauses for 350 ms (`SearchScreen.debounce`), with at least 2 characters after trimming (`minQueryLength`). Shorter text clears the results at once. The keyboard's Search key searches without waiting and hides the keyboard; on the same query, such as after an error, it tries again (subject to the retry gap). While an input method composes, such as for Chinese or Japanese, nothing is searched until the text is committed.

**Results.** One row per kind that has results, in the order Songs, Albums, Artists, Playlists, with the count on the right: what loaded so far, with a `+` while Spotify has more pages ("10+"), since Spotify's totals for a search are estimates. Each kind loads a full page of rows (`SearchQueryResults.firstRows`, 10) before it's counted: when Rotor skips some of a page's entries, such as songs that can't play or the null entries Spotify sends among playlists, it tops the rows up from the next pages, at most `SearchQueryResults.topUpPages` (3) of them, so a kind whose entries are mostly skipped costs a bounded number of requests. While a kind is topped up, its row has no count and "Loading…" shows below the rows, so it never shows a short count such as "9+" on the way; once the top-up ends short of a page, the row counts what loaded, with a `+` while there are more. Its own list screen pages on as usual (`CachedList.request` takes an optional `maxPages`, which a request without one lifts). A kind has more pages while Spotify links a next page or counts more results than its offset so far, even when every entry on a page was skipped; it ends on an empty page or at the largest offset Spotify accepts. Each page moves Spotify's offset by its limit, as Spotify's own `next` link does, so a page Spotify sends short skips nothing. Kinds with no results are left out; a search with none says "No results". A screen reader reads each row with its count ("Songs, 10+"), and the field as one text field labeled "Search". While searching, "Loading…" shows below the rows; an error shows its message there, and a turn past the last row retries, once per error, as on list screens.

A row per kind, rather than one list with section headers, because:

- the four rows fit above the keyboard on every phone, so the results are visible while typing;
- each kind opens as an ordinary list screen, which already pages, scrolls and handles errors;
- it's how the classic iPod's menus are built: a row opens a list.

**Opening results.** A row opens a `ListScreen` of every result of its kind, loaded 10 at a time as the highlight moves. The rows are the library's (`SpotifyMenus.trackRow`, `albumRow`, `artistRow` and `playlistRow`): an album opens its songs, an artist their albums, and a playlist its songs if it's the user's own or collaborative, or else, through `SpotifyMenus.unreadablePlaylist` as in Playlists, it plays as a whole. Selecting a song plays the song results loaded so far in order from it (`SpotifyMenus.playInList`; see [Playback](../playback.md#playing-a-list-of-tracks)).

**The wheel and the keyboard.** The device layout doesn't move for the keyboard. On a phone, the keyboard covers the wheel and at most the bottom few points of the screen:

- The wheel still drives the screen while the field has focus: turning moves the highlight and hides the keyboard, since a turn means the user is done typing and the keyboard covers the wheel. Tapping the field brings the keyboard back, keeping the results and the highlight.
- The center button opens the highlighted row, also with the keyboard up.
- MENU first hides the keyboard (a `PopScope` that allows popping only while the keyboard is down), then goes back. On Android the back gesture hides it too (the keyboard handles it), leaving the field focused; tapping the field brings the keyboard back.
- The keyboard counts as up when the field has focus and the keyboard takes space at the bottom of the window. With a hardware keyboard, or an iPad's floating or split keyboard, which take none, MENU goes straight back, which closes the keyboard anyway.
- The keyboard never covers the rows: the screen measures how much of its rows' box the keyboard covers and shows only the whole rows above it, scrolling to keep the highlight in view.

The trade-off: while typing, the wheel is under the keyboard, so the user reaches it after hiding the keyboard with the Search key or by going back.

**Logged out**, the field is hidden and the screen shows "Log in to Spotify", through the same `SpotifyMenus.loginGate` as Music.

**Data.** `SearchResultsSource` (`lib/src/search/search_source.dart`) shows the rows for the current query. `SearchCache` (`lib/src/search/search_cache.dart`), held by `RotorSpotify.searches`, keeps the 20 most recent queries in memory, by their text ignoring case and extra spaces, so typing a query again or going back to it doesn't search again. Each query's `SearchQueryResults` holds a `CachedList` per kind: the four share one request for their first pages, and each loads its own later pages, with the same retry gap, rate-limit wait and cancelling as the library lists. A query dropped from the cache isn't cancelled, since a screen may still show it. Logging in or out clears and cancels every search. A failed login (`SpotifyAuthException`, `SpotifyApiUnauthorized`) rechecks the login, as the library does.

## Tests

- `test/search/` checks search on a fake catalog (`fake_search.dart`) with fake time: the debounce, the minimum length, the Search key, the rows and counts, paging, pages whose results are mostly skipped and the cap on topping them up, opening each kind, errors and retries, the cache, logging out, and the wheel, MENU, back gesture and keyboard together, including that the keyboard never covers the rows, and that typing and the keyboard keep the screen lit with a backlight timer. It has golden images of the results and of Songs (`test/search/goldens/`). `test/spotify/spotify_search_test.dart` checks the requests and parsing of `GET /search`.
