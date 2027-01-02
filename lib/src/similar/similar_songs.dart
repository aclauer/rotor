import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/similar/song_name.dart';

/// A song like another one.
@immutable
class SimilarSong {
  const SimilarSong({
    required this.uri,
    required this.title,
    required this.artist,
  });

  /// Its Spotify URI.
  final String uri;
  final String title;
  final String artist;

  @override
  bool operator ==(Object other) =>
      other is SimilarSong &&
      other.uri == uri &&
      other.title == title &&
      other.artist == artist;

  @override
  int get hashCode => Object.hash(uri, title, artist);

  @override
  String toString() => 'SimilarSong($uri)';
}

/// Ends a search that is no longer wanted.
class Cancellation {
  final Completer<void> _cancelled = Completer<void>();

  bool get isCancelled => _cancelled.isCompleted;

  /// Completes once it's cancelled.
  Future<void> get whenCancelled => _cancelled.future;

  void cancel() {
    if (!isCancelled) {
      _cancelled.complete();
    }
  }
}

/// No similar songs because the service couldn't be asked, such as while
/// offline, or the search was cancelled, rather than because it knows none.
class SimilarSongsUnavailable implements Exception {
  const SimilarSongsUnavailable();
}

/// Finds songs like another one.
abstract interface class SimilarSongsSource {
  /// Songs like [song], the most similar first, or none. Throws
  /// [SimilarSongsUnavailable] when it can't tell. Once [cancelled], it sends
  /// nothing more, ends the request that runs, and throws it too.
  Future<List<SimilarSong>> find(
    SongName song, {
    required Cancellation cancelled,
  });
}

/// Chooses among similar songs.
abstract final class SimilarPicker {
  /// The most songs by one artist.
  static const int maxPerArtist = 2;

  static final RegExp _guests = RegExp(
    r'\s+(?:feat\.?|ft\.?|featuring|with|x|vs\.?|and)\s+|\s*[,&/;]\s*',
    caseSensitive: false,
  );

  /// The first artist in [credit], as it's compared.
  static String _mainArtist(String credit) {
    final String first = credit.trim().split(_guests).first;
    return LrclibSource.nameKey(first.isEmpty ? credit : first);
  }

  static String _titleKey(String title) =>
      LrclibSource.nameKey(LrclibSource.plainTitle(title));

  /// At most [max] of [found], in their order: never [song] in another
  /// version, no song twice, and at most [maxPerArtist] by one artist, the
  /// artist of [song] included.
  static List<T> pick<T>(
    Iterable<T> found, {
    required SongName song,
    required int max,
    required String Function(T) title,
    required String Function(T) artist,
  }) {
    final String own = _titleKey(song.title);
    final String ownArtist = _mainArtist(song.artists.first);
    bool isItself(String name, String by) =>
        name == own ||
        (by == ownArtist && (name.startsWith(own) || own.startsWith(name)));
    final Set<(String, String)> seen = <(String, String)>{};
    final Map<String, int> byArtist = <String, int>{};
    final List<T> picked = <T>[];
    for (final T item in found) {
      if (picked.length == max) {
        break;
      }
      final String name = _titleKey(title(item));
      final String by = _mainArtist(artist(item));
      final int count = byArtist[by] ?? 0;
      if (isItself(name, by) ||
          count == maxPerArtist ||
          !seen.add((name, by))) {
        continue;
      }
      byArtist[by] = count + 1;
      picked.add(item);
    }
    return picked;
  }

  /// Whether [a] and [b] name the same song, where one may say more, such as
  /// the film it's from.
  static bool sameTitle(String a, String b) {
    final String one = _titleKey(a);
    final String two = _titleKey(b);
    return one.startsWith(two) || two.startsWith(one);
  }
}
