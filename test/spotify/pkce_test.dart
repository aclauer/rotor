import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rotor/src/spotify/pkce.dart';

void main() {
  group('Pkce', () {
    test('challengeFor matches the RFC 7636 Appendix B test vector', () {
      expect(
        Pkce.challengeFor('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
        'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
      );
    });

    test('generateVerifier uses only unreserved characters', () {
      final String verifier = Pkce.generateVerifier();
      expect(verifier, hasLength(64));
      expect(verifier, matches(RegExp(r'^[A-Za-z0-9\-._~]+$')));
    });

    test('generateVerifier honors the allowed length range', () {
      expect(Pkce.generateVerifier(length: 43), hasLength(43));
      expect(Pkce.generateVerifier(length: 128), hasLength(128));
      expect(() => Pkce.generateVerifier(length: 42), throwsRangeError);
      expect(() => Pkce.generateVerifier(length: 129), throwsRangeError);
    });

    test('generateVerifier and generateState are random', () {
      expect(Pkce.generateVerifier(), isNot(Pkce.generateVerifier()));
      expect(Pkce.generateState(), isNot(Pkce.generateState()));
    });

    test('stateMatches compares exactly', () {
      expect(Pkce.stateMatches('abc123', 'abc123'), isTrue);
      expect(Pkce.stateMatches('abc124', 'abc123'), isFalse);
      expect(Pkce.stateMatches('abc12', 'abc123'), isFalse);
      expect(Pkce.stateMatches('abc1234', 'abc123'), isFalse);
      expect(Pkce.stateMatches('', 'abc123'), isFalse);
      expect(Pkce.stateMatches(null, 'abc123'), isFalse);
    });

    test('generateState is URL-safe without padding', () {
      final String state = Pkce.generateState(random: Random(1));
      expect(state, matches(RegExp(r'^[A-Za-z0-9\-_]+$')));
      expect(state, hasLength(32));
    });
  });
}
