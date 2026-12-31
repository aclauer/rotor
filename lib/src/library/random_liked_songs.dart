import 'dart:math';

import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// Random songs from all of the liked songs, however few are loaded.
///
/// It draws up to [maxPages] random pages of the whole list, mixes their
/// songs and keeps [SpotifyMenus.maxQueue]. Every page is as likely as any
/// other, so an old like comes up as often as a new one. Pages already
/// loaded aren't asked for again, and the others load at the same time.
class RandomLikedSongs implements ShuffleQueue {
  RandomLikedSongs(this._spotify, this._random);

  /// The most pages one draw takes songs from.
  static const int maxPages = 4;

  /// The songs on a page, as Spotify counts them.
  static const int pageSize = SpotifyWebLibrary.maxPageSize;

  final RotorSpotify _spotify;
  final Random _random;

  @override
  List<String> get uris => _uris;
  List<String> _uris = const <String>[];

  @override
  Future<List<String>> draw() async {
    final CachedList<SpotifyTrack> list = _spotify.savedTracks;
    if (list.listedTotal == null) {
      // The first page says how many there are.
      await list.loadAtLeast(1);
    }
    final List<SpotifyTrack> pool;
    if (list.isComplete && !list.isStale) {
      pool = list.items.toList();
    } else {
      final int pages = ((list.listedTotal ?? 0) / pageSize).ceil();
      final List<int> chosen = List<int>.generate(pages, (int page) => page)
        ..shuffle(_random);
      pool = <SpotifyTrack>[
        for (final List<SpotifyTrack> songs in await Future.wait(
          chosen.take(maxPages).map((int page) => _page(list, page)),
        ))
          ...songs,
      ];
    }
    final List<String> songs = <String>{
      for (final SpotifyTrack track in pool)
        if (track.uri.startsWith('spotify:track:')) track.uri,
    }.toList()..shuffle(_random);
    return _uris = List<String>.unmodifiable(songs.take(SpotifyMenus.maxQueue));
  }

  /// The songs of page number [page], from [list] if it has them all.
  Future<List<SpotifyTrack>> _page(
    CachedList<SpotifyTrack> list,
    int page,
  ) async {
    final int start = page * pageSize;
    final int end = start + pageSize;
    final int? last = list.items.lastOrNull?.position;
    if (!list.isStale && last != null && last >= end - 1) {
      return <SpotifyTrack>[
        for (final SpotifyTrack track in list.items)
          if (track.position case final int position
              when position >= start && position < end)
            track,
      ];
    }
    return (await _spotify.library.savedTracksFrom(start)).items;
  }
}
