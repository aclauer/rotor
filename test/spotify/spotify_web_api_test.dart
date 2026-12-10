import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import 'fakes.dart';

void main() {
  final Uri meTracks = Uri.parse('https://api.spotify.com/v1/me/tracks');

  http.Response json(Object body, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), status);

  late List<http.Request> requests;
  late List<Duration> waits;
  late FakeSpotifyAuth auth;
  final DateTime now = DateTime.utc(2026, 11, 29, 12);

  SpotifyWebApi api(
    FutureOr<http.Response> Function(int call) respond, {
    Duration requestTimeout = const Duration(seconds: 15),
  }) => SpotifyWebApi(
    auth: auth,
    httpClient: MockClient((http.Request request) async {
      requests.add(request);
      return respond(requests.length);
    }),
    requestTimeout: requestTimeout,
    delay: (Duration wait) async => waits.add(wait),
    clock: () => now,
  );

  setUp(() {
    requests = <http.Request>[];
    waits = <Duration>[];
    auth = FakeSpotifyAuth(loggedIn: true);
  });

  test('endpoint builds URLs under the API root', () {
    final SpotifyWebApi client = api((_) => json(<String, Object>{}));
    expect(
      client.endpoint('me/tracks', <String, String>{'limit': '50'}).toString(),
      'https://api.spotify.com/v1/me/tracks?limit=50',
    );
  });

  test('getJson sends the bearer token and decodes UTF-8', () async {
    final SpotifyWebApi client = api(
      (_) => json(<String, String>{'name': 'Café Ñandú'}),
    );
    final Map<String, Object?> body = await client.getJson(meTracks);
    expect(body['name'], 'Café Ñandú');
    expect(
      requests.single.headers['Authorization'],
      'Bearer fake-access-token',
    );
  });

  test('a 401 refreshes the token and retries once', () async {
    final SpotifyWebApi client = api(
      (int call) =>
          call == 1 ? http.Response('', 401) : json(<String, bool>{'ok': true}),
    );
    expect(await client.getJson(meTracks), <String, bool>{'ok': true});
    expect(auth.forceRefreshCalls, 1);
    expect(
      requests.last.headers['Authorization'],
      'Bearer fake-access-token-1',
    );
  });

  test('a second 401 throws SpotifyApiUnauthorized', () async {
    final SpotifyWebApi client = api((_) => http.Response('', 401));
    await expectLater(
      client.getJson(meTracks),
      throwsA(isA<SpotifyApiUnauthorized>()),
    );
    expect(requests, hasLength(2));
    expect(auth.forceRefreshCalls, 1);
  });

  test('auth errors pass through', () async {
    auth.accessTokenError = const SpotifySessionExpired();
    final SpotifyWebApi client = api((_) => json(<String, Object>{}));
    await expectLater(
      client.getJson(meTracks),
      throwsA(isA<SpotifySessionExpired>()),
    );
    expect(requests, isEmpty);
  });

  test('a 429 waits for Retry-After and retries', () async {
    final SpotifyWebApi client = api(
      (int call) => call == 1
          ? http.Response(
              '',
              429,
              headers: <String, String>{'retry-after': '3'},
            )
          : json(<String, bool>{'ok': true}),
    );
    expect(await client.getJson(meTracks), <String, bool>{'ok': true});
    expect(waits, <Duration>[const Duration(seconds: 3)]);
  });

  test('a 429 without Retry-After waits one second', () async {
    final SpotifyWebApi client = api(
      (int call) =>
          call == 1 ? http.Response('', 429) : json(<String, Object>{}),
    );
    await client.getJson(meTracks);
    expect(waits, <Duration>[SpotifyWebApi.defaultRetryAfter]);
  });

  test('a 429 with an HTTP-date Retry-After waits until then', () async {
    final SpotifyWebApi client = api(
      (int call) => call == 1
          ? http.Response(
              '',
              429,
              headers: <String, String>{
                'retry-after': HttpDate.format(
                  now.add(const Duration(seconds: 5)),
                ),
              },
            )
          : json(<String, Object>{}),
    );
    await client.getJson(meTracks);
    expect(waits, <Duration>[const Duration(seconds: 5)]);
  });

  test('a Retry-After date in the past retries at once', () async {
    final SpotifyWebApi client = api(
      (int call) => call == 1
          ? http.Response(
              '',
              429,
              headers: <String, String>{
                'retry-after': HttpDate.format(
                  now.subtract(const Duration(minutes: 1)),
                ),
              },
            )
          : json(<String, Object>{}),
    );
    await client.getJson(meTracks);
    expect(waits, <Duration>[Duration.zero]);
  });

  test('a far-off Retry-After date is not waited for', () async {
    final SpotifyWebApi client = api(
      (_) => http.Response(
        '',
        429,
        headers: <String, String>{
          'retry-after': HttpDate.format(now.add(const Duration(hours: 1))),
        },
      ),
    );
    await expectLater(
      client.getJson(meTracks),
      throwsA(isA<SpotifyRateLimited>()),
    );
    expect(waits, isEmpty);
  });

  test('an unreadable Retry-After waits one second', () async {
    final SpotifyWebApi client = api(
      (int call) => call == 1
          ? http.Response(
              '',
              429,
              headers: <String, String>{'retry-after': 'soon'},
            )
          : json(<String, Object>{}),
    );
    await client.getJson(meTracks);
    expect(waits, <Duration>[SpotifyWebApi.defaultRetryAfter]);
  });

  test('gives up after the retry limit', () async {
    final SpotifyWebApi client = api(
      (_) =>
          http.Response('', 429, headers: <String, String>{'retry-after': '1'}),
    );
    await expectLater(
      client.getJson(meTracks),
      throwsA(
        isA<SpotifyRateLimited>().having(
          (SpotifyRateLimited e) => e.retryAfter,
          'retryAfter',
          const Duration(seconds: 1),
        ),
      ),
    );
    expect(requests, hasLength(3));
    expect(waits, hasLength(2));
  });

  test('does not wait for a long Retry-After', () async {
    final SpotifyWebApi client = api(
      (_) => http.Response(
        '',
        429,
        headers: <String, String>{'retry-after': '3600'},
      ),
    );
    await expectLater(
      client.getJson(meTracks),
      throwsA(isA<SpotifyRateLimited>()),
    );
    expect(requests, hasLength(1));
    expect(waits, isEmpty);
  });

  group('a 429 for a used-up quota', () {
    final Map<String, Object> quotaBody = <String, Object>{
      'error': <String, Object>{
        'status': 429,
        'message': 'Too many requests',
        'reason': 'QUOTA_EXCEEDED',
      },
    };

    test('fails at once without retrying', () async {
      final SpotifyWebApi client = api(
        (int call) =>
            call == 1 ? json(quotaBody, 429) : json(<String, bool>{'ok': true}),
      );
      await expectLater(
        client.getJson(meTracks),
        throwsA(
          isA<SpotifyQuotaExceeded>().having(
            (SpotifyQuotaExceeded e) => e.retryAfter,
            'retryAfter',
            isNull,
          ),
        ),
      );
      expect(requests, hasLength(1));
      expect(waits, isEmpty);
    });

    test('keeps the Retry-After it was sent', () async {
      final SpotifyWebApi client = api(
        (_) => http.Response.bytes(
          utf8.encode(jsonEncode(quotaBody)),
          429,
          headers: <String, String>{'retry-after': '5'},
        ),
      );
      await expectLater(
        client.getJson(meTracks),
        throwsA(
          isA<SpotifyQuotaExceeded>().having(
            (SpotifyQuotaExceeded e) => e.retryAfter,
            'retryAfter',
            const Duration(seconds: 5),
          ),
        ),
      );
      expect(requests, hasLength(1));
      expect(waits, isEmpty);
    });

    test('other 429 bodies are still rate limits', () async {
      for (final Object body in <Object>[
        <String, Object>{
          'error': <String, Object>{'status': 429, 'message': 'Slow down'},
        },
        <String, Object>{
          'error': <String, Object>{'status': 429, 'reason': 'OTHER'},
        },
        <String, Object>{'reason': 'QUOTA_EXCEEDED'},
        <Object>['QUOTA_EXCEEDED'],
      ]) {
        requests.clear();
        waits.clear();
        final SpotifyWebApi client = api(
          (int call) =>
              call == 1 ? json(body, 429) : json(<String, bool>{'ok': true}),
        );
        expect(await client.getJson(meTracks), <String, bool>{'ok': true});
        expect(waits, <Duration>[SpotifyWebApi.defaultRetryAfter]);
      }
      // A body that isn't JSON.
      requests.clear();
      waits.clear();
      final SpotifyWebApi client = api(
        (int call) => call == 1
            ? http.Response('<html>busy</html>', 429)
            : json(<String, bool>{'ok': true}),
      );
      expect(await client.getJson(meTracks), <String, bool>{'ok': true});
      expect(waits, hasLength(1));
    });
  });

  test('maps error statuses to typed errors', () async {
    for (final (int status, Matcher matcher) in <(int, Matcher)>[
      (403, isA<SpotifyApiForbidden>()),
      (404, isA<SpotifyApiNotFound>()),
      (
        502,
        isA<SpotifyApiFailed>().having(
          (SpotifyApiFailed e) => e.statusCode,
          'statusCode',
          502,
        ),
      ),
    ]) {
      final SpotifyWebApi client = api((_) => http.Response('', status));
      await expectLater(client.getJson(meTracks), throwsA(matcher));
    }
  });

  test('retries a server error once after a short wait', () async {
    final SpotifyWebApi client = api(
      (int call) =>
          call == 1 ? http.Response('', 502) : json(<String, bool>{'ok': true}),
    );
    expect(await client.getJson(meTracks), <String, bool>{'ok': true});
    expect(requests, hasLength(2));
    expect(waits, <Duration>[client.serverErrorRetryDelay]);
  });

  test('a server error that stays fails after one retry', () async {
    final SpotifyWebApi client = api((_) => http.Response('', 503));
    await expectLater(
      client.getJson(meTracks),
      throwsA(isA<SpotifyApiFailed>()),
    );
    expect(requests, hasLength(2));
  });

  test('a POST isn\'t retried after a server error', () async {
    final SpotifyWebApi client = api((_) => http.Response('', 502));
    await expectLater(
      client.send('POST', meTracks),
      throwsA(isA<SpotifyApiFailed>()),
    );
    expect(requests, hasLength(1));
    expect(waits, isEmpty);
  });

  test('beforeSend stops the retry after a server error', () async {
    final SpotifyWebApi client = api((_) => http.Response('', 502));
    int sends = 0;
    await expectLater(
      client.send(
        'PUT',
        meTracks,
        beforeSend: () {
          if (++sends > 1) {
            throw StateError('over');
          }
        },
      ),
      throwsStateError,
    );
    expect(requests, hasLength(1));
  });

  test('a 404 carries Spotify\'s error message', () async {
    final SpotifyWebApi client = api(
      (_) => json(<String, Object>{
        'error': <String, Object>{'status': 404, 'message': 'Device not found'},
      }, 404),
    );
    await expectLater(
      client.send('PUT', meTracks),
      throwsA(
        isA<SpotifyApiNotFound>().having(
          (SpotifyApiNotFound e) => e.detail,
          'detail',
          'Device not found',
        ),
      ),
    );
  });

  test('send PUTs a JSON body and answers null for 204', () async {
    final SpotifyWebApi client = api((_) => http.Response('', 204));
    expect(
      await client.send('PUT', meTracks, body: <String, int>{'a': 1}),
      isNull,
    );
    expect(requests.single.method, 'PUT');
    expect(requests.single.body, '{"a":1}');
    expect(
      requests.single.headers['Content-Type'],
      startsWith('application/json'),
    );
  });

  test('rejects bodies that are not a JSON object', () async {
    for (final String body in <String>['<html>', '[1, 2]', '']) {
      final SpotifyWebApi client = api((_) => http.Response(body, 200));
      await expectLater(
        client.getJson(meTracks),
        throwsA(isA<SpotifyUnexpectedResponse>()),
      );
    }
  });

  test('times out', () async {
    final SpotifyWebApi client = api(
      (_) => Completer<http.Response>().future,
      requestTimeout: const Duration(milliseconds: 10),
    );
    await expectLater(
      client.getJson(meTracks),
      throwsA(isA<SpotifyApiUnreachable>()),
    );
  });

  test('maps network errors', () async {
    for (final Exception error in <Exception>[
      const SocketException('down'),
      http.ClientException('platform detail'),
    ]) {
      final SpotifyWebApi client = api((_) => throw error);
      await expectLater(
        client.getJson(meTracks),
        throwsA(
          isA<SpotifyApiUnreachable>().having(
            (SpotifyApiUnreachable e) => e.message,
            'message',
            'Could not reach Spotify.',
          ),
        ),
      );
    }
  });

  test('never sends the token outside the API root', () async {
    final SpotifyWebApi client = api((_) => json(<String, Object>{}));
    for (final String url in <String>[
      'https://example.com/v1/me/tracks',
      'http://api.spotify.com/v1/me/tracks',
      'https://api.spotify.com/v2/me',
      'https://api.spotify.com:8443/v1/me',
      'https://user@api.spotify.com/v1/me',
      'https://api.spotify.com.evil.com/v1/me',
      'https://api.spotify.com/v1/../v2/me',
    ]) {
      await expectLater(
        client.getJson(Uri.parse(url)),
        throwsA(isA<SpotifyUnexpectedResponse>()),
        reason: url,
      );
    }
    expect(requests, isEmpty);
  });

  group('PUT and DELETE', () {
    final Uri library = Uri.parse(
      'https://api.spotify.com/v1/me/library?uris=spotify%3Atrack%3At1',
    );

    test('send their method with the token and accept any 2xx', () async {
      final SpotifyWebApi client = api(
        (int call) => http.Response('', call == 1 ? 200 : 204),
      );
      await client.send('PUT', library);
      await client.send('DELETE', library);

      expect(requests.map((http.Request r) => r.method), <String>[
        'PUT',
        'DELETE',
      ]);
      expect(
        requests.map((http.Request r) => r.headers['Authorization']),
        everyElement('Bearer fake-access-token'),
      );
    });

    test('map errors and retry like GET', () async {
      final SpotifyWebApi client = api(
        (int call) => switch (call) {
          1 => http.Response(
            '',
            429,
            headers: <String, String>{'retry-after': '1'},
          ),
          2 => http.Response('', 401),
          3 => http.Response('', 200),
          _ => http.Response('', 403),
        },
      );
      await client.send('PUT', library);
      expect(waits, <Duration>[const Duration(seconds: 1)]);
      expect(auth.forceRefreshCalls, 1);

      await expectLater(
        client.send('DELETE', library),
        throwsA(isA<SpotifyApiForbidden>()),
      );
    });

    test('never send the token outside the API root', () async {
      final SpotifyWebApi client = api((_) => http.Response('', 200));
      await expectLater(
        client.send('PUT', Uri.parse('https://example.com/v1/me/library')),
        throwsA(isA<SpotifyUnexpectedResponse>()),
      );
      await expectLater(
        client.send('DELETE', Uri.parse('https://example.com/v1/me/library')),
        throwsA(isA<SpotifyUnexpectedResponse>()),
      );
      expect(requests, isEmpty);
    });
  });

  test('a 403 keeps Spotify\'s message, and tells a missing scope', () async {
    final SpotifyWebApi client = api(
      (_) => json(<String, Object?>{
        'error': <String, Object?>{
          'status': 403,
          'message': 'Insufficient client scope',
        },
      }, 403),
    );
    await expectLater(
      client.getJson(meTracks),
      throwsA(
        isA<SpotifyApiForbidden>()
            .having(
              (SpotifyApiForbidden e) => e.detail,
              'detail',
              'Insufficient client scope',
            )
            .having(
              (SpotifyApiForbidden e) => e.isMissingScope,
              'isMissingScope',
              isTrue,
            ),
      ),
    );
    expect(const SpotifyApiForbidden().isMissingScope, isFalse);
    expect(
      const SpotifyApiForbidden(reason: 'PREMIUM_REQUIRED').isMissingScope,
      isFalse,
    );
  });

  test('a 403 keeps the reason Spotify gave', () async {
    final SpotifyWebApi client = api(
      (_) => json(<String, Object?>{
        'error': <String, Object?>{'status': 403, 'reason': 'PREMIUM_REQUIRED'},
      }, 403),
    );
    await expectLater(
      client.getJson(meTracks),
      throwsA(
        isA<SpotifyApiForbidden>().having(
          (SpotifyApiForbidden e) => e.reason,
          'reason',
          'PREMIUM_REQUIRED',
        ),
      ),
    );
  });
}
