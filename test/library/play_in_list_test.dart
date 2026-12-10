import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

import '../spotify/fakes.dart';

void main() {
  List<SpotifyTrack> songs(int count) => <SpotifyTrack>[
    for (int i = 0; i < count; i++) fakeTrack('$i'),
  ];

  test('plays the list in order from the song', () {
    final List<SpotifyTrack> list = songs(3);

    expect(
      SpotifyMenus.playInList(list[1], list),
      const PlayRequest.trackList(<String>[
        'spotify:track:0',
        'spotify:track:1',
        'spotify:track:2',
      ], index: 1),
    );
  });

  test('lists up to 50 songs, with up to 10 before the song', () {
    final List<SpotifyTrack> list = songs(100);

    final PlayTrackList request =
        SpotifyMenus.playInList(list[40], list) as PlayTrackList;

    expect(request.uris, hasLength(SpotifyMenus.maxQueue));
    expect(request.index, SpotifyMenus.maxQueueBefore);
    expect(request.uris.first, 'spotify:track:30');
    expect(request.trackUri, 'spotify:track:40');
    expect(request.uris.last, 'spotify:track:79');
  });

  test('lists more before the song near the end', () {
    final List<SpotifyTrack> list = songs(100);

    final PlayTrackList request =
        SpotifyMenus.playInList(list[98], list) as PlayTrackList;

    expect(request.uris, hasLength(SpotifyMenus.maxQueue));
    // One song follows, so 48 come before it: from song 50 on.
    expect(request.index, 48);
    expect(request.uris.first, 'spotify:track:50');
    expect(request.trackUri, 'spotify:track:98');
    expect(request.uris.last, 'spotify:track:99');
  });

  test('tells a repeated song by the row selected', () {
    final SpotifyTrack again = fakeTrack('again');
    final SpotifyTrack repeat = fakeTrack('again');
    final List<SpotifyTrack> list = <SpotifyTrack>[
      again,
      fakeTrack('other'),
      repeat,
    ];

    final PlayTrackList request =
        SpotifyMenus.playInList(repeat, list) as PlayTrackList;

    expect(request.index, 2);
    expect(request.uris, <String>[
      'spotify:track:again',
      'spotify:track:other',
      'spotify:track:again',
    ]);
  });

  test('leaves out what can\'t be queued by URI', () {
    final List<SpotifyTrack> list = <SpotifyTrack>[
      fakeTrack('a'),
      SpotifyTrack(
        id: 'local',
        uri: 'spotify:local:artist:album:local:180',
        name: 'Local',
        duration: const Duration(minutes: 3),
      ),
      fakeTrack('b'),
    ];

    expect(
      SpotifyMenus.playInList(list[2], list),
      const PlayRequest.trackList(<String>[
        'spotify:track:a',
        'spotify:track:b',
      ], index: 1),
    );
  });

  test('an episode, a local file or a song not in the list plays on its '
      'own', () {
    final SpotifyTrack episode = SpotifyTrack(
      id: 'e',
      uri: 'spotify:episode:e',
      name: 'Episode',
      duration: const Duration(minutes: 30),
      isEpisode: true,
    );
    final SpotifyTrack local = SpotifyTrack(
      id: 'local',
      uri: 'spotify:local:artist:album:local:180',
      name: 'Local',
      duration: const Duration(minutes: 3),
    );
    final List<SpotifyTrack> list = <SpotifyTrack>[
      fakeTrack('a'),
      episode,
      local,
    ];

    expect(
      SpotifyMenus.playInList(episode, list),
      const PlayRequest.track('spotify:episode:e'),
    );
    expect(
      SpotifyMenus.playInList(local, list),
      const PlayRequest.track('spotify:local:artist:album:local:180'),
    );
    expect(
      SpotifyMenus.playInList(fakeTrack('gone'), list),
      const PlayRequest.track('spotify:track:gone'),
    );
  });
}
