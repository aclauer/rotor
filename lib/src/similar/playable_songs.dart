import 'package:rotor/src/similar/similar_songs.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

/// What Spotify is asked about songs found elsewhere.
abstract final class PlayableSongs {
  /// How many songs are looked at to find one that can play.
  static const int maxChecks = 3;

  /// [songs] from the first one on that Spotify has under the same title and
  /// can play for the user. It takes one request for each song looked at,
  /// usually one in all. None when the first [maxChecks] can't play, or once
  /// [cancelled]. Throws when Spotify can't be asked. Nothing is kept.
  ///
  /// The songs after that one aren't checked.
  static Future<List<SimilarSong>> from(
    SpotifyWebApi api,
    List<SimilarSong> songs,
    Cancellation cancelled,
  ) async {
    for (final (int i, SimilarSong song) in songs.take(maxChecks).indexed) {
      if (cancelled.isCancelled) {
        break;
      }
      final SpotifyTrack? track;
      try {
        track = SpotifyTrack.tryParse(
          await api.getJson(
            api.endpoint(
              'tracks/${song.uri.split(':').last}',
              // The user's country, so Spotify says whether the song can play
              // there, or swaps in a copy that can.
              <String, String>{'market': 'from_token'},
            ),
          ),
        );
      } on SpotifyApiNotFound {
        continue;
      }
      if (track != null && SimilarPicker.sameTitle(track.name, song.title)) {
        return <SimilarSong>[
          SimilarSong(uri: track.uri, title: track.name, artist: song.artist),
          ...songs.skip(i + 1),
        ];
      }
    }
    return const <SimilarSong>[];
  }

  /// The songs of the album at [albumUri], in order. It's one request for
  /// most albums.
  static Future<List<SpotifyTrack>> ofAlbum(
    SpotifyLibrary library,
    String albumUri,
  ) async {
    final List<SpotifyTrack> songs = <SpotifyTrack>[];
    SpotifyPage<SpotifyTrack>? page = await library.albumTracks(
      SpotifyAlbum(id: albumUri.split(':').last, uri: albumUri, name: ''),
    );
    while (page != null) {
      songs.addAll(page.items);
      page = page.hasNext ? await page.next() : null;
    }
    return songs;
  }
}
