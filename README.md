# Rotor

A click-wheel music player for iOS and Android that plays your Spotify library.

## Requirements

- Flutter (stable), at the version pinned in `pubspec.yaml`
- Xcode with the iOS platform installed, for iOS builds (iOS 17.0 or later). The first iOS build fetches Spotify's iOS SDK from GitHub through Swift Package Manager (see [Spotify playback](#spotify-playback)).
- Android SDK, for Android builds (Android 8.0, API 26, or later)

## Build and run

```sh
flutter pub get
flutter run
```

## Build variants

Rotor has two flavors that install side by side as separate apps, so test builds never replace the everyday app.

| Flavor | App name | Bundle ID / application ID | Login callback |
|---|---|---|---|
| `dev` (default) | Rotor Dev | `com.andrewlauer.rotor.dev` | `rotor-dev://callback` |
| `prod` | Rotor | `com.andrewlauer.rotor` | `rotor://callback` |

`dev` is the default (`default-flavor` in `pubspec.yaml`), so `flutter run` and `flutter build` without `--flavor` make Rotor Dev. Pass `--flavor prod` for Rotor.

```sh
flutter run                    # Rotor Dev
flutter run --flavor prod      # Rotor
flutter build ios --simulator --flavor dev
flutter build apk --debug --flavor prod
```

Where the flavors are defined:

- iOS: the `dev` and `prod` schemes use the `*-dev` and `*-prod` build configurations. `ios/Flutter/Dev.xcconfig` and `ios/Flutter/Prod.xcconfig` set the bundle ID, the app name and the URL scheme (`APP_URL_SCHEME`, registered in `Info.plist` under `CFBundleURLTypes`).
- Android: the `dev` and `prod` product flavors in `android/app/build.gradle.kts` set the application ID, the app name and the URL scheme (the `appUrlScheme` manifest placeholder, used by the login callback activity in `AndroidManifest.xml`).
- Dart: `SpotifyConfig.callbackSchemeFor` in `lib/src/spotify/spotify_config.dart` picks the scheme from `appFlavor`. A build without a known flavor uses `rotor`. Keep it in sync with the iOS and Android settings.

Things to know:

- Each flavor has its own URL scheme, so with both apps installed the login callback and the Spotify app's return to Rotor open the app that started them.
- `flutter test` also runs with the default flavor, so `appFlavor` is `dev` in tests. Tests that depend on the redirect pass one to `SpotifyAuthService` (`redirectUri`). `test/spotify/spotify_config_test.dart` checks that the iOS and Android schemes match the Dart ones.
- Flutter's iOS deep linking is off (`FlutterDeepLinkingEnabled` is `false` in `Info.plist`), so opening a `rotor://` or `rotor-dev://` link never pushes it as a route. The scheme is only for callbacks (the login, and the Spotify app's return to Rotor); plugins, and Rotor's Spotify bridge, still receive the URL.
- Flutter's project migrations only update `Runner.xcscheme`, so after a Flutter upgrade, check the `dev` and `prod` schemes by hand (compare them with the scheme from a fresh `flutter create`).
- There is no CocoaPods `Podfile`; plugins come in through Swift Package Manager. If a `Podfile` is ever added, map all six configurations in its `project 'Runner', {...}` block (`Debug-dev` and `Debug-prod` to `:debug`; `Profile-*` and `Release-*` to `:release`), and give each configuration its own target xcconfig (for example `Flutter/Debug-dev.xcconfig`) that includes its Pods file, because an xcconfig `#include` can't use a variable. CocoaPods lowercases configuration names in its file names, for example `Pods-Runner.debug-dev.xcconfig`. Without this, the pods' build settings are left out; `pod install` only prints a warning.

### On an iPhone

No signing team is committed. Pass yours through environment variables; a free Apple ID's Personal Team works, and Xcode registers each bundle ID the first time it is built:

```sh
export FLUTTER_XCODE_DEVELOPMENT_TEAM=<your team ID>
export FLUTTER_XCODE_CODE_SIGN_STYLE=Automatic

flutter build ios --release --flavor dev     # or --flavor prod
xcrun devicectl device install app --device <device ID> build/ios/iphoneos/Runner.app
```

