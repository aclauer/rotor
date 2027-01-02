import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/lyrics/lyrics.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where the lyrics looked up are kept between launches, as one text
/// document. [LyricsLibrary] decides what the text holds.
abstract interface class LyricsStore {
  /// The saved document, or null if nothing was saved.
  Future<String?> read();

  /// Saves [document], replacing what was saved, or removes it when null.
  Future<void> write(String? document);
}

/// A [LyricsStore] in memory only, such as for tests.
class MemoryLyricsStore implements LyricsStore {
  MemoryLyricsStore([this.document]);

  /// What was saved last, or null.
  String? document;

  @override
  Future<String?> read() async => document;

  @override
  Future<void> write(String? document) async {
    this.document = document;
  }
}

/// A [LyricsStore] backed by `shared_preferences`: `NSUserDefaults` on iOS
/// and `DataStore` on Android, under one key.
class SharedPreferencesLyricsStore implements LyricsStore {
  SharedPreferencesLyricsStore({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  /// The key the document is saved under.
  static const String key = 'lyrics';

  final SharedPreferencesAsync _preferences;

  @override
  Future<String?> read() => _preferences.getString(key);

  @override
  Future<void> write(String? document) => document == null
      ? _preferences.remove(key)
      : _preferences.setString(key, document);
}

// Whether [saved] or only kept in memory.
typedef _Kept = ({LyricsText lyrics, DateTime until, bool saved});

/// The lyrics of songs, looked up in a [LyricsSource] once each and kept on
/// the phone.
///
/// The most recently shown are kept, up to [maxSongs] songs and
/// [maxCharacters] characters in all. Lyrics are kept for [keepFor], so
/// corrections arrive. A song without any, and [LyricsText.isProvisional]
/// ones, are kept only for [keepUnsureFor], since better may be found soon.
/// A failed lookup isn't kept, and neither is one song larger than
/// [maxSongCharacters], which would push out many.
///
/// The lyrics kept tell what the user listened to, so logging out, when
/// [loggedIn] turns false, forgets them all, and lyrics opened while logged
/// out stay in memory only.
class LyricsLibrary {
  LyricsLibrary({required this._source, LyricsStore? store, this.loggedIn})
    : _store = store ?? MemoryLyricsStore() {
    loggedIn?.addListener(_loginChanged);
  }

  /// Whether the user is logged in. Without it, they always count as such.
  final ValueListenable<bool>? loggedIn;

  bool get _isLoggedIn => loggedIn?.value ?? true;

  void _loginChanged() {
    if (!_isLoggedIn) {
      unawaited(clear());
    }
  }

  static const int maxSongs = 50;
  static const int maxCharacters = 200000;
  static const int maxSongCharacters = 50000;
  static const Duration keepFor = Duration(days: 30);
  static const Duration keepUnsureFor = Duration(days: 1);

  final LyricsSource _source;
  final LyricsStore _store;

  // Least recently shown first, by track URI.
  final LinkedHashMap<String, _Kept> _songs = LinkedHashMap<String, _Kept>();
  final Map<String, Future<Lyrics>> _loading = <String, Future<Lyrics>>{};
  Future<void>? _restored;
  int _session = 0;

  /// The lyrics kept for the track [uri], or null when they have to be
  /// looked up.
  Future<Lyrics?> kept(String uri) async {
    await (_restored ??= _restore());
    final _Kept? song = _songs.remove(uri);
    if (song == null || _isStale(song)) {
      return null;
    }
    // Now the most recently shown. Saved with the next song looked up:
    // writing the whole document for the order alone isn't worth it.
    _songs[uri] = song;
    return song.lyrics.parse();
  }

  /// The lyrics of the track [uri], known as [song]: the ones kept, or
  /// looked up. Two calls for a track at once share one lookup. Throws a
  /// [LyricsFailure] when they can't be loaded.
  Future<Lyrics> load(String uri, SongFacts song) {
    final Future<Lyrics>? loading = _loading[uri];
    if (loading != null) {
      return loading;
    }
    late final Future<Lyrics> started;
    started = _load(uri, song).whenComplete(() {
      if (_loading[uri] == started) {
        unawaited(_loading.remove(uri));
      }
    });
    return _loading[uri] = started;
  }

  Future<Lyrics> _load(String uri, SongFacts song) async {
    final int session = _session;
    final bool saved = _isLoggedIn;
    final Lyrics? known = await kept(uri);
    if (known != null) {
      return known;
    }
    final LyricsText found = await _source.find(song);
    if (session == _session && found.text.length <= maxSongCharacters) {
      final bool isSure = found.kind != LyricsKind.none && !found.isProvisional;
      _songs[uri] = (
        lyrics: found,
        until: clock.now().add(isSure ? keepFor : keepUnsureFor),
        saved: saved,
      );
      _trim();
      if (saved) {
        await _save();
      }
    }
    return found.parse();
  }

  /// Forgets every song, such as after a logout. Lookups under way aren't
  /// kept.
  Future<void> clear() async {
    _session++;
    _songs.clear();
    _loading.clear();
    // Nothing saved is read after this.
    _restored = Future<void>.value();
    await _save();
  }

  bool _isStale(_Kept song) {
    final Duration left = song.until.difference(clock.now());
    // More left than lyrics are ever kept for means the phone's clock was
    // moved back.
    return left.isNegative || left > keepFor;
  }

  void _trim() {
    int characters = _songs.values.fold(
      0,
      (int sum, _Kept song) => sum + song.lyrics.text.length,
    );
    while (_songs.length > maxSongs || characters > maxCharacters) {
      final _Kept oldest = _songs.remove(_songs.keys.first)!;
      characters -= oldest.lyrics.text.length;
    }
  }

  Future<void> _restore() async {
    final int session = _session;
    try {
      final String? document = await _store.read();
      if (document == null || session != _session) {
        return;
      }
      final Object? json = jsonDecode(document);
      final Object? songs = json is Map<String, Object?> ? json['songs'] : null;
      if (songs is! List<Object?>) {
        return;
      }
      for (final Object? song in songs) {
        if (song case <String, Object?>{
          'uri': final String uri,
          'until': final int until,
          'kind': final String kind,
          'text': final String text,
        }) {
          final LyricsKind? known = LyricsKind.values.asNameMap()[kind];
          if (known != null) {
            _songs[uri] = (
              lyrics: LyricsText(known, text),
              until: DateTime.fromMillisecondsSinceEpoch(until),
              saved: true,
            );
          }
        }
      }
      _trim();
    } on Object {
      // Only a cache: the songs are looked up again.
      debugPrint("The kept lyrics couldn't be read; starting again.");
    }
  }

  Future<void> _save() async {
    final List<MapEntry<String, _Kept>> songs = _songs.entries
        .where((MapEntry<String, _Kept> song) => song.value.saved)
        .toList();
    try {
      await _store.write(
        songs.isEmpty
            ? null
            : jsonEncode(<String, Object?>{
                'songs': <Object?>[
                  for (final MapEntry<String, _Kept>(
                        key: String uri,
                        value: _Kept song,
                      )
                      in songs)
                    <String, Object?>{
                      'uri': uri,
                      'until': song.until.millisecondsSinceEpoch,
                      'kind': song.lyrics.kind.name,
                      'text': song.lyrics.text,
                    },
                ],
              }),
      );
    } on Object {
      debugPrint("The lyrics couldn't be saved.");
    }
  }
}

/// Provides a [LyricsLibrary] to the widgets below it.
class LyricsScope extends InheritedWidget {
  const LyricsScope({required this.lyrics, required super.child, super.key});

  final LyricsLibrary lyrics;

  /// The closest [LyricsLibrary] above [context], or null.
  static LyricsLibrary? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<LyricsScope>()?.lyrics;

  @override
  bool updateShouldNotify(LyricsScope oldWidget) => lyrics != oldWidget.lyrics;
}
