# Lists

## List data

A `ListSpec` either holds fixed `items` (`ListSpec.new`) or a function that makes a `ListSource` (`ListSpec.source`). The function gets the list screen's `BuildContext`, so it can find what it needs above the screen, such as the `SpotifyScope`; in the const `MenuTree` it's a static function.

- A `ListSource` is a `ValueListenable<ListRows>`. `ListRows` holds the rows loaded so far, whether more are loading, and, if loading failed, the error and an optional `errorMessage` for the user (such as "This playlist can't be opened"). A short list can also have a `note`: text below the rows that wraps, such as why a screen asks something, drawn smaller if it's too long for the space. It shows only while there's room below the rows.
- The list screen makes the source when it opens, listens to it, and disposes it when it closes. A route keeps its spec; if the screen gets a new spec anyway (a hot reload after editing `MenuTree`), it disposes the old source and starts over with a new one.
- As the highlight moves, the screen calls `request(count)` with the highlight's index plus a screenful, so a source can load a page at a time, only as far as the user scrolls.
- Fixed items use `StaticListSource`, which leaves out hidden items.

The rules a source follows:

- Its rows never include hidden items.
- When loading fails, it sets `error` and clears `isLoading`, keeping the rows it had.
- A `request` after an error, for more rows than it has, tries again, unless trying again can't help (such as a playlist Spotify won't share). The screen never asks after an error by itself: a turn past the last row retries, once per `ListRows` value, and so does the center button on a list with no rows.
- It may ignore requests for a short while after a failure, so a list that fails fast doesn't send a request on every step (the Spotify lists wait 2 seconds). A source that ignores a retry gives the screen a new value with the same rows and notifies its listeners, so a later turn can try again.
- It may notify its listeners at any time, including from inside `request`.

What the screen shows:

- **Loading the first rows:** a "Loading…" line in the first row's place, as on every list, until the first rows arrive. Steps and the center button do nothing.
- **Loading more:** the rows so far, then a "Loading…" line, scrolled into view along with the last row when it's highlighted. A turn past the last loaded row asks the source for more and doesn't tick, since the highlight didn't move. Once the rows arrive, the next turn moves on. The screen asks for a screenful ahead, so this is rare.
- **Failed with no rows:** the `errorMessage` centered on the screen, or "Couldn't load this list" if there's none. If trying again can help, "Press the center button to try again." shows below it, and the center button does; so does a turn. A press that the source ignores, as it failed moments ago, shows "Loading…" for 400 ms (`RetryOffer`), so it doesn't seem lost. A screen reader reads both lines as the wheel's value. `offersRetry` (`lib/src/spotify/spotify_retry.dart`) decides by the error's type: it isn't offered after a 401, 403 or 404, without Premium, for a playlist Spotify won't share, or once the login ended. After a rate limit or a used-up quota, the hint shows once the wait Spotify asks for is over.
- **Failed after some rows:** those rows stay, followed by the message on its own line, which can't be highlighted and comes into view with the last row. A turn past the last row retries once; if loading fails again, the next turn past the end retries once more. The center button still selects the highlighted row.
- **An empty list:** nothing, or the list's empty message (`ListRows.emptyMessage`) centered on the screen, such as History's or Speakers'. Steps and the center button do nothing.

## List screen

`ListScreen` (`lib/src/screens/list_screen.dart`) shows:

