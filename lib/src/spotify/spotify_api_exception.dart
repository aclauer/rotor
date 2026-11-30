/// A Web API request failed. Login problems, such as `SpotifyNotLoggedIn` or
/// `SpotifySessionExpired`, are thrown as `SpotifyAuthException`s instead.
sealed class SpotifyApiException implements Exception {
  const SpotifyApiException(this.message);

  /// A short explanation that can be shown to the user.
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// The network failed or Spotify took too long to answer.
final class SpotifyApiUnreachable extends SpotifyApiException {
  const SpotifyApiUnreachable(super.message);
}

/// Spotify is rate limiting Rotor and asked it to wait longer than it will.
final class SpotifyRateLimited extends SpotifyApiException {
  const SpotifyRateLimited({this.retryAfter})
    : super('Spotify is busy. Please try again in a moment.');

  /// How long Spotify asked to wait, if it said.
  final Duration? retryAfter;
}

/// Spotify still answered 401 after the access token was refreshed.
final class SpotifyApiUnauthorized extends SpotifyApiException {
  const SpotifyApiUnauthorized()
    : super('Spotify did not accept the login. Please log in again.');
}

/// Spotify answered 403: the app or the user may not read this.
final class SpotifyApiForbidden extends SpotifyApiException {
  const SpotifyApiForbidden([
    super.message = 'Spotify does not allow Rotor to read this.',
  ]);
}

/// Spotify answered 404.
final class SpotifyApiNotFound extends SpotifyApiException {
  const SpotifyApiNotFound() : super('Spotify could not find this.');
}

/// Spotify answered with another error status.
final class SpotifyApiFailed extends SpotifyApiException {
  const SpotifyApiFailed(this.statusCode)
    : super('Spotify request failed (HTTP $statusCode).');

  final int statusCode;
}

/// Spotify answered 200, but not with the JSON Rotor expected.
final class SpotifyUnexpectedResponse extends SpotifyApiException {
  const SpotifyUnexpectedResponse()
    : super('Unexpected response from Spotify.');
}
