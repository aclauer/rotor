/// Logging in to Spotify and keeping a valid access token.
///
/// The UI depends only on [SpotifyAuth]; the real implementation is
/// `SpotifyAuthService`, and tests use a fake.
abstract interface class SpotifyAuth {
  /// Whether tokens are stored. Doesn't touch the network, so an expired
  /// access token still counts as logged in until a refresh fails.
  Future<bool> isLoggedIn();

  /// Signs in through the system browser session and stores the tokens.
  ///
  /// Throws a [SpotifyAuthException], for example [SpotifyLoginCancelled]
  /// when the user closes the sign-in sheet.
  Future<void> logIn();

  /// A valid access token, refreshed first if it is about to expire or if
  /// [forceRefresh] is true (for example after the Web API answered 401).
  ///
  /// Throws [SpotifyNotLoggedIn] when there are no tokens, and
  /// [SpotifySessionExpired] when Spotify rejected the refresh token.
  Future<String> accessToken({bool forceRefresh = false});

  /// Forgets the stored tokens.
  Future<void> logOut();

  /// The permissions (scopes) Spotify granted the stored login, or null
  /// when that isn't known, such as without a login or for a login saved
  /// without them. Doesn't touch the network.
  Future<Set<String>?> grantedScopes();
}

/// Something went wrong while logging in or refreshing the login.
sealed class SpotifyAuthException implements Exception {
  const SpotifyAuthException(this.message);

  /// A short explanation that can be shown to the user.
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// The app was built without a Spotify Client ID.
final class SpotifyConfigMissing extends SpotifyAuthException {
  const SpotifyConfigMissing()
    : super(
        'No Spotify Client ID. Build with '
        '--dart-define=SPOTIFY_CLIENT_ID=<id> or '
        '--dart-define-from-file=dart_defines.json.',
      );
}

/// The user closed the sign-in sheet or declined access.
final class SpotifyLoginCancelled extends SpotifyAuthException {
  const SpotifyLoginCancelled() : super('Login was cancelled.');
}

/// The callback's `state` didn't match the one Rotor sent, so it was ignored.
final class SpotifyStateMismatch extends SpotifyAuthException {
  const SpotifyStateMismatch()
    : super('Login response could not be verified. Please try again.');
}

/// Spotify or the network failed during login or a refresh.
final class SpotifyAuthFailed extends SpotifyAuthException {
  const SpotifyAuthFailed(super.message);
}

/// There are no stored tokens.
final class SpotifyNotLoggedIn extends SpotifyAuthException {
  const SpotifyNotLoggedIn() : super('Not logged in to Spotify.');
}

/// Spotify rejected the refresh token (expired or revoked). The stored tokens
/// were removed, so the user has to log in again.
final class SpotifySessionExpired extends SpotifyAuthException {
  const SpotifySessionExpired()
    : super('Your Spotify session has ended. Please log in again.');
}
