import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/playback/playback.dart';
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
    album: withAlbum
        ? SpotifyAlbum(id: 'album', uri: 'spotify:album:album', name: 'Album')
        : null,
    discNumber: disc,
    trackNumber: number,
  );

  const PlayRequest inAlbum = PlayRequest.inContext(
    contextUri: 'spotify:album:album',
    trackUri: 'spotify:track:song',
    index: 3,
    trackName: 'Song',
  );
  const PlayRequest alone = PlayRequest.track('spotify:track:song');

  test('plays the album from the song', () {
    expect(SpotifyMenus.playInAlbum(song()), inAlbum);
    expect(SpotifyMenus.playInAlbum(song(disc: null)), inAlbum);
  });

  test('plays a song alone when its place in the album is not known', () {
    expect(SpotifyMenus.playInAlbum(song(disc: 2)), alone);
    expect(SpotifyMenus.playInAlbum(song(number: null)), alone);
    expect(SpotifyMenus.playInAlbum(song(number: 0)), alone);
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
