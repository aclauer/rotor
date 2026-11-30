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
    for (final (String flavor, String xcconfig) in <(String, String)>[
      ('dev', 'Dev'),
      ('prod', 'Prod'),
    ]) {
      test('iOS $xcconfig.xcconfig sets the $flavor scheme', () {
        final String text = File('ios/Flutter/$xcconfig.xcconfig')
            .readAsStringSync();
        expect(
          xcconfigUrlScheme(text),
          SpotifyConfig.callbackSchemeFor(flavor),
        );
      });

      test('Android sets the $flavor scheme', () {
        final String text = File('android/app/build.gradle.kts')
            .readAsStringSync();
        expect(
          androidUrlScheme(text, flavor),
          SpotifyConfig.callbackSchemeFor(flavor),
        );
      });
    }
  });

  group('androidUrlScheme', () {
    // A build.gradle.kts with [flavors] inside productFlavors, and a
    // placeholder after it that must never be read.
    String gradle(String flavors) =>
        'android {\n    productFlavors {\n$flavors\n    }\n}\n'
        'buildTypes {\n    release {\n'
        '        manifestPlaceholders["appUrlScheme"] = "wrong"\n'
        '    }\n}\n';

    test('reads the flavor that is asked for', () {
      final String text = gradle('''
        create("dev") {
            manifestPlaceholders["appUrlScheme"] = "rotor-dev"
        }
        create("prod") {
            manifestPlaceholders["appUrlScheme"] = "rotor"
        }''');
      expect(androidUrlScheme(text, 'dev'), 'rotor-dev');
      expect(androidUrlScheme(text, 'prod'), 'rotor');
    });

    test('allows no space before the brace', () {
      final String text = gradle('''
        create("dev"){
            manifestPlaceholders["appUrlScheme"] = "rotor-dev"
        }''');
      expect(androidUrlScheme(text, 'dev'), 'rotor-dev');
    });

    test('reads past a nested block', () {
      final String text = gradle('''
        create("dev") {
            ndk {
                abiFilters += "arm64-v8a"
            }
            manifestPlaceholders["appUrlScheme"] = "rotor-dev"
        }''');
      expect(androidUrlScheme(text, 'dev'), 'rotor-dev');
    });

    test(r'reads past a "${x}" string', () {
      final String text = gradle(r'''
        create("dev") {
            resValue("string", "app_name", "Rotor ${suffix}")
            manifestPlaceholders["appUrlScheme"] = "rotor-dev"
        }''');
      expect(androidUrlScheme(text, 'dev'), 'rotor-dev');
    });

    test('ignores a commented-out placeholder', () {
      final String text = gradle('''
        create("dev") {
            // manifestPlaceholders["appUrlScheme"] = "old"
            manifestPlaceholders["appUrlScheme"] = "rotor-dev" // current
        }''');
      expect(androidUrlScheme(text, 'dev'), 'rotor-dev');
    });

    test('a commented-out placeholder alone does not count', () {
      final String text = gradle('''
        create("dev") {
            // manifestPlaceholders["appUrlScheme"] = "rotor-dev"
        }''');
      expect(() => androidUrlScheme(text, 'dev'), throwsFormatException);
    });

    test('stops at the next flavor', () {
      final String text = gradle('''
        create("dev") {
            applicationIdSuffix = ".dev"
        }
        create("prod") {
            manifestPlaceholders["appUrlScheme"] = "rotor"
        }''');
      expect(() => androidUrlScheme(text, 'dev'), throwsFormatException);
    });

    test('stops at the end of productFlavors', () {
      final String text = gradle('''
        create("dev") {
            applicationIdSuffix = ".dev"
        }''');
      expect(() => androidUrlScheme(text, 'dev'), throwsFormatException);
    });

    test('fails for a missing flavor', () {
      expect(() => androidUrlScheme(gradle(''), 'dev'), throwsFormatException);
    });
  });

  group('xcconfigUrlScheme', () {
    test('reads the value and ignores comments', () {
      expect(
        xcconfigUrlScheme(
          '// APP_URL_SCHEME = old\nAPP_URL_SCHEME = rotor-dev // current\n',
        ),
        'rotor-dev',
      );
    });

    test('fails without exactly one value', () {
      expect(() => xcconfigUrlScheme('A = b\n'), throwsFormatException);
      expect(
        () => xcconfigUrlScheme('APP_URL_SCHEME = a\nAPP_URL_SCHEME = b\n'),
        throwsFormatException,
      );
    });
  });
}

/// Removes `//` comments that start a line or follow whitespace, so the `//`
/// in a URL string (`"https://..."`) is kept.
String _stripComments(String text) => text.replaceAllMapped(
  RegExp(r'(^|\s)//[^\n]*', multiLine: true),
  (Match m) => m[1]!,
);

String _single(Iterable<RegExpMatch> matches, String what) {
  final List<RegExpMatch> all = matches.toList();
  if (all.length != 1) {
    throw FormatException('Expected one $what, found ${all.length}.');
  }
  return all.single.group(1)!;
}

/// The `APP_URL_SCHEME` an xcconfig sets.
String xcconfigUrlScheme(String xcconfig) => _single(
  RegExp(
    r'^\s*APP_URL_SCHEME\s*=\s*(\S+)\s*$',
    multiLine: true,
  ).allMatches(_stripComments(xcconfig)),
  'APP_URL_SCHEME',
);

/// The `appUrlScheme` manifest placeholder that [flavor] sets in
/// `build.gradle.kts`. The flavor's block runs from its `create("...")` to
/// the next `create(` or the end of `productFlavors`.
String androidUrlScheme(String gradle, String flavor) {
  final String text = _stripComments(gradle);
  final RegExpMatch? flavors = RegExp(r'productFlavors\s*\{').firstMatch(text);
  if (flavors == null) {
    throw const FormatException('No productFlavors block.');
  }
  final String body = text.substring(
    flavors.end,
    _closingBrace(text, flavors.end - 1),
  );

  final RegExpMatch? start = RegExp(
    'create\\(\\s*"${RegExp.escape(flavor)}"\\s*\\)\\s*\\{',
  ).firstMatch(body);
  if (start == null) {
    throw FormatException('No $flavor flavor.');
  }
  final int next = body.indexOf(RegExp(r'create\s*\('), start.end);
  final String block = body.substring(start.end, next == -1 ? null : next);
  return _single(
    RegExp(r'manifestPlaceholders\s*\[\s*"appUrlScheme"\s*\]\s*=\s*"([^"]+)"')
        .allMatches(block),
    'appUrlScheme in $flavor',
  );
}

/// The index of the `}` that closes the `{` at [open].
int _closingBrace(String text, int open) {
  int depth = 0;
  for (int i = open; i < text.length; i++) {
    if (text[i] == '{') depth++;
    if (text[i] == '}' && --depth == 0) return i;
  }
  throw const FormatException('Unclosed block.');
}
