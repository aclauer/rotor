import 'dart:io';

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

    test('no flavor falls back to rotor', () {
      expect(SpotifyConfig.redirectUriFor(null).toString(), 'rotor://callback');
    });

    test('an unknown flavor asserts in debug builds', () {
      expect(
        () => SpotifyConfig.callbackSchemeFor('staging'),
        throwsAssertionError,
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

  group('native schemes match', () {
    String single(Iterable<RegExpMatch> matches, String what) {
      final List<RegExpMatch> all = matches.toList();
      expect(all, hasLength(1), reason: 'expected one $what');
      return all.single.group(1)!;
    }

    for (final (String flavor, String xcconfig) in <(String, String)>[
      ('dev', 'Dev'),
      ('prod', 'Prod'),
    ]) {
      test('iOS $xcconfig.xcconfig sets the $flavor scheme', () {
        final String text = File('ios/Flutter/$xcconfig.xcconfig')
            .readAsStringSync();
        final String scheme = single(
          RegExp(
            r'^\s*APP_URL_SCHEME\s*=\s*(\S+)\s*$',
            multiLine: true,
          ).allMatches(text),
          'APP_URL_SCHEME',
        );
        expect(scheme, SpotifyConfig.callbackSchemeFor(flavor));
      });

      test('Android sets the $flavor scheme', () {
        final String text = File('android/app/build.gradle.kts')
            .readAsStringSync();
        final String block = single(
          RegExp('create\\("$flavor"\\) \\{([^}]*)\\}').allMatches(text),
          '$flavor flavor block',
        );
        final String scheme = single(
          RegExp(r'manifestPlaceholders\["appUrlScheme"\]\s*=\s*"([^"]+)"')
              .allMatches(block),
          'appUrlScheme in $flavor',
        );
        expect(scheme, SpotifyConfig.callbackSchemeFor(flavor));
      });
    }
  });
}
