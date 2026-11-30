import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rotor/src/spotify/spotify_config.dart';

void main() {
  group('callback scheme per flavor', () {
    test('Rotor Dev uses rotor-dev', () {
      expect(SpotifyConfig.callbackSchemeFor('dev'), 'rotor-dev');
      expect(
        SpotifyConfig.redirectUriFor('dev').toString(),
        'rotor-dev://callback',
      );
    });

    test('Rotor uses rotor', () {
      expect(SpotifyConfig.callbackSchemeFor('prod'), 'rotor');
      expect(
        SpotifyConfig.redirectUriFor('prod').toString(),
        'rotor://callback',
      );
    });

    test('no flavor or an unknown one falls back to rotor', () {
      expect(SpotifyConfig.redirectUriFor(null).toString(), 'rotor://callback');
      expect(
        SpotifyConfig.redirectUriFor('staging').toString(),
        'rotor://callback',
      );
    });

    test('the default follows the build flavor', () {
      expect(
        SpotifyConfig.redirectUri,
        SpotifyConfig.redirectUriFor(appFlavor),
      );
    });

    test('the redirect is scheme, host and nothing else', () {
      for (final String? flavor in <String?>['dev', 'prod', null]) {
        final Uri uri = SpotifyConfig.redirectUriFor(flavor);
        expect(uri.host, 'callback');
        expect(uri.path, isEmpty);
        expect(uri.hasQuery, isFalse);
      }
    });
  });
}
