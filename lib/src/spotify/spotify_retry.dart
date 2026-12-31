import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';

/// Whether a list that failed with [error] offers to try again.
///
/// It doesn't when the same request would fail the same way: Spotify refused
/// it or found nothing, the login ended or lacks something, or Spotify asked
/// Rotor to wait. An [Error] is a list that can't load at all.
bool offersRetry(Object error) => switch (error) {
  Error() ||
  SpotifyApiUnauthorized() ||
  SpotifyApiForbidden() ||
  SpotifyPremiumRequired() ||
  SpotifyPlaylistNotReadable() ||
  SpotifyPermissionMissing() ||
  SpotifyApiNotFound() ||
  SpotifyRateLimited() ||
  SpotifyQuotaExceeded() => false,
  // The token request failed, such as without a network.
  SpotifyAuthFailed() => true,
  SpotifyAuthException() => false,
  _ => true,
};
