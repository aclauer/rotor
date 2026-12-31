import 'package:flutter/services.dart' show appFlavor;

/// Build-time settings for talking to Spotify.
///
/// The Client ID is not a secret, but it is never committed. Pass it when
/// building, either directly with `--dart-define=SPOTIFY_CLIENT_ID=<id>` or
/// from a git-ignored JSON file with
/// `--dart-define-from-file=dart_defines.json`
/// (`{"SPOTIFY_CLIENT_ID": "<id>"}`). Rotor uses the
/// Authorization Code flow with PKCE, so no client secret is ever needed.
abstract final class SpotifyConfig {
  /// The Client ID from the Spotify developer dashboard, or an empty string
  /// when the app was built without it.
  static const String clientId = String.fromEnvironment('SPOTIFY_CLIENT_ID');

  /// The redirect URI for this build's flavor, registered in the Spotify
  /// dashboard. See [redirectUriFor].
  static final Uri redirectUri = redirectUriFor(appFlavor);

  /// The URL scheme Spotify redirects to after sign-in for [flavor].
  ///
  /// Rotor Dev (`dev`) uses `rotor-dev` and Rotor (`prod`) uses `rotor`, so
  /// each app gets its own callback when both are installed. No flavor (a
  /// build that doesn't go through the Flutter tool) uses `rotor`, and so
  /// does an unknown flavor in release builds; debug builds assert instead,
  /// so a new flavor doesn't silently share Rotor's scheme. Keep this in sync
  /// with `APP_URL_SCHEME` in `ios/Flutter/*.xcconfig` and `appUrlScheme` in
  /// `android/app/build.gradle.kts` (checked by `spotify_config_test.dart`).
  static String callbackSchemeFor(String? flavor) {
    assert(
      flavor == null || flavor == 'dev' || flavor == 'prod',
      'Add a callback scheme for flavor $flavor',
    );
    return flavor == 'dev' ? 'rotor-dev' : 'rotor';
  }

  /// The redirect URI for [flavor]: `<scheme>://callback`.
  static Uri redirectUriFor(String? flavor) =>
      Uri(scheme: callbackSchemeFor(flavor), host: 'callback');

  /// Where the user signs in.
  static final Uri authorizeEndpoint = Uri.https(
    'accounts.spotify.com',
    '/authorize',
  );

  /// Where codes and refresh tokens are exchanged for access tokens.
  static final Uri tokenEndpoint = Uri.https(
    'accounts.spotify.com',
    '/api/token',
  );

  /// How long a request to Spotify may take before it fails.
  static const Duration requestTimeout = Duration(seconds: 15);

  /// The base of the Spotify Web API.
  static final Uri apiBase = Uri.https('api.spotify.com', '/v1/');
}

/// Every permission Rotor asks for, in one place.
///
/// A login keeps the scopes it was made with, so adding one here changes
/// nothing for existing logins: a feature that needs it asks for a new login
/// (`PermissionPrompt`).
abstract final class SpotifyScopes {
  static const List<String> all = <String>[
    // Saved songs, albums and podcasts.
    'user-library-read',
    // Adding songs and albums to the library and removing them.
    'user-library-modify',
    // Where the user stopped in podcast episodes, to resume there.
    'user-read-playback-position',
    // Playlists, including private and collaborative ones.
    'playlist-read-private',
    'playlist-read-collaborative',
    // Followed artists.
    'user-follow-read',
    // Top artists and tracks.
    'user-top-read',
    // Recently played tracks.
    'user-read-recently-played',
    // Playback state and control.
    'user-read-playback-state',
    'user-modify-playback-state',
    'user-read-currently-playing',
    // Controlling the Spotify app through the App Remote SDK.
    'app-remote-control',
    // The subscription level (`product` in `GET /v1/me`), to check for
    // Premium before using App Remote. The display name needs no scope.
    'user-read-private',
    // Playing through Spotify's Web Playback SDK, which also requires the
    // email and `user-read-private` scopes. Rotor doesn't read the email.
    'streaming',
    'user-read-email',
  ];
}
