import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Helpers for Proof Key for Code Exchange (RFC 7636) with the S256 method.
abstract final class Pkce {
  /// The characters RFC 7636 allows in a code verifier.
  static const String _unreserved =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';

  /// A random code verifier of [length] characters (43 to 128).
  static String generateVerifier({Random? random, int length = 64}) {
    if (length < 43 || length > 128) {
      throw RangeError.range(length, 43, 128, 'length');
    }
    final Random source = random ?? Random.secure();
    return String.fromCharCodes(
      List<int>.generate(
        length,
        (_) => _unreserved.codeUnitAt(source.nextInt(_unreserved.length)),
      ),
    );
  }

  /// The S256 code challenge for [verifier]:
  /// `BASE64URL(SHA256(verifier))` without padding.
  static String challengeFor(String verifier) =>
      _base64UrlNoPadding(sha256.convert(ascii.encode(verifier)).bytes);

  /// A random, URL-safe `state` value for the authorize request.
  static String generateState({Random? random}) {
    final Random source = random ?? Random.secure();
    return _base64UrlNoPadding(
      List<int>.generate(24, (_) => source.nextInt(256)),
    );
  }

  /// Compares a received `state` with the expected one in constant time.
  /// A missing [received] value never matches.
  static bool stateMatches(String? received, String expected) {
    if (received == null || received.length != expected.length) {
      return false;
    }
    int difference = 0;
    for (int i = 0; i < expected.length; i++) {
      difference |= received.codeUnitAt(i) ^ expected.codeUnitAt(i);
    }
    return difference == 0;
  }

  static String _base64UrlNoPadding(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');
}
