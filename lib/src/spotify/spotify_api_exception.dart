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
  const SpotifyApiUnreachable(super.message, {this.mayHaveArrived = true});

  /// Whether the request may have reached Spotify, which may then have done
  /// what it asked for. False only when no connection was ever made.
  final bool mayHaveArrived;
}

/// Spotify may or may not have done what a request asked for, and asking
/// again could do it twice.
final class SpotifyOutcomeUnknown extends SpotifyApiException {
  const SpotifyOutcomeUnknown(super.message);
}

/// Nothing is playing on any device, for a request that needs something to.
final class SpotifyNothingPlaying extends SpotifyApiException {
  const SpotifyNothingPlaying()
    : super('Nothing is playing. Play something first.');
}

/// The device that plays doesn't take the request.
final class SpotifyDeviceRefused extends SpotifyApiException {
  const SpotifyDeviceRefused(super.message);
}

/// Spotify is rate limiting Rotor and asked it to wait longer than it will.
final class SpotifyRateLimited extends SpotifyApiException {
  const SpotifyRateLimited({this.retryAfter})
    : super('Spotify is busy. Please try again in a moment.');

  /// How long Spotify asked to wait, if it said.
  final Duration? retryAfter;
}

/// Spotify answered 429 because the app's quota is used up (`reason:
/// "QUOTA_EXCEEDED"`), not because of a short burst. Waiting a moment
/// won't help, so it isn't retried.
final class SpotifyQuotaExceeded extends SpotifyApiException {
  const SpotifyQuotaExceeded({this.retryAfter})
    : super(
        'Rotor has used up its Spotify requests for now. Please try again '
        'later.',
      );

  /// How long Spotify asked to wait, if it said.
  final Duration? retryAfter;
}

/// Spotify still answered 401 after the access token was refreshed.
final class SpotifyApiUnauthorized extends SpotifyApiException {
  const SpotifyApiUnauthorized()
    : super('Spotify did not accept the login. Please log in again.');
}

/// Spotify answered 403. For an app in development mode, this can mean the
/// account isn't on the app's user list in the Spotify dashboard.
final class SpotifyApiForbidden extends SpotifyApiException {
  const SpotifyApiForbidden({this.reason, this.detail})
    : super(
        'Spotify refused the request (HTTP 403). The account may not be '
        'allowed to use this app.',
      );

  /// The `reason` in Spotify's error body, such as `PREMIUM_REQUIRED`, or
  /// null when it gave none.
  final String? reason;

  /// The error message in Spotify's answer, if it gave one. Not for the
  /// user.
  final String? detail;

  /// Whether Spotify refused because the login lacks a permission (a
  /// scope), going by its reason or its message.
  bool get isMissingScope =>
      (reason?.toLowerCase().contains('scope') ?? false) ||
      (detail?.toLowerCase().contains('scope') ?? false);
}

/// Spotify answered 403 because the request needs Spotify Premium
/// (`reason: "PREMIUM_REQUIRED"`). Thrown by the clients of endpoints that
/// need Premium, such as moving playback; the Web API client itself throws
/// [SpotifyApiForbidden].
final class SpotifyPremiumRequired extends SpotifyApiException {
  const SpotifyPremiumRequired() : super('This needs Spotify Premium.');
}

/// Spotify only shares the items of playlists the user owns or
/// collaborates on, and answered 403 for another one.
final class SpotifyPlaylistNotReadable extends SpotifyApiException {
  const SpotifyPlaylistNotReadable()
    : super(
        'Spotify only shares the songs of playlists you own or '
        'collaborate on.',
      );
}

/// Spotify answered 403 to a request the login may not have permission
/// for, such as a login made before Rotor asked for that permission.
/// Logging in again asks for every permission Rotor needs.
final class SpotifyPermissionMissing extends SpotifyApiException {
  const SpotifyPermissionMissing()
    : super('Rotor needs a new permission. Please log in again.');
}

/// Spotify answered 404.
final class SpotifyApiNotFound extends SpotifyApiException {
  const SpotifyApiNotFound({this.detail, this.reason})
    : super('Spotify could not find this.');

  /// The error message in Spotify's answer, if it gave one. Not for the
  /// user.
  final String? detail;

  /// The error reason code in Spotify's answer, if it gave one.
  final String? reason;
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
