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

  /// The scheme Spotify redirects to after sign-in.
  static const String callbackScheme = 'rotor';

  /// The redirect URI registered in the Spotify dashboard.
  static const String redirectUri = '$callbackScheme://callback';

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
/// Adding a scope later means users have to log in again, so this list
/// covers everything the app reads from or controls in Spotify.
abstract final class SpotifyScopes {
  static const List<String> all = <String>[
    // Saved songs, albums and podcasts.
    'user-library-read',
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
  ];
}