Both flavors build to `build/ios/iphoneos/Runner.app`, so install right after each build. `xcrun devicectl list devices` shows the device ID. `xcrun devicectl device install app` updates the app in place; `flutter install` uninstalls it first. For a debug session on the phone, use `flutter run -d <device ID>` (add `--flavor prod` for Rotor).

### On an Android phone

```sh
flutter build apk --release --flavor dev
adb install -r build/app/outputs/flutter-apk/app-dev-release.apk

flutter build apk --release --flavor prod
adb install -r build/app/outputs/flutter-apk/app-prod-release.apk
```

## Checks

```sh
dart format .
flutter analyze
flutter test
```

`tool/e2e.sh` runs the app end to end in the iOS Simulator, against a made-up Spotify (see [End-to-end tests](docs/end-to-end-tests.md)).

## Theming

Every color, gradient, font and size comes from a `RotorTheme` (`lib/src/theme/rotor_theme.dart`). `RotorApp` provides it to the widget tree, and widgets read it with `RotorTheme.of(context)` instead of hard-coding values. `RotorTheme.classic` is the default. Make a variant with `copyWith`. With the Large Text setting on, the app provides `theme.largeText()` instead (see [Feedback and settings](docs/feedback-and-settings.md#large-text)).

## Device layout

The device (body, screen and click wheel) is placed by a `DeviceLayout` (`lib/src/device/device_layout.dart`), the same way the theme sets its look. `RotorApp` provides `DeviceLayout.classic` by default. See [Device layout](docs/device-layout.md).

## Menus

The screens are routes on one `Navigator` inside the device, and the click wheel drives them: turning moves the highlight, the center button opens the highlighted item, and MENU or the Android back gesture goes back. The menus are data (`MenuTree` in `lib/src/menu/menu_tree.dart`), and list rows can come from any `ListSource`. See [Menus and navigation](docs/menus/index.md). Music and Podcasts show the Spotify library once logged in; logged out, they offer "Log in to Spotify", and Settings → Spotify logs in and out (see [Spotify library menus](docs/menus/library.md)). Music → Search searches Spotify with the phone keyboard (see [Search](docs/menus/search.md)).

## Click sound and settings

Each wheel step that moves plays a haptic tick and a soft click, which mixes with Spotify's audio without pausing or ducking it. Settings → Haptics and Click Sound turn them off, and the choices persist across launches. Settings → Speakers chooses which Spotify Connect device plays. The click is synthesized by `tool/click_sound.dart`. See [Feedback and settings](docs/feedback-and-settings.md).

## Spotify login

Rotor signs in with Spotify's Authorization Code flow with PKCE (`lib/src/spotify/`). It never uses a client secret. The sign-in page opens in the system auth session (`ASWebAuthenticationSession` on iOS, Custom Tabs on Android), Spotify redirects to the flavor's callback (`rotor-dev://callback` in Rotor Dev, `rotor://callback` in Rotor), and the tokens are kept in the iOS Keychain (on Android, encrypted with a Keystore key) and refreshed automatically.

The Client ID from the Spotify developer dashboard is passed at build time and is never committed. Put it in a file named `dart_defines.json` in the repo root (any `dart_defines*.json` file is git-ignored):

```json
{"SPOTIFY_CLIENT_ID": "your-client-id"}
```

and build with `--dart-define-from-file=dart_defines.json`, or pass it directly with `--dart-define=SPOTIFY_CLIENT_ID=your-client-id`. Without it, login fails with an error saying the Client ID is missing.

In the dashboard app, add both redirect URIs, `rotor-dev://callback` for Rotor Dev and `rotor://callback` for Rotor, and both bundle IDs or package names, `com.andrewlauer.rotor.dev` and `com.andrewlauer.rotor` (see [Build variants](#build-variants)). A login whose redirect URI isn't in the dashboard fails on Spotify's page with "Invalid redirect URI".

The app itself logs in from Music, Podcasts or Settings → Spotify, so build it with the Client ID too:

```sh
flutter run --dart-define-from-file=dart_defines.json
```

To try only the login on a device, run the debug entry point:

```sh
flutter run -t lib/main_spotify_login.dart --dart-define-from-file=dart_defines.json
```

## Spotify library

`SpotifyLibrary` (`lib/src/spotify/spotify_library.dart`) loads the user's playlists and their items, liked songs, saved albums and their tracks, followed artists and their albums, and saved podcasts and their episodes from the Spotify Web API. `SpotifyWebLibrary` is the real implementation, built on `SpotifyWebApi` (`lib/src/spotify/spotify_web_api.dart`), which:

- gets the access token from `SpotifyAuth`, and after a 401 refreshes it and retries once
- waits for `Retry-After` (seconds or an HTTP date) after a 429 and retries, up to twice and only for waits of 30 seconds or less
- doesn't retry a 429 whose body says the app's quota is used up (`"reason": "QUOTA_EXCEEDED"`, since July 2026), and throws `SpotifyQuotaExceeded` at once
- throws `SpotifyApiForbidden` for a 403, with the `reason` from its body (such as `PREMIUM_REQUIRED`) if it has one
- fails after 15 seconds, and reports failures as `SpotifyApiException`s (`lib/src/spotify/spotify_api_exception.dart`)
- only sends the token to `https://api.spotify.com/v1/`

Every call returns the first `SpotifyPage` of up to 50 items; `page.next()` loads the following page only when it's needed (calls made while it loads share one request), and `page.andFollowing()` streams every page. Paging stops at a link to a page already loaded. `SpotifyLibrary` caches nothing; the menus keep what they load for the app session (see [Spotify library menus](docs/menus/library.md)). The models (`lib/src/spotify/spotify_models.dart`) are immutable and hold only what menus and Now Playing need. Null items, local files and unplayable tracks are skipped and counted in `page.skipped` (by reason in `page.skippedByReason`), while `page.total` is Spotify's own count. Track lists are requested with `market=from_token`, because Spotify only says whether a track can play when a market is given. `GET /me/albums` sends each album with the first page of its tracks. Spotify doesn't promise to say there whether each track can play, so `savedAlbums` keeps them only when every track has `is_playable` or `restrictions` (or is a local file), and an album that came with tracks is a `SpotifySavedAlbum` whose `firstTracks` page loads the rest through `next()` (adding the market if Spotify's link leaves it out). `albumTracks` always requests the tracks, for albums from anywhere.

Endpoints used: `GET /me/playlists`, `GET /playlists/{id}/items`, `GET /me/tracks`, `GET /me/albums`, `GET /albums/{id}/tracks`, `GET /me/following?type=artist`, `GET /artists/{id}/albums` (albums, singles and compilations, at most 10 per page), `GET /me/shows` and `GET /shows/{id}/episodes`. Episodes carry the user's `resume_point` (`SpotifyTrack.resumePoint`: whether it was played to the end, and where the user left off), which Spotify sends only with the `user-read-playback-position` scope. Spotify only returns the items of playlists the user owns or collaborates on: `SpotifyPlaylist.itemsReadableBy(userId)` tells them apart, and for other playlists `playlistTracks` throws `SpotifyPlaylistNotReadable`. Any other 403 is a `SpotifyApiForbidden`; for an app in development mode, it usually means the account isn't on the app's user list in the dashboard.

Adding songs and albums to the library and removing them uses the library endpoints Spotify introduced in 2026, which take Spotify URIs (`uris=spotify:track:…`) rather than IDs: `GET /me/library/contains` (`isInLibrary`, answered with one flag per URI), `PUT /me/library` (`addToLibrary`) and `DELETE /me/library` (`removeFromLibrary`). `SpotifyWebLibrary` sends the changes through `SpotifyWebApi.send`, and reads the check's JSON array with `SpotifyWebApi.getJsonValue`, which returns any JSON value rather than only an object. Changing the library needs the `user-library-modify` scope; a login from before Rotor asked for it gets a 403 there, which `SpotifyWebLibrary` throws as `SpotifyPermissionMissing`, and the app asks to log in again (see [Library options](docs/menus/library-options.md)).

`SpotifyWebSearch` (`lib/src/spotify/spotify_search.dart`) searches the catalog with `GET /search`: one request for the first page of songs, albums, artists and playlists, then each kind's later pages by offset, for that kind only. Spotify returns at most 10 results per kind per page (since 2026) and accepts offsets up to 1000, so paging stops there. It also uses `market=from_token`, and skips the null entries Spotify sends among playlists.

Once logged in, the login debug entry point (`lib/main_spotify_login.dart`) shows each category's count and first few names, and can page through every liked song.

## Spotify stats

`SpotifyStats` (`lib/src/spotify/spotify_stats.dart`) loads the user's top tracks and top artists for about 4 weeks, 6 months and 1 year (`GET /me/top/{tracks|artists}` with `time_range=short_term|medium_term|long_term`), and the recently played songs (`GET /me/player/recently-played`). `SpotifyWebStats` is built on the same `SpotifyWebApi`, so it shares its token refresh, rate-limit retries and errors.

- The menus call the long-term range "1 Year", since Spotify describes it as about the last year of data, including new data as it comes in.
- Top lists load 50 at a time with Spotify's `next` link. Each item is a `SpotifyRanked`, which keeps its place in Spotify's ranking (from the page's `offset`), so a skipped entry or a short page doesn't shift the ranks after it.
- Recently Played is one request: Spotify keeps only the last 50 plays, and no podcast episodes. Each `SpotifyPlay` has the track, when it was played, and the context it played from, if any. With `after`, only the plays after that time are returned, which the listening history uses to add new plays.
- The charts read fields the menus don't show: a track's `explicit`, and when a liked song was saved (`added_at`, as `SpotifyTrack.addedAt`).

The app shows them under Main → Stats, with charts under Stats → Charts; see [Stats](docs/menus/stats.md).

## Spotify playback

Songs play in Rotor itself, through Spotify's Web Playback SDK in a hidden web view, unless Settings → Play in Rotor is off ([Play in Rotor](docs/play-in-rotor.md)). Then, for podcast episodes, and when Rotor can't play, such as offline, it controls the Spotify app through Spotify's App Remote SDK, and Spotify plays the audio. Selecting a song plays it in its playlist or album (liked songs in Liked Songs), selecting a followed playlist plays it as a whole, and the wheel's ⏯ ⏮ ⏭ pause and resume, go back and skip. Once something starts, the Now Playing screen shows the track, its cover and its progress, and the wheel scrubs through it (see [Now Playing](docs/now-playing.md)). It needs a Premium account, and the simulator plays no sound: only a phone can play Spotify's protected audio.

- The UI uses the `Playback` interface (`lib/src/playback/playback.dart`), whose `SpotifyPlayback` connects with the login's own token, or by switching to the Spotify app, which returns to the flavor's callback URI.
- On iOS, a small Swift bridge (`ios/Runner/SpotifyRemoteBridge.swift`) talks to Spotify's official SDK, `SpotifyiOS` 5.0.1, which comes in as a Swift package from `github.com/spotify/ios-sdk`. Nothing from the SDK is committed.
- On Android, there's no App Remote bridge: playing shows "Spotify isn't available on this device."

See [Playback](docs/playback.md).

## Fonts

Rotor bundles [Source Sans 3](https://github.com/adobe-fonts/source-sans) by Adobe, under the SIL Open Font License 1.1 (`assets/fonts/source_sans_3/OFL.txt`). The license is added to the app's license list at startup.

## Docs

- [Click wheel](docs/click-wheel.md): how touches become steps, haptic ticks and button taps
- [Device layout](docs/device-layout.md): how the body, screen and wheel are drawn and scaled to the window
- [Menus and navigation](docs/menus/index.md): the menu tree, the list screen, and how wheel input reaches the screen on top
- [Playback](docs/playback.md): connecting to the Spotify app, playing selections, the wheel's playback buttons and playback errors
- [Web player](docs/web-player.md): Spotify's Web Playback SDK in a hidden web view
- [Playing in Rotor](docs/rotor-playback.md): selections and buttons through the web player
- [The Play in Rotor setting](docs/play-in-rotor.md): which player plays what
- [Feedback and settings](docs/feedback-and-settings.md): the click sound, its audio session, the Settings toggles, Sorting and Speakers
- [Now Playing](docs/now-playing.md): the Now Playing screen, its progress, scrubbing with the wheel, cover art and the Live Activity
- [Home screen widget](docs/home-screen-widget.md): what the widget shows, its buttons, how fresh it stays and how the track gets to it
- [Lyrics](docs/lyrics.md): the lyrics in Now Playing's panel, where they come from, how they're matched and kept, and their timing
- [Up Next](docs/up-next.md): the songs that play next, in Now Playing's panel, how they stay current, and playing one of them
- [Similar songs](docs/similar-songs.md): what follows a song from Search, and what is sent to find it
