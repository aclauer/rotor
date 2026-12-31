import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/now_playing/up_next_jump.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';

void main() {
  /// The songs called by each letter of [names], in their places.
  List<SpotifyTrack> songs(String names) => <SpotifyTrack>[
    for (int i = 0; i < names.length; i++) fakeTrack(names[i]).atPosition(i),
  ];

  /// The request for [path] after [current] in a list of [list].
  PlayRequest? request(String list, String current, String path) =>
      requestInContext(
        contextUri: 'spotify:album:x',
        songs: songs(list),
        currentUri: 'spotify:track:$current',
        path: path.split('').map(fakeTrack).toList(),
      );

  test('a path that follows in the album starts it at the song', () {
    expect(
      request('abcdefgh', 'b', 'cdef'),
      const PlayRequest.inContext(
        contextUri: 'spotify:album:x',
        trackUri: 'spotify:track:f',
        index: 5,
        trackName: 'f',
      ),
    );
  });

  test('anything uncertain does not', () {
    // Shuffled, or with a song the user queued.
    expect(request('abcdefgh', 'b', 'cdfe'), isNull);
    expect(request('abcdefgh', 'b', 'xcde'), isNull);
    // Too short to be sure, or not loaded that far.
    expect(request('abcdefgh', 'b', 'cde'), isNull);
    expect(request('abcd', 'b', 'cdef'), isNull);
    // Not in the list, or in it twice.
    expect(request('abcdefgh', 'z', 'abcd'), isNull);
    expect(request('abcdefgb', 'b', 'cdef'), isNull);
    expect(request('abcdefgf', 'b', 'cdef'), isNull);
    // With an entry that can't be recognized.
    expect(
      requestInContext(
        contextUri: 'spotify:album:x',
        songs: songs('abcdef'),
        currentUri: 'spotify:track:a',
        path: <SpotifyTrack?>[fakeTrack('b'), null, ...songs('de')],
      ),
      isNull,
    );
  });
}
