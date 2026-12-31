import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';

/// Whether a list that failed with [error] offers to try again.
///
/// It doesn't when the same request would fail the same way: Spotify refused
/// it or found nothing, or the login ended or lacks something. An [Error] is
/// a list that can't load at all. While Spotify asks Rotor to wait
/// ([asksToWait]), it isn't offered yet.
bool offersRetry(Object error) => switch (error) {
  Error() ||
  SpotifyApiUnauthorized() ||
  SpotifyApiForbidden() ||
  SpotifyPremiumRequired() ||
  SpotifyPlaylistNotReadable() ||
  SpotifyPermissionMissing() ||
  SpotifyApiNotFound() => false,
  _ when asksToWait(error) => false,
  // The token request failed, such as without a network.
  SpotifyAuthFailed() => true,
  SpotifyAuthException() => false,
  _ => true,
};

/// Whether Spotify refused because of too many requests, so trying again can
/// help, but only after a wait.
bool asksToWait(Object error) =>
    error is SpotifyRateLimited || error is SpotifyQuotaExceeded;
