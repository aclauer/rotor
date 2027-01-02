import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/now_playing/up_next_jump.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';

void main() {
  const String album = 'spotify:album:x';

  /// The songs called by each letter of [names], in their places.
  List<SpotifyTrack> songs(String names) => <SpotifyTrack>[
    for (int i = 0; i < names.length; i++) fakeTrack(names[i]).atPosition(i),
  ];

  List<String> uris(String names) => <String>[
    for (final SpotifyTrack song in songs(names)) song.uri,
  ];

  /// The ways to play the first of [shown], in short: the context's name or
  /// the names of the songs listed.
  List<String> ways(
    String shown, {
    String loaded = 'abcdefgh',
    bool all = true,
    bool? shuffled = false,
    String? context = album,
    String listed = '',
  }) => <String>[
    for (final PlayRequest request in upNextRequests(
      song: fakeTrack(shown[0]),
      after: songs(shown).sublist(1),
      contextUri: context,
      currentUri: 'spotify:track:a',
      songs: songs(loaded),
      hasAllSongs: all,
      isShuffling: shuffled,
      listed: uris(listed),
      random: math.Random(1),
    ))
      switch (request) {
        PlayInContext() =>
          'album from ${request.trackUri.split(':').last} at ${request.index}',
        PlayTrackList(:final List<String> uris, :final int index) =>
          '${uris.map((String uri) => uri.split(':').last).join()} from $index',
        _ => '$request',
      },
  ];

  test('the album, when it goes on as shown, and then the songs alone', () {
    expect(ways('cdefgh'), <String>['album from c at 2', 'cdefgh from 0']);
    // The list shown ends before the album does.
    expect(ways('cd'), <String>['album from c at 2', 'cdefgh from 0']);
    expect(ways('h'), <String>['album from h at 7', 'h from 0']);
  });

  test('the place is never certain', () {
    final PlayRequest request = upNextRequests(
      song: fakeTrack('c'),
      after: const <SpotifyTrack?>[],
      contextUri: album,
      currentUri: null,
      songs: songs('abc'),
      hasAllSongs: true,
      isShuffling: false,
      listed: const <String>[],
    ).first;
    expect((request as PlayInContext).isIndexCertain, isFalse);
  });

  test('songs missing in between are ones Spotify passes over', () {
    expect(ways('ceh'), <String>['album from c at 2', 'cehdfg from 0']);
  });

  test('not the album when it goes on another way', () {
    // Changed since it was loaded, or in it twice.
    expect(ways('cfde').first, 'cfdegh from 0');
    expect(ways('cdef', loaded: 'abcdefc').first, 'cdef from 0');
    // Shuffled: the songs shown, and then all others.
    final String mixed = ways('cfde', shuffled: true).single;
    expect(mixed, startsWith('cfde'));
    expect(mixed.substring(4).split('').take(3).toSet(), <String>{
      'b',
      'g',
      'h',
    });
  });

  test('without word about shuffle, three songs have to follow as shown', () {
    expect(ways('cdef', shuffled: null).first, 'album from c at 2');
    expect(ways('cde', shuffled: null).first, isNot(contains('album')));
    // The last one, and others after it.
    expect(ways('hcab', shuffled: null).first, startsWith('hcab'));
    expect(ways('h', shuffled: null).first, 'album from h at 7');
  });

  test('a song that may come later in the album is looked for there', () {
    expect(ways('xyz', all: false).first, 'album from x at null');
    expect(ways('xyz').first, 'xyz from 0');
    expect(ways('xyz', all: false, shuffled: null).first, startsWith('xyz'));
  });

  test('a song the user queued is followed by the rest of the album', () {
    expect(ways('xcd').single, 'xcdefgh from 0');
  });

  test('without an album, the list that was chosen goes on', () {
    expect(
      ways(
        'cdef',
        loaded: '',
        context: null,
        listed: 'abcdefgh',
        shuffled: null,
      ),
      <String>['abcdefgh from 2', 'cdef from 0'],
    );
    // Not when something else plays by now.
    expect(
      ways(
        'cxyz',
        loaded: '',
        context: null,
        listed: 'abcdefgh',
        shuffled: null,
      ),
      <String>['cxyz from 0'],
    );
  });

  test('episodes and entries without a song are left out of a list', () {
    final PlayRequest request = upNextRequests(
      song: fakeTrack('c'),
      after: <SpotifyTrack?>[
        null,
        SpotifyTrack(
          id: 'e',
          uri: 'spotify:episode:e',
          name: 'e',
          duration: Duration.zero,
          artists: const <SpotifyArtist>[],
        ),
        fakeTrack('d'),
      ],
      contextUri: null,
      currentUri: null,
      songs: const <SpotifyTrack>[],
      hasAllSongs: false,
      isShuffling: null,
      listed: const <String>[],
    ).single;
    expect(request, PlayRequest.trackList(uris('cd'), index: 0));
  });
}
