# Stats

Main → Stats (`StatsMenu` in `lib/src/stats/stats_menu.dart`) is built like the Spotify library menus, on the same `RotorSpotify`, which also holds the `SpotifyStats` (see [Spotify stats](../../README.md#spotify-stats)).

- **Logged out:** Stats shows the "Log in to Spotify" row (`SpotifyMenus.loginGate`), as Music does.
- **Stats:** Top Tracks, Top Artists, Recently Played and Charts.
- **Top Tracks** and **Top Artists:** 4 Weeks, 6 Months and 1 Year (the `SpotifyTimeRange` labels; 1 Year is Spotify's long-term range, about the last year of data), each a ranked list. Rows start with the rank (`1. Title`); song rows show the artists on the right.
- **Recently Played:** the last songs, newest first, with how long ago each played on the right: "Now", "5m ago", "2h ago", "3d ago" or "2w ago" (`StatsMenu.timeAgo`, using `RotorSpotify.clock`).
- **Selecting a song** in a top tracks list or in Recently Played plays it on its own, as a song from Search does (the row's `onSelect` is `SpotifyMenus.trackRow`'s). If the play fails, the list stays and the error shows in the error bar. Song rows have no chevron, as elsewhere. A top list has no Spotify context, and Rotor doesn't know where a recently played song sits in the playlist or album it played from, which `PlayRequest.inContext` needs (see [Playback](../playback.md#playing-a-selection)), so both play the song alone.
- **Selecting an artist** in a top artists list opens their albums, then the songs, as in Music → Artists (the row opens what `SpotifyMenus.artistRow`'s does, titled with the artist's name).
- **Holding the center button** on a song in Top Tracks or Recently Played opens its [library options](library-options.md).
- **Loading.** The lists are `CachedListSource`s, so they page, show errors and wait out the retry gap like the library lists, and a login that ended switches the menus to logged out. Top lists are kept in the `LibraryCache` for the session, by type and range. Recently Played is never kept: each time it opens, `LibraryCache.uncached` makes a new list that loads again, so it's always current, and logging out or in still stops it.

## Charts

Stats → Charts (`StatsCharts` in `lib/src/stats/charts/stats_charts.dart`) lists the charts; selecting one opens it full screen (`ChartSpec`, shown by `ChartScreen`).

- **The screen.** The title bar has the chart's name. Below it, a line has the period on the left (the time range, or the chart's fixed span) and the chart's place on the right ("2 of 7"). The chart fills the middle, and a caption at the bottom gives the highlighted bar's exact value, such as "Mostly 2010s: 11 of 20 songs".
- **The wheel** moves to the previous or next chart, with a tick; a step past the first or last does nothing and doesn't tick. **The center button** moves a chart that uses a time range to the next one, 4 Weeks, 6 Months, 1 Year and back to 4 Weeks, with a tick. The range stays as the wheel moves between charts, so turning through them compares one period, and pressing the center button on one chart compares periods. On a chart with a fixed span, it does nothing. **MENU** goes back to the list.
- **The look** follows the progress bar: every bar sits on the progress bar's track. The highlighted bar is filled like the progress bar and the others with the theme's `chartBarGradient`. A ranking's longest bar is full, unless the chart sets a `scale`, such as 1 for shares of a whole. Bars are sized to whole points, so their edges stay crisp. The value of the highlighted bar is always in the caption, rather than picked with the wheel, since the wheel moves between charts. Ranking charts also show each bar's value beside it.
- **Text size.** Like the list rows, the chart's text ignores the phone's text size (`TextScaler.noScaling`) and follows Large Text through the theme. A caption that starts with a name, such as Top Albums' album, cuts the name with an ellipsis so the value after it shows in full; other captions shrink to fit.
- **Shares** shown as percentages add up to 100%: the second part of a split bar, and Artist Share's Other bar, are the rest of 100%.
- **Screen readers** read the chart as one label: the chart, the period, every bar's label and value, and the caption (`ChartData.semanticsLabel`). The period line and the caption aren't read on their own, so they're read once. The wheel's value is the chart's name, with the next and previous charts' names.
- **Loading, empty and errors.** While the data loads, the chart shows "Loading…". A chart with nothing to show, or a failed load, shows its message in place of the chart, without a caption. Opening a chart again after a failure asks the failed lists to load again, unless trying again can't help; within a list's retry gap, the request is ignored. Without Spotify, it says it isn't logged in.

The charts, all from lists Rotor already loads:

| Chart | Range | Data |
|-------|-------|------|
| Top Albums | 4 Weeks / 6 Months / 1 Year | Up to six albums with the most top songs, with each album's number of songs. |
| Musical Age | 4 Weeks / 6 Months / 1 Year | The release decades of the top songs, from their albums' release dates, as columns from the earliest decade to the latest. Decades before the last seven share an "Older" column. |
| Artist Share | 4 Weeks / 6 Months / 1 Year | How the top songs spread over their first credited artists: the five with the most songs, then "Other". A full bar is 100%. |
| Song Lengths | 4 Weeks / 6 Months / 1 Year | The top songs in columns of a minute, from under 2 to 6 and over, with the longest song's length in the caption. |
| Explicit | 4 Weeks / 6 Months / 1 Year | The share of the top songs Spotify marks explicit. |
| Fresh vs Familiar | 4 Weeks vs 1 Year | The share of the 4-week top songs that aren't among the 1-year top songs. |
| Library Growth | Last 12 Months | Liked songs saved in each of the last 12 months, by their `added_at`, in local time. |

The top list charts cover the first page of each top list, ranks 1 to 50 (`StatsCharts.sample`), loading pages until one reaches rank 50. Pages loaded later by scrolling a top list are left out, so a chart doesn't change with how far the list was scrolled. There's no genre chart: Spotify still documents `genres` on artist objects, but sends it empty to this app. Library Growth loads Liked Songs a page at a time until a page reaches back past the first month.

**Data.** Each chart's data is a pure function in `ChartMath` (`lib/src/stats/charts/chart_math.dart`) that returns a `ChartData`: the style (`bars`, `columns` or `split`), the bars, the highlighted bar and the caption. A `ChartSource` loads the `CachedList`s the chart needs from the `LibraryCache`, so the lists are shared with the Stats and library menus and kept for the session, and works the data out once they've loaded enough. To add a chart, add a `StatsChart` to `StatsCharts.all` with its title, an optional fixed span, and a source built from a `ChartMath` function.

## Tests

- `test/stats/stats_menu_test.dart` drives the Stats menus with a fake `SpotifyStats` and `SpotifyAuth`: logging in from the Log in row, the ranked lists and recently played times, what selecting a song plays (on a `FakePlayback`), a failed play staying on the list, a top artist opening their albums, paging, errors and the retry gap, caching, and a lost login, with golden images of a top tracks list, Recently Played and the logged-out row (`test/stats/goldens/`). `test/stats/charts/chart_math_test.dart` checks each chart's data on made-up songs and artists, and `chart_screen_test.dart` drives the Charts list and chart screen: the wheel between charts and its ticks, the center button's ranges, MENU, each chart's caption, Library Growth's paging, the first-page sample, a long caption name, Large Text on a narrow phone, empty charts, errors and retrying, no Spotify and the screen reader label, with golden images of Top Albums, Musical Age and Fresh vs Familiar (`test/stats/charts/goldens/`). `test/spotify/spotify_stats_test.dart` checks the Web API requests and parsing against made-up JSON fixtures.
