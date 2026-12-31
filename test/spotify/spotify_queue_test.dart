import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_queue.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import 'fakes.dart';

Map<String, Object?> _item(String name, {String type = 'track'}) =>
    <String, Object?>{
      'id': name,
      'uri': 'spotify:$type:$name',
      'name': name,
      'type': type,
      'duration_ms': 180000,
    };

void main() {
  late List<http.Request> requests;

  Future<SpotifyUpNext> read(http.Response answer) {
    requests = <http.Request>[];
    return SpotifyWebQueue(
      SpotifyWebApi(
        auth: FakeSpotifyAuth(loggedIn: true),
        httpClient: MockClient((http.Request request) async {
          requests.add(request);
          return answer;
        }),
      ),
    ).upNext();
  }

  http.Response json(Object? body) => http.Response(jsonEncode(body), 200);

  test('reads the song playing and what follows, in one request', () async {
    final SpotifyUpNext upNext = await read(
      json(<String, Object?>{
        'currently_playing': _item('now'),
        'queue': <Object?>[
          _item('a'),
          <String, Object?>{..._item('file'), 'is_local': true},
          _item('talk', type: 'episode'),
          null,
          _item('a'),
        ],
      }),
    );

    expect(requests.single.method, 'GET');
    expect(requests.single.url.path, '/v1/me/player/queue');
    expect(upNext.current, (uri: 'spotify:track:now', name: 'now'));
    // Entries that can't be shown keep the others in their places.
    expect(upNext.entries.map((SpotifyTrack? track) => track?.name), <String?>[
      'a',
      null,
      'talk',
      null,
      'a',
    ]);
    expect(upNext.entries[2]!.isEpisode, isTrue);
  });

  test('leaves out what Spotify fills a short queue up with', () async {
    Future<List<String>> names(List<String> queue) async => (await read(
      json(<String, Object?>{
        'currently_playing': _item('now'),
        'queue': queue.map(_item).toList(),
      }),
    )).entries.map((SpotifyTrack? track) => track!.name).toList();
    List<String> filled(List<String> names) =>
        List<String>.generate(20, (int i) => names[i % names.length]);

    expect(await names(filled(<String>['a'])), <String>['a']);
    expect(await names(filled(<String>['a', 'b', 'a', 'c'])), <String>[
      'a',
      'b',
      'a',
      'c',
    ]);
    expect(await names(filled(<String>['now'])), isEmpty);

    // Songs that repeat in a list that isn't filled up stay.
    final List<String> long = <String>[
      for (int i = 0; i < 18; i++) '$i',
      '0',
      '1',
    ];
    expect(await names(long), long);
    expect(await names(<String>['a', 'a', 'a', 'a']), hasLength(4));
  });

  group('adding a song', () {
    const String uri = 'spotify:track:a';

    Future<void> add(FutureOr<http.Response> Function() answer) {
      requests = <http.Request>[];
      return SpotifyWebQueue(
        SpotifyWebApi(
          auth: FakeSpotifyAuth(loggedIn: true),
          requestTimeout: const Duration(milliseconds: 1),
          httpClient: MockClient((http.Request request) async {
            requests.add(request);
            return answer();
          }),
        ),
      ).add(uri);
    }

    http.Response refusal(int status, String reason) => http.Response(
      jsonEncode(<String, Object?>{
        'error': <String, Object?>{'status': status, 'reason': reason},
      }),
      status,
    );

    test('is one request', () async {
      await add(() => http.Response('', 204));
      expect(requests.single.method, 'POST');
      expect(requests.single.url.path, '/v1/me/player/queue');
      expect(requests.single.url.queryParameters, <String, String>{'uri': uri});
    });

    test('says why it failed, and is never sent twice', () async {
      for (final (FutureOr<http.Response> Function() answer, Matcher error)
          in <(FutureOr<http.Response> Function(), Matcher)>[
            (
              () => refusal(404, 'NO_ACTIVE_DEVICE'),
              isA<SpotifyNothingPlaying>(),
            ),
            (
              () => refusal(403, 'PREMIUM_REQUIRED'),
              isA<SpotifyPremiumRequired>(),
            ),
            (
              () => refusal(403, 'RESTRICTED_DEVICE'),
              isA<SpotifyDeviceRefused>(),
            ),
            (() => http.Response('', 502), isA<SpotifyOutcomeUnknown>()),
            (
              () => Completer<http.Response>().future,
              isA<SpotifyOutcomeUnknown>(),
            ),
            // The connection may have broken after the request went out.
            (
              () => throw http.ClientException('Connection closed'),
              isA<SpotifyOutcomeUnknown>(),
            ),
            (
              () => throw const SocketException('Write failed'),
              isA<SpotifyOutcomeUnknown>(),
            ),
            // No connection was made.
            (
              () => throw const SocketException('Failed host lookup: x'),
              isA<SpotifyApiUnreachable>(),
            ),
            (
              () => throw const SocketException('Connection failed'),
              isA<SpotifyApiUnreachable>(),
            ),
            (
              () => throw const HandshakeException(),
              isA<SpotifyApiUnreachable>(),
            ),
            (
              () => http.Response(
                '{"error": {"status": 403, "message": "Premium required"}}',
                403,
              ),
              isA<SpotifyPremiumRequired>(),
            ),
          ]) {
        await expectLater(add(answer), throwsA(error));
        expect(requests, hasLength(1));
      }
    });
  });

  test('names the list that plays only when it plays in order', () async {
    Future<String?> read(Map<String, Object?>? state) => SpotifyWebQueue(
      SpotifyWebApi(
        auth: FakeSpotifyAuth(loggedIn: true),
        httpClient: MockClient((http.Request request) async {
          expect(request.url.path, '/v1/me/player');
          return state == null
              ? http.Response('', 204)
              : http.Response(jsonEncode(state), 200);
        }),
      ),
    ).contextInOrder();
    const Map<String, Object?> album = <String, Object?>{
      'uri': 'spotify:album:x',
    };
    expect(
      await read(<String, Object?>{'shuffle_state': false, 'context': album}),
      'spotify:album:x',
    );
    for (final Map<String, Object?>? state in <Map<String, Object?>?>[
      <String, Object?>{'shuffle_state': true, 'context': album},
      <String, Object?>{'context': album},
      <String, Object?>{'shuffle_state': false, 'context': null},
      <String, Object?>{
        'shuffle_state': false,
        'smart_shuffle': true,
        'context': album,
      },
      null,
    ]) {
      expect(await read(state), isNull);
    }
  });

  test('nothing loaded', () async {
    for (final http.Response answer in <http.Response>[
      http.Response('', 204),
      json(<String, Object?>{'currently_playing': null, 'queue': <Object?>[]}),
    ]) {
      final SpotifyUpNext upNext = await read(answer);
      expect(upNext.current, isNull);
      expect(upNext.entries, isEmpty);
    }
  });

  test('an answer without a queue is unexpected', () {
    expect(
      read(json(<String, Object?>{'currently_playing': null})),
      throwsA(isA<SpotifyUnexpectedResponse>()),
    );
  });
}
