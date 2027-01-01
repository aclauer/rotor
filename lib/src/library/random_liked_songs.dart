import 'dart:async';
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
/// loaded aren't asked for again, and the others load at the same time. A
/// page that fails or is late is left out.
class RandomLikedSongs implements ShuffleQueue {
  RandomLikedSongs(this._spotify, this._random);

  /// The most pages one draw takes songs from.
  static const int maxPages = 4;

  /// How long a draw waits for every page before it goes on with those in.
  static const Duration pageWait = Duration(milliseconds: 700);

  /// The songs on a page, as Spotify counts them.
  static const int pageSize = SpotifyWebLibrary.maxPageSize;

  final RotorSpotify _spotify;
  final Random _random;

  @override
  List<String> get uris => _uris;
  List<String> _uris = const <String>[];

  @override
  Future<List<String>> draw({required bool Function() isWanted}) async {
    final CachedList<SpotifyTrack> list = _spotify.savedTracks;
    final List<SpotifyTrack> pool;
    if (list.isComplete && !list.isStale) {
      pool = list.items.toList();
    } else {
      // The first page says how many songs there are.
      final SpotifyPage<SpotifyTrack>? first = list.listedTotal == null
          ? await _library.savedTracksFrom(0)
          : null;
      final int total = first?.total ?? list.listedTotal ?? 0;
      final List<int> chosen = List<int>.generate(
        (total / pageSize).ceil(),
        (int page) => page,
      )..shuffle(_random);
      pool = isWanted()
          ? await _arrived(<Future<List<SpotifyTrack>>>[
              for (final int page in chosen.take(maxPages))
                page == 0 && first != null
                    ? Future<List<SpotifyTrack>>.value(first.items)
                    : _page(list, page),
            ])
          : const <SpotifyTrack>[];
    }
    final List<String> songs = <String>{
      for (final SpotifyTrack track in pool)
        if (track.uri.startsWith('spotify:track:')) track.uri,
    }.toList()..shuffle(_random);
    return _uris = List<String>.unmodifiable(songs.take(SpotifyMenus.maxQueue));
  }

  // For one attempt to play, so its requests end soon after it does.
  SpotifyLibrary get _library => _spotify.quickLibrary;

  /// The songs of the [pages] that arrive. It waits for all of them for
  /// [pageWait], then only until there are any songs. Fails when every page
  /// did.
  static Future<List<SpotifyTrack>> _arrived(
    List<Future<List<SpotifyTrack>>> pages,
  ) {
    final Completer<List<SpotifyTrack>> done = Completer<List<SpotifyTrack>>();
    final List<SpotifyTrack> songs = <SpotifyTrack>[];
    int left = pages.length;
    int failed = 0;
    bool waited = false;
    Object? lastError;
    late final Timer timer;
    void check() {
      if (done.isCompleted || (left > 0 && !(waited && songs.isNotEmpty))) {
        return;
      }
      timer.cancel();
      final Object? error = lastError;
      if (error != null && failed == pages.length) {
        done.completeError(error);
      } else {
        done.complete(List<SpotifyTrack>.of(songs));
      }
    }

    timer = Timer(pageWait, () {
      waited = true;
      check();
    });
    for (final Future<List<SpotifyTrack>> page in pages) {
      page.then(
        (List<SpotifyTrack> arrived) {
          left--;
          songs.addAll(arrived);
          check();
        },
        onError: (Object error) {
          left--;
          failed++;
          lastError = error;
          check();
        },
      );
    }
    check();
    return done.future;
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
    return (await _library.savedTracksFrom(start)).items;
  }
}
