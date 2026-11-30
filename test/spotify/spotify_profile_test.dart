import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';

import 'fakes.dart';

void main() {
  test('fetchMe reads the display name with the bearer token', () async {
    final List<http.Request> requests = <http.Request>[];
    final SpotifyProfileClient client = SpotifyProfileClient(
      auth: FakeSpotifyAuth(loggedIn: true),
      httpClient: MockClient((http.Request request) async {
        requests.add(request);
        return http.Response(
          jsonEncode(<String, String>{'id': 'user-1', 'display_name': 'Ada'}),
          200,
        );
      }),
    );

    final SpotifyProfile profile = await client.fetchMe();
    expect(profile.name, 'Ada');
    expect(requests.single.url.toString(), 'https://api.spotify.com/v1/me');
    expect(
      requests.single.headers['Authorization'],
      'Bearer fake-access-token',
    );
  });

  test('name falls back to the user ID', () {
    expect(const SpotifyProfile(id: 'user-1').name, 'user-1');
    expect(const SpotifyProfile(id: 'user-1', displayName: '').name, 'user-1');
  });

  test('fetchMe retries once after a 401', () async {
    int calls = 0;
    final SpotifyProfileClient client = SpotifyProfileClient(
      auth: FakeSpotifyAuth(loggedIn: true),
      httpClient: MockClient((_) async {
        calls++;
        return calls == 1
            ? http.Response('', 401)
            : http.Response(jsonEncode(<String, String>{'id': 'u'}), 200);
      }),
    );
    expect((await client.fetchMe()).name, 'u');
    expect(calls, 2);
  });

  test('fetchMe reports other errors', () async {
    final SpotifyProfileClient client = SpotifyProfileClient(
      auth: FakeSpotifyAuth(loggedIn: true),
      httpClient: MockClient((_) async => http.Response('', 500)),
    );
    await expectLater(client.fetchMe(), throwsA(isA<SpotifyAuthFailed>()));
  });
}
