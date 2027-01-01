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

  (SpotifyWebApi, List<Uri>) api(Object? answer, {int status = 200}) {
    final List<Uri> asked = <Uri>[];
    return (
      SpotifyWebApi(
        auth: FakeSpotifyAuth(loggedIn: true),
        httpClient: MockClient((http.Request request) async {
          asked.add(request.url);
          return http.Response(jsonEncode(answer), status);
        }),
        delay: (_) async {},
      ),
      asked,
    );
  }

  test('keeps the songs that can play and have the same title', () async {
    final (SpotifyWebApi spotify, List<Uri> asked) = api(<String, Object?>{
      'tracks': <Object?>[
        // Another copy, which plays in the user's country.
        track('a2', 'First - Remastered 2011'),
        track('b', 'Second', isPlayable: false),
        track('c', 'Something Else'),
        null,
      ],
    });

    final List<SimilarSong> kept = await PlayableSongs.check(spotify, songs);

    expect(kept.map((SimilarSong song) => song.uri), <String>[
      'spotify:track:a2',
    ]);
    expect(asked.single.path, '/v1/tracks');
    expect(asked.single.queryParameters, <String, String>{
      'ids': 'a,b,c,d',
      'market': 'from_token',
    });
  });

  test('takes them all when Spotify does not say', () async {
    for (final (Object? answer, int status) in <(Object?, int)>[
      (<String, Object?>{}, 404),
      (<String, Object?>{'tracks': null}, 200),
      (<String, Object?>{'tracks': <Object?>[]}, 200),
    ]) {
      final (SpotifyWebApi spotify, _) = api(answer, status: status);
      expect(await PlayableSongs.check(spotify, songs), songs);
    }
  });
}
