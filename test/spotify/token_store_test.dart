import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rotor/src/spotify/spotify_tokens.dart';
import 'package:rotor/src/spotify/token_store.dart';

void main() {
  final SpotifyTokens tokens = SpotifyTokens(
    accessToken: 'access-1',
    refreshToken: 'refresh-1',
    expiresAt: DateTime.utc(2026, 1, 1, 12),
    scope: 'user-library-read',
  );

  group('SpotifyTokens', () {
    test('encode and decode round-trip', () {
      expect(SpotifyTokens.decode(tokens.encode()), tokens);
    });

    test('fromTokenResponse computes the expiry', () {
      final DateTime now = DateTime.utc(2026, 1, 1, 12);
      final SpotifyTokens parsed = SpotifyTokens.fromTokenResponse(
        const <String, Object?>{
          'access_token': 'a',
          'refresh_token': 'r',
          'expires_in': 3600,
          'scope': 's',
        },
        now: now,
      );
      expect(parsed.expiresAt, now.add(const Duration(hours: 1)));
      expect(parsed.refreshToken, 'r');
    });

    test('fromTokenResponse keeps the previous refresh token', () {
      final SpotifyTokens parsed = SpotifyTokens.fromTokenResponse(
        const <String, Object?>{'access_token': 'a', 'expires_in': 3600},
        now: DateTime.utc(2026),
        previousRefreshToken: 'old',
      );
      expect(parsed.refreshToken, 'old');
    });

    test('fromTokenResponse rejects incomplete responses', () {
      expect(
        () => SpotifyTokens.fromTokenResponse(const <String, Object?>{
          'access_token': 'a',
        }, now: DateTime.utc(2026)),
        throwsFormatException,
      );
    });

    test('isExpired honors the margin', () {
      final DateTime before = tokens.expiresAt.subtract(
        const Duration(seconds: 30),
      );
      expect(tokens.isExpired(before), isFalse);
      expect(
        tokens.isExpired(before, margin: const Duration(minutes: 1)),
        isTrue,
      );
      expect(tokens.isExpired(tokens.expiresAt), isTrue);
    });

    test('toString hides the tokens', () {
      expect(tokens.toString(), isNot(contains('access-1')));
      expect(tokens.toString(), isNot(contains('refresh-1')));
    });
  });

  group('SecureTokenStore', () {
    late Map<String, String> data;
    late SecureTokenStore store;

    setUp(() {
      data = <String, String>{};
      FlutterSecureStorage.setMockInitialValues(data);
      store = SecureTokenStore();
    });

    test('read returns null when nothing is stored', () async {
      expect(await store.read(), isNull);
    });

    test('write then read returns the tokens', () async {
      await store.write(tokens);
      expect(data, contains(SecureTokenStore.key));
      expect(await store.read(), tokens);
    });

    test('clear removes the tokens', () async {
      await store.write(tokens);
      await store.clear();
      expect(data, isEmpty);
      expect(await store.read(), isNull);
    });

    test('corrupt data reads as logged out and is removed', () async {
      data[SecureTokenStore.key] = 'not json {';
      expect(await store.read(), isNull);
      expect(data, isEmpty);
    });
  });
}
