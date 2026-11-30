# Rotor

A click-wheel music player for iOS and Android that plays your Spotify library.

## Requirements

- Flutter (stable), at the version pinned in `pubspec.yaml`
- Xcode with the iOS platform installed, for iOS builds (iOS 17.0 or later)
- Android SDK, for Android builds (Android 8.0, API 26, or later)

## Build and run

```sh
flutter pub get
flutter run
```

## Checks

```sh
dart format .
flutter analyze
flutter test
```

## Theming

Every color, gradient, font and size comes from a `RotorTheme` (`lib/src/theme/rotor_theme.dart`). `RotorApp` provides it to the widget tree, and widgets read it with `RotorTheme.of(context)` instead of hard-coding values. `RotorTheme.classic` is the default. Make a variant with `copyWith`.

## Device layout

The device (body, screen and click wheel) is placed by a `DeviceLayout` (`lib/src/device/device_layout.dart`), the same way the theme sets its look. `RotorApp` provides `DeviceLayout.classic` by default. See [Device layout](docs/device-layout.md).

## Spotify login

Rotor signs in with Spotify's Authorization Code flow with PKCE (`lib/src/spotify/`). It never uses a client secret. The sign-in page opens in the system auth session (`ASWebAuthenticationSession` on iOS, Custom Tabs on Android), Spotify redirects to `rotor://callback`, and the tokens are kept in the iOS Keychain (on Android, encrypted with a Keystore key) and refreshed automatically.

The Client ID from the Spotify developer dashboard is passed at build time and is never committed. Put it in a file named `dart_defines.json` in the repo root (any `dart_defines*.json` file is git-ignored):

```json
{"SPOTIFY_CLIENT_ID": "your-client-id"}
```

and build with `--dart-define-from-file=dart_defines.json`, or pass it directly with `--dart-define=SPOTIFY_CLIENT_ID=your-client-id`. Without it, login fails with an error saying the Client ID is missing.

In the dashboard app, add the redirect URI `rotor://callback` and the app's bundle ID or package name.

To try the login on a device, run the debug entry point:

```sh
flutter run -t lib/main_spotify_login.dart --dart-define-from-file=dart_defines.json
```

## Spotify library

`SpotifyLibrary` (`lib/src/spotify/spotify_library.dart`) loads the user's playlists and their items, liked songs, saved albums and their tracks, followed artists and saved podcasts from the Spotify Web API. `SpotifyWebLibrary` is the real implementation, built on `SpotifyWebApi` (`lib/src/spotify/spotify_web_api.dart`), which:

- gets the access token from `SpotifyAuth`, and after a 401 refreshes it and retries once
- waits for `Retry-After` after a 429 and retries, up to twice and only for waits of 30 seconds or less
- fails after 15 seconds, and reports failures as `SpotifyApiException`s (`lib/src/spotify/spotify_api_exception.dart`)
- only sends the token to `https://api.spotify.com/v1/`

Every call returns the first `SpotifyPage` of up to 50 items; `page.next()` loads the following page only when it's needed, and `page.andFollowing()` streams every page. Nothing is cached. The models (`lib/src/spotify/spotify_models.dart`) are immutable and hold only what menus and Now Playing need. Null items, local files and unplayable tracks are skipped and counted in `page.skipped`, while `page.total` is Spotify's own count.

Endpoints used: `GET /me/playlists`, `GET /playlists/{id}/items`, `GET /me/tracks`, `GET /me/albums`, `GET /albums/{id}/tracks`, `GET /me/following?type=artist` and `GET /me/shows`. Spotify only returns the items of playlists the user owns or collaborates on; for other playlists `playlistTracks` throws `SpotifyApiForbidden`.

Once logged in, the login debug entry point (`lib/main_spotify_login.dart`) shows each category's count and first few names, and can page through every liked song.

## Fonts

Rotor bundles [Source Sans 3](https://github.com/adobe-fonts/source-sans) by Adobe, under the SIL Open Font License 1.1 (`assets/fonts/source_sans_3/OFL.txt`). The license is added to the app's license list at startup.

## Docs

- [Click wheel](docs/click-wheel.md): how touches become steps, haptic ticks and button taps
- [Device layout](docs/device-layout.md): how the body, screen and wheel are drawn and scaled to the window
