import 'package:flutter/foundation.dart';

/// A song found by its name, to find others like it: its title and artists,
/// and nothing else about it or the user.
@immutable
class SongName {
  const SongName({required this.title, required this.artists});

  final String title;

  /// The artists, the main one first.
  final List<String> artists;

  /// The ways the song's artists may be written as one name: all of them
  /// first, then only the main one.
  List<String> get credits {
    if (artists.length < 2) {
      return artists;
    }
    final String last = artists.last;
    final String others = artists.sublist(0, artists.length - 1).join(', ');
    return <String>['$others & $last', artists.first];
  }

  @override
  bool operator ==(Object other) =>
      other is SongName &&
      other.title == title &&
      listEquals(other.artists, artists);

  @override
  int get hashCode => Object.hash(title, Object.hashAll(artists));
}
