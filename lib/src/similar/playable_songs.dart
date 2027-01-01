import 'package:flutter/foundation.dart';

import 'package:rotor/src/similar/similar_songs.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

/// Which of some similar songs the user can play on Spotify.
abstract final class PlayableSongs {
  /// The most songs Spotify takes in one request.
  static const int maxSongs = 50;

  /// The songs of [songs] that Spotify has under the same title and can play
  /// for the user, in the same order. It's one request. If it fails, they
  /// are all taken to be playable. Nothing is kept.
  static Future<List<SimilarSong>> check(
    SpotifyWebApi api,
    List<SimilarSong> songs,
  ) async {
    final List<SimilarSong> asked = songs.take(maxSongs).toList();
    if (asked.isEmpty) {
      return asked;
    }
    final Object? tracks;
    try {
      final Map<String, Object?> answer = await api.getJson(
        api.endpoint('tracks', <String, String>{
          'ids': asked
              .map((SimilarSong song) => song.uri.split(':').last)
              .join(','),
          // The user's country, so Spotify says what can't play there, and
          // swaps in playable copies.
          'market': 'from_token',
        }),
      );
      tracks = answer['tracks'];
    } on Object catch (error) {
      debugPrint("Similar songs: couldn't check them: ${error.runtimeType}");
      return asked;
    }
    if (tracks is! List<Object?> || tracks.length != asked.length) {
      return asked;
    }
    return <SimilarSong>[
      for (final (int i, SimilarSong song) in asked.indexed)
        if (SpotifyTrack.tryParse(tracks[i]) case final SpotifyTrack track
            when SimilarPicker.sameTitle(track.name, song.title))
          SimilarSong(uri: track.uri, title: track.name, artist: song.artist),
    ];
  }
}
