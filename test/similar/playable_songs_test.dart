import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:rotor/src/similar/playable_songs.dart';
import 'package:rotor/src/similar/similar_songs.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

import '../spotify/fakes.dart';

void main() {
  const List<SimilarSong> songs = <SimilarSong>[
    SimilarSong(uri: 'spotify:track:a', title: 'First', artist: 'One'),
    SimilarSong(uri: 'spotify:track:b', title: 'Second', artist: 'Two'),
    SimilarSong(uri: 'spotify:track:c', title: 'Third', artist: 'Three'),
    SimilarSong(uri: 'spotify:track:d', title: 'Fourth', artist: 'Four'),
  ];

  Map<String, Object?> track(
    String id,
    String name, {
    bool isPlayable = true,
  }) => <String, Object?>{
    'id': id,
    'uri': 'spotify:track:$id',
    'name': name,
    'type': 'track',
    'duration_ms': 1000,
    'is_playable': isPlayable,
  };

  (SpotifyWebApi, List<Uri>) api(Object? Function(String path) answer) {
    final List<Uri> asked = <Uri>[];
    return (
      SpotifyWebApi(
        auth: FakeSpotifyAuth(loggedIn: true),
        httpClient: MockClient((http.Request request) async {
          asked.add(request.url);
          final Object? body = answer(request.url.path);
          return body is int
              ? http.Response('{}', body)
              : http.Response(jsonEncode(body), 200);
        }),
        delay: (_) async {},
      ),
      asked,
    );
  }

  Future<List<String>> from(SpotifyWebApi spotify) async => <String>[
    for (final SimilarSong song in await PlayableSongs.from(
      spotify,
      songs,
      Cancellation(),
    ))
      song.uri,
  ];

  test('asks about one song when the first can play', () async {
    final (SpotifyWebApi spotify, List<Uri> asked) = api(
      // Another copy, which plays in the user's country.
      (_) => track('a2', 'First - Remastered 2011'),
    );

    expect(await from(spotify), <String>[
      'spotify:track:a2',
      'spotify:track:b',
      'spotify:track:c',
      'spotify:track:d',
    ]);
    expect(asked.single.path, '/v1/tracks/a');
    expect(asked.single.queryParameters, <String, String>{
      'market': 'from_token',
    });
  });

  test('starts at the first song that can play under its title', () async {
    final (SpotifyWebApi spotify, _) = api(
      (String path) => switch (path) {
        '/v1/tracks/a' => track('a', 'First', isPlayable: false),
        '/v1/tracks/b' => track('b', 'Something Else'),
        _ => track('c', 'Third'),
      },
    );

    expect(await from(spotify), <String>['spotify:track:c', 'spotify:track:d']);
  });

  test('has none when the first few can not play', () async {
    final (SpotifyWebApi spotify, List<Uri> asked) = api((_) => 404);

    expect(await from(spotify), isEmpty);
    expect(asked, hasLength(PlayableSongs.maxChecks));
  });

  test('throws when Spotify can not be asked', () async {
    final (SpotifyWebApi spotify, _) = api((_) => 403);

    await expectLater(from(spotify), throwsException);
  });

  test('asks nothing once cancelled', () async {
    final (SpotifyWebApi spotify, List<Uri> asked) = api((_) => 404);

    expect(
      await PlayableSongs.from(spotify, songs, Cancellation()..cancel()),
      isEmpty,
    );
    expect(asked, isEmpty);
  });
}