- the title bar with the spec's title
- one row per item, `listRowHeight` tall (taller with Large Text, see [Feedback and settings](../feedback-and-settings.md#large-text)), with the title on the left in `listTextStyle`, and the detail text in `listDetailTextStyle` and the chevron on the right. The detail can take up to 45% of the row's width (`ListRow.detailMaxFraction`), or all the space the title and its badge leave free when that's more; past that, it ends with an ellipsis. In a row whose title comes first (`ListItem.titleFirst`), a detail longer than 25% of the row's width (`ListRow.detailMinFraction`) gets only what the title leaves free, and is left out when that's less than those 25%. A title or detail is drawn in the direction of its first letter (`directionOf` in `lib/src/theme/text_direction.dart`), as the title bar's title is, so mixed text reads in its own order and text from right to left is cut at its left end, where it stops; it keeps its place in the row. A setting's row shows the value's shorter name, if it has one, when the full one doesn't fit (`ChoiceSetting.shortLabelIn`); a screen reader still hears the full one. A row whose title and detail are a label and its value, as in Get Info (`ListItem.shrinksToFit`), draws both smaller instead, down to 70% (`ListRow.minTextScale`), so both show whole on a narrow phone
- on an explicit song (`ListItem.explicit`, from the Web API's `explicit`), a small "E" badge right after the title, as iTunes marks one, so explicit and clean versions tell apart (`ExplicitBadge`): a rounded square 11 pt on a side at the Classic row height in the detail text's color, with the "E" cut out in the screen's background, growing with the row height under Large Text. A long title ellipsizes before the badge, so it always shows. On the highlighted row it's in `selectionForegroundColor`, with the "E" in the selection color. A screen reader hears "Explicit" after the title (`ListItem.explicitLabel`), both in the wheel's value and on the row. Song rows in the library, Search and Stats have it; a play History saved without the mark reads as not explicit
- the highlighted row filled with `selectionGradient`, its title in `listSelectedTextStyle`, and its detail, chevron and check mark in `selectionForegroundColor`
- on the chosen row of a set of choices (`ListItem.isCurrentChoice`: a `checked` row, or a `chooses` row while its value is current), a drawn check mark (`CheckMarkPainter`) in the chevron's place, never a font glyph: a short and a long stroke, 9 x 7 pt at the Classic row height, in a box `ListRow.chevronWidth` wide; both grow with the row height under Large Text, so the check always fits. A screen reader hears the row as checked. When the rows first arrive, the highlight starts on that row, as on the iPod, so pressing the center button right away keeps the choice

- on a row that starts playback (`ListItem.startsPlayback`), a drawn play marker (`PlayMarkerPainter`) in the chevron's place: a filled, right-pointing triangle, 6 x 8 pt at the Classic row height, with its tip 7 pt from the right edge where the chevron's tip is (`ChevronPainter.tipInset`), so markers and chevrons line up at every text size, in the same color as the chevron and check mark (the row's text color, or `selectionForegroundColor` when highlighted), and growing with the row height under Large Text like the check. A screen reader hears "Plays" after the row's title (`ListItem.playsHint`), both in the wheel's value and as the row's hint

### Play markers

The rule: a row gets a play marker when selecting it starts playback right away, in a list whose other rows open lists, so it looks like a menu row but plays. Today that's:

- Shuffle Songs on the main menu, and on its logged-out screen once logged in
- a followed playlist whose songs Spotify won't share, in Playlists and in search results, which plays as a whole (`SpotifyMenus.unreadablePlaylist`)

Song and episode rows never get one, in any list (an album, a playlist, Songs, search results, Stats): every row of a song list plays, so a marker on each would add noise and say nothing. Rows that act in place without playing, such as Log In, a toggle, or a choice, keep their own ending (nothing, On/Off, or a check). A row that starts playback opens no screen and never has a chevron or a check mark as well; `ListItem` asserts it. A new row that plays from a menu sets `startsPlayback: true`.

Scrolling:

- The list shows only whole rows. The space left below the last row that fits stays empty, so the screen's height doesn't have to be a multiple of the row height. The rows also keep the screen's corner radius (`RotorTheme.screenRadius`) clear below the last one (`ListScreen.rowsThatFit`), so the rounded corners never cut into a highlighted last row, with any text size. Where the space left over is already that large, the same rows show as before. The search screen does the same when the keyboard is down.
- When the highlight would leave the screen, the list jumps by whole rows just far enough to keep it fully visible, as the hardware does.
- When the row height changes, such as when Large Text is turned on or off, the row that was at the top stays at the top, whole.
- Touch scrolling is off; the wheel drives the list.
- The highlight stays where it was while another screen is on top, so going back returns to the same row.

Art panel: the highlighted row's image, or in menus the cover of what's playing, beside the rows. See [Device layout](../device-layout.md#art-panel).

`EmptyScreen` shows only the title bar.

## Tests

- `test/screens/play_marker_test.dart` checks the play marker: only Shuffle Songs on the main menu has one, its color with and without the highlight, its size and box, its tip lined up with the chevrons', what a screen reader hears, the assert, and that it grows with Large Text. `test/library/` checks it on a playlist Spotify won't share and on Shuffle Songs after logging in.
- `test/screens/explicit_badge_test.dart` checks the explicit badge: which rows have it, its colors with and without the highlight, what a screen reader hears, and that a long title ends before it on a narrow phone, with Large Text too.
- `test/screens/list_screen_test.dart` checks scrolling a long list, acceleration (fast and slow spins, stopping at either end, which lists accelerate, the main menu, screen reader adjustments, and a list loaded in pages), `test/screens/letter_overlay_test.dart` checks the letter on a fast spin (when it shows and when it doesn't, "#", fading, and Songs in each order), async sources, the art panel and the rows, and has golden images of the Music menu and of a long list scrolled down (`test/screens/goldens/`). Golden images are made on Linux only; see [Device layout](../device-layout.md#golden-images).
