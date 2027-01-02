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
    int index = 0,
    String added = '',
  }) => <String>[
    for (final PlayRequest request in upNextPlan(
      entries: songs(shown),
      index: index,
      contextUri: context,
      currentUri: 'spotify:track:a',
      songs: songs(loaded),
      hasAllSongs: all,
      isShuffling: shuffled,
      listed: uris(listed),
      added: uris(added),
      random: math.Random(1),
    ).ways)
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
    final PlayRequest request = upNextPlan(
      entries: songs('c'),
      index: 0,
      contextUri: album,
      currentUri: null,
      songs: songs('abc'),
      hasAllSongs: true,
      isShuffling: false,
      listed: const <String>[],
    ).ways.first;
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
    final PlayRequest request = upNextPlan(
      index: 0,
      entries: <SpotifyTrack?>[
        fakeTrack('c'),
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
    ).ways.single;
    expect(request, PlayRequest.trackList(uris('cd'), index: 0));
  });

  test('the episodes after an episode are kept', () {
    SpotifyTrack episode(String id) => SpotifyTrack(
      id: id,
      uri: 'spotify:episode:$id',
      name: id,
      duration: const Duration(minutes: 30),
      isEpisode: true,
    );
    final PlayRequest request = upNextPlan(
      entries: <SpotifyTrack?>[episode('a'), episode('b'), episode('c')],
      index: 1,
      contextUri: 'spotify:show:x',
      currentUri: null,
      songs: const <SpotifyTrack>[],
      hasAllSongs: false,
      isShuffling: false,
      listed: const <String>[],
    ).ways.last;
    expect((request as PlayTrackList).uris, <String>[
      'spotify:episode:b',
      'spotify:episode:c',
    ]);
  });

  group('what the user queued', () {
    int queued(
      String shown, {
      String loaded = 'abcdefgh',
      bool all = true,
      bool? shuffled = false,
      String current = 'a',
      String listed = '',
      String added = '',
    }) => upNextPlan(
      entries: songs(shown),
      index: 0,
      contextUri: album,
      currentUri: 'spotify:track:$current',
      songs: songs(loaded),
      hasAllSongs: all,
      isShuffling: shuffled,
      listed: uris(listed),
      added: uris(added),
    ).queued;

    test('is what comes before the album goes on', () {
      for (final bool? shuffled in <bool?>[false, null]) {
        expect(queued('bcdefgh', shuffled: shuffled), 0);
        expect(queued('xybcdefgh', shuffled: shuffled), 2);
        // Songs of the album itself, also the next and the last one.
        expect(queued('fbcdefgh', shuffled: shuffled), 1);
        expect(queued('bbcdefgh', shuffled: shuffled), 1);
        expect(queued('hbcdefgh', shuffled: shuffled), 1);
        // While one of them plays.
        expect(queued('ybcdefgh', current: 'x', shuffled: shuffled), 1);
      }
      expect(queued('xbcd', loaded: 'abcd', all: false), 1);
    });

    test('is what comes before the list that was chosen goes on', () {
      expect(
        queued('xbcdefgh', loaded: '', shuffled: null, listed: 'abcdefgh'),
        1,
      );
    });

    test('in a shuffled album, is what Rotor added or isn\'t in it', () {
      expect(queued('xycfde', shuffled: true), 2);
      expect(queued('xycfde', all: false, shuffled: true), 0);
      expect(queued('gbcfde', shuffled: true), 0);
      expect(queued('gbcfde', shuffled: true, added: 'gb'), 2);
      expect(queued('gbcfde', shuffled: true, added: 'bxg'), 2);
      // Added once, and played since.
      expect(queued('gbcfde', shuffled: true, added: 'c'), 0);
    });

    test('isn\'t in a list of its own, as Spotify plays it anyway', () {
      // In the album as well, and what is shown after the chosen song.
      final String own = ways(
        'bgcfde',
        shuffled: true,
        index: 2,
        added: 'bg',
      ).single;
      expect(own, startsWith('cfde'));
      expect(own, isNot(matches('[bg]')));
      // After one of them, the others play by themselves too.
      expect(ways('xycdefgh', loaded: 'bcdefgh').last, 'xcdefgh from 0');
    });
  });
}
