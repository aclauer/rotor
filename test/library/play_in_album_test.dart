import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/similar/song_name.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

void main() {
  SpotifyTrack song({
    String uri = 'spotify:track:song',
    bool withAlbum = true,
    int? disc = 1,
    int? number = 4,
  }) => SpotifyTrack(
    id: 'song',
    uri: uri,
    name: 'Song',
    duration: const Duration(minutes: 3),
    artists: <SpotifyArtist>[
      SpotifyArtist(id: 'a', uri: 'spotify:artist:a', name: 'One'),
      SpotifyArtist(id: 'b', uri: 'spotify:artist:b', name: 'Two'),
    ],
    album: withAlbum
        ? SpotifyAlbum(id: 'album', uri: 'spotify:album:album', name: 'Album')
        : null,
    discNumber: disc,
    trackNumber: number,
  );

  const SongName similarTo = SongName(
    title: 'Song',
    artists: <String>['One', 'Two'],
  );
  PlayRequest inAlbum({int? index}) => PlayRequest.inContext(
    contextUri: 'spotify:album:album',
    trackUri: 'spotify:track:song',
    index: index,
    isIndexCertain: false,
    trackName: 'Song',
    similarTo: similarTo,
  );
  const PlayRequest alone = PlayRequest.track(
    'spotify:track:song',
    similarTo: similarTo,
  );

  test('plays the album from the song', () {
    expect(SpotifyMenus.playInAlbum(song()), inAlbum(index: 3));
    expect(SpotifyMenus.playInAlbum(song(disc: null)), inAlbum(index: 3));
  });

  test('leaves out the place when the track does not tell it', () {
    expect(SpotifyMenus.playInAlbum(song(disc: 2)), inAlbum());
    expect(SpotifyMenus.playInAlbum(song(number: null)), inAlbum());
    expect(SpotifyMenus.playInAlbum(song(number: 0)), inAlbum());
  });

  test('plays a song without an album alone', () {
    expect(SpotifyMenus.playInAlbum(song(withAlbum: false)), alone);
  });

  test('plays a local file alone', () {
    const String uri = 'spotify:local:artist:album:song:180';
    expect(
      SpotifyMenus.playInAlbum(song(uri: uri)),
      const PlayRequest.track(uri),
    );
  });
}
