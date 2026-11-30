import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:rotor/src/spotify/spotify_tokens.dart';

/// Keeps the Spotify tokens between app launches.
abstract interface class TokenStore {
  /// The stored tokens, or null if there are none (or they are unreadable).
  Future<SpotifyTokens?> read();

  /// Replaces the stored tokens.
  Future<void> write(SpotifyTokens tokens);

  /// Removes the stored tokens.
  Future<void> clear();
}

/// A [TokenStore] in the iOS Keychain or the Android Keystore.
class SecureTokenStore implements TokenStore {
  SecureTokenStore({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            // Readable after the first unlock, so a background refresh works,
            // and never synced or restored to another device.
            iOptions: IOSOptions(
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
          );

  /// The key the tokens are stored under.
  static const String key = 'spotify_tokens';

  final FlutterSecureStorage _storage;

  @override
  Future<SpotifyTokens?> read() async {
    final String? value = await _storage.read(key: key);
    if (value == null) {
      return null;
    }
    try {
      return SpotifyTokens.decode(value);
    } on FormatException {
      // Treat corrupt data as logged out rather than failing every launch.
      await clear();
      return null;
    }
  }

  @override
  Future<void> write(SpotifyTokens tokens) =>
      _storage.write(key: key, value: tokens.encode());

  @override
  Future<void> clear() => _storage.delete(key: key);
}
