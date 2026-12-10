import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One day's album: its URI and, once its songs have loaded, its last
/// song's URI, which says whether the album was played to the end.
@immutable
class DayPick {
  const DayPick({required this.albumUri, this.lastTrackUri});

  final String albumUri;
  final String? lastTrackUri;

  Map<String, Object?> toJson() => <String, Object?>{
    'album': albumUri,
    'last': ?lastTrackUri,
  };

  /// Reads [toJson]'s map, or returns null if it isn't one.
  static DayPick? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final Object? album = json['album'];
    final Object? last = json['last'];
    if (album is! String || album.isEmpty) {
      return null;
    }
    return DayPick(albumUri: album, lastTrackUri: last is String ? last : null);
  }

  @override
  bool operator ==(Object other) =>
      other is DayPick &&
      other.albumUri == albumUri &&
      other.lastTrackUri == lastTrackUri;

  @override
  int get hashCode => Object.hash(albumUri, lastTrackUri);
}

/// What Album of the Day keeps on the phone: the recent days' albums, and
/// the streak of days whose album was played to its last song, as the day
/// it reached ([runEnd]) and how many days long it is ([runLength]).
///
/// Days are [HistoryRules.dateOf] dates: midnight UTC of the local
/// calendar date.
@immutable
class AlbumOfTheDayState {
  AlbumOfTheDayState({
    this.user,
    Map<DateTime, DayPick> picks = const <DateTime, DayPick>{},
    this.runEnd,
    this.runLength = 0,
  }) : picks = Map<DateTime, DayPick>.unmodifiable(picks);

  /// The document format.
  static const int version = 1;

  /// The Spotify user the state belongs to, or null if unknown.
  final String? user;

  /// Each recent day's album.
  final Map<DateTime, DayPick> picks;

  /// The last day of the streak, or null before the first finished day.
  final DateTime? runEnd;

  /// How many days in a row, up to [runEnd], had their album finished.
  final int runLength;

  AlbumOfTheDayState copyWith({
    Map<DateTime, DayPick>? picks,
    DateTime? runEnd,
    int? runLength,
  }) => AlbumOfTheDayState(
    user: user,
    picks: picks ?? this.picks,
    runEnd: runEnd ?? this.runEnd,
    runLength: runLength ?? this.runLength,
  );

  String encode() => jsonEncode(<String, Object?>{
    'version': version,
    'user': ?user,
    'picks': <String, Object?>{
      for (final MapEntry<DateTime, DayPick> pick in picks.entries)
        _dayKey(pick.key): pick.value.toJson(),
    },
    if (runEnd case final DateTime end) 'runEnd': _dayKey(end),
    'runLength': runLength,
  });

  /// Reads [encode]'s document, or returns null if it isn't one.
  static AlbumOfTheDayState? decode(String document) {
    final Object? json;
    try {
      json = jsonDecode(document);
    } on FormatException {
      return null;
    }
    if (json is! Map<String, Object?> || json['version'] != version) {
      return null;
    }
    final Object? user = json['user'];
    final Object? picks = json['picks'];
    final Object? runEnd = json['runEnd'];
    final Object? runLength = json['runLength'];
    final DateTime? end = runEnd is String ? _parseDay(runEnd) : null;
    return AlbumOfTheDayState(
      user: user is String ? user : null,
      picks: <DateTime, DayPick>{
        if (picks is Map<String, Object?>)
          for (final MapEntry<String, Object?> entry in picks.entries)
            if ((_parseDay(entry.key), DayPick.tryParse(entry.value)) case (
              final DateTime day,
              final DayPick pick,
            ))
              day: pick,
      },
      runEnd: end,
      runLength: end != null && runLength is int && runLength > 0
          ? runLength
          : 0,
    );
  }

  static String _dayKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  static DateTime? _parseDay(String key) {
    final List<String> parts = key.split('-');
    if (parts.length != 3) {
      return null;
    }
    final int? year = int.tryParse(parts[0]);
    final int? month = int.tryParse(parts[1]);
    final int? day = int.tryParse(parts[2]);
    return year == null || month == null || day == null
        ? null
        : DateTime.utc(year, month, day);
  }
}

/// The rules of Album of the Day, all pure, so they don't depend on the
/// store, the clock or the network.
abstract final class AlbumOfTheDayRules {
  /// How many days of picks are kept: the days the history can tell about.
  static const int keepDays = HistoryRules.keepDays + 1;

  /// A number in [0, 1) that depends only on [day], the same on every
  /// phone and every launch, to pick the day's album with.
  static double draw(DateTime day) {
    // FNV-1a over the date, then a 32-bit mix, so neighbouring days land
    // far apart.
    int hash = 0x811c9dc5;
    for (final int unit in AlbumOfTheDayState._dayKey(day).codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    hash ^= hash >> 16;
    hash = (hash * 0x85ebca6b) & 0xffffffff;
    hash ^= hash >> 13;
    hash = (hash * 0xc2b2ae35) & 0xffffffff;
    hash ^= hash >> 16;
    return hash / 0x100000000;
  }

  /// Whether [play] was a song of [album]: played from the album, or on an
  /// album of the same name by one of its artists. The history keeps
  /// albums and artists by name.
  static bool isFrom(HistoryPlay play, SpotifyAlbum album) {
    if (play.contextUri == album.uri) {
      return true;
    }
    if (play.album != album.name) {
      return false;
    }
    return album.artists.any(
      (SpotifyArtist artist) => play.artists.contains(artist.name),
    );
  }

  /// How likely [album] is to be picked on [day], from 0 to 1: 1 when the
  /// history has no play of it, less the more recently it was played.
  static double weight(
    SpotifyAlbum album,
    DateTime day,
    Iterable<HistoryPlay> plays, {
    LocalTime localTime = _deviceLocalTime,
  }) {
    DateTime? last;
    for (final HistoryPlay play in plays) {
      if (isFrom(play, album)) {
        final DateTime date = HistoryRules.dateOf(play.playedAt, localTime);
        if (last == null || date.isAfter(last)) {
          last = date;
        }
      }
    }
    if (last == null) {
      return 1;
    }
    final int daysAgo = day.difference(last).inDays.clamp(0, keepDays);
    // Played today weighs least, never nothing, so a library played in
    // full still has an album of the day.
    return (daysAgo + 1) / (keepDays + 2);
  }

  /// The album of [day] among [albums]: picked by [draw], weighted by
  /// [weight], so albums not played lately come up more often. With an
  /// empty history every album is as likely. The same albums, day and
  /// history always give the same album, in any order. Null without
  /// albums.
  static SpotifyAlbum? pick(
    List<SpotifyAlbum> albums,
    DateTime day,
    Iterable<HistoryPlay> plays, {
    LocalTime localTime = _deviceLocalTime,
  }) {
    final Map<String, SpotifyAlbum> byUri = <String, SpotifyAlbum>{
      for (final SpotifyAlbum album in albums) album.uri: album,
    };
    if (byUri.isEmpty) {
      return null;
    }
    final List<SpotifyAlbum> sorted = byUri.values.toList()
      ..sort((SpotifyAlbum a, SpotifyAlbum b) => a.uri.compareTo(b.uri));
    final List<HistoryPlay> history = plays.toList();
    final List<double> weights = <double>[
      for (final SpotifyAlbum album in sorted)
        weight(album, day, history, localTime: localTime),
    ];
    final double total = weights.fold(0, (double sum, double w) => sum + w);
    double target = draw(day) * total;
    for (int i = 0; i < sorted.length; i++) {
      target -= weights[i];
      if (target < 0) {
        return sorted[i];
      }
    }
    return sorted.last;
  }

  /// The days among [picks] whose album was played to its last song: a
  /// play of that song recorded that day, or recorded after midnight in a
  /// listening session ([HistoryRules.sessions]) that started that day, so
  /// an album played late into the night still counts for its day.
  static Set<DateTime> finishedDays(
    Map<DateTime, DayPick> picks,
    Iterable<HistoryPlay> plays, {
    LocalTime localTime = _deviceLocalTime,
  }) {
    final List<HistoryPlay> sorted = plays.toList()
      ..sort(
        (HistoryPlay a, HistoryPlay b) => a.playedAt.compareTo(b.playedAt),
      );
    final Set<DateTime> finished = <DateTime>{};
    for (final HistorySession session in HistoryRules.sessions(sorted)) {
      final DateTime started = HistoryRules.dateOf(session.start, localTime);
      for (final HistoryPlay play in session.plays) {
        final DateTime recorded = HistoryRules.dateOf(play.playedAt, localTime);
        for (final DateTime day in <DateTime>{recorded, started}) {
          final String? last = picks[day]?.lastTrackUri;
          if (last != null && last == play.trackUri) {
            finished.add(day);
          }
        }
      }
    }
    return finished;
  }

  /// [state]'s streak with the [finished] days added: a day right after
  /// the streak's last day makes it a day longer; a later one starts a new
  /// streak of one; one already counted changes nothing.
  static AlbumOfTheDayState advance(
    AlbumOfTheDayState state,
    Iterable<DateTime> finished,
  ) {
    DateTime? end = state.runEnd;
    int length = state.runLength;
    final List<DateTime> days = finished.toList()..sort();
    for (final DateTime day in days) {
      if (end != null && !day.isAfter(end)) {
        continue;
      }
      length = end != null && day.difference(end).inDays == 1 ? length + 1 : 1;
      end = day;
    }
    return AlbumOfTheDayState(
      user: state.user,
      picks: state.picks,
      runEnd: end,
      runLength: length,
    );
  }

  /// How many days in a row the album of the day was finished, as of
  /// [today]: the streak while it reaches today or yesterday (today's album
  /// may still be playing), else 0.
  static int streak(AlbumOfTheDayState state, DateTime today) {
    final DateTime? end = state.runEnd;
    if (end == null) {
      return 0;
    }
    final int sinceEnd = today.difference(end).inDays;
    return sinceEnd == 0 || sinceEnd == 1 ? state.runLength : 0;
  }

  /// [picks] without the days before the [keepDays] up to [today].
  static Map<DateTime, DayPick> prune(
    Map<DateTime, DayPick> picks,
    DateTime today,
  ) => <DateTime, DayPick>{
    for (final MapEntry<DateTime, DayPick> pick in picks.entries)
      if (today.difference(pick.key).inDays < keepDays) pick.key: pick.value,
  };

  /// The detail of the album's row: "Day 3" during a streak.
  static String streakLabel(int days) => 'Day $days';
}

DateTime _deviceLocalTime(DateTime utc) => utc.toLocal();

/// Where Album of the Day's state is saved between launches, as one text
/// document.
abstract interface class AlbumOfTheDayStore {
  /// The saved document, or null if nothing was saved.
  Future<String?> read();

  /// Saves [document], replacing what was saved.
  Future<void> write(String document);
}

/// An [AlbumOfTheDayStore] in memory only. Used when nothing else is
/// given, such as in tests.
class MemoryAlbumOfTheDayStore implements AlbumOfTheDayStore {
  MemoryAlbumOfTheDayStore([this.document]);

  /// What was saved last, or null.
  String? document;

  @override
  Future<String?> read() async => document;

  @override
  Future<void> write(String document) async {
    this.document = document;
  }
}

/// An [AlbumOfTheDayStore] backed by `shared_preferences`, under one key.
class SharedPreferencesAlbumOfTheDayStore implements AlbumOfTheDayStore {
  SharedPreferencesAlbumOfTheDayStore({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  /// The key the document is saved under.
  static const String key = 'albumOfTheDay';

  final SharedPreferencesAsync _preferences;

  @override
  Future<String?> read() => _preferences.getString(key);

  @override
  Future<void> write(String document) => _preferences.setString(key, document);
}

/// Music → Album of the Day: one saved album a day, which plays in track
/// order, with the streak of days whose album was played to the end.
abstract final class AlbumOfTheDay {
  static const String title = 'Album of the Day';

  /// The screen's rows, behind the login.
  static ListSource source(BuildContext context) {
    final RotorSpotify? spotify = SpotifyScope.maybeOf(context);
    if (spotify == null) {
      return MessageListSource(
        const SpotifyNotLoggedIn(),
        SpotifyMenus.noSpotifyMessage,
      );
    }
    return AlbumOfTheDaySource(spotify);
  }
}

/// The rows of the Album of the Day screen: the day's album, with the
/// streak as its detail, which plays from its first song with shuffle off.
///
/// It waits for the saved albums, all of them, so every album can be
/// picked, then for the picked album's songs, to know its first and last
/// song. Today's album is kept in the [AlbumOfTheDayStore], so it stays the
/// same all day, even as the history or the library changes, unless it's
/// no longer saved.
class AlbumOfTheDaySource extends ChangeNotifier implements ListSource {
  AlbumOfTheDaySource(this.spotify) {
    _albums = spotify.savedAlbums..addListener(_listChanged);
    unawaited(_run());
  }

  final RotorSpotify spotify;

  late final CachedList<SpotifyAlbum> _albums;
  CachedList<SpotifyTrack>? _tracks;
  ListRows _value = ListRows.loading;
  bool _running = false;
  bool _disposed = false;

  @override
  ListRows get value => _value;

  @override
  void request(int count) {
    // Only a turn past the last row asks after an error: try again.
    if (_value.error != null && !_running) {
      unawaited(_run());
    }
  }

  void _listChanged() {
    // A refresh of the saved albums, such as after one is removed, may
    // take away today's album: pick again once it's in.
    if (!_running && _albums.isStale && _value.error == null) {
      unawaited(_run());
    }
  }

  Future<void> _run() async {
    _running = true;
    _set(ListRows.loading);
    try {
      final ListeningHistory history = spotify.history;
      await history.load();
      await _albums.loadAtLeast(_everything);
      final List<SpotifyAlbum> albums = _albums.items;
      if (albums.isEmpty) {
        _set(const ListRows(emptyMessage: SpotifyMenus.noAlbumsMessage));
        return;
      }
      final DateTime today = HistoryRules.dateOf(spotify.clock());
      AlbumOfTheDayState state = await spotify.albumOfTheDayState();
      final DayPick? kept = state.picks[today];
      SpotifyAlbum? album;
      if (kept != null) {
        for (final SpotifyAlbum saved in albums) {
          if (saved.uri == kept.albumUri) {
            album = saved;
            break;
          }
        }
      }
      album ??= AlbumOfTheDayRules.pick(albums, today, history.plays);
      final CachedList<SpotifyTrack> tracks = spotify.albumTracks(album!);
      if (!identical(tracks, _tracks)) {
        _tracks?.removeListener(_noop);
        // Listening keeps the songs loading until they're all in.
        _tracks = tracks..addListener(_noop);
      }
      await tracks.loadAtLeast(_everything);
      final List<SpotifyTrack> songs = tracks.items;
      state = state.copyWith(
        picks: AlbumOfTheDayRules.prune(<DateTime, DayPick>{
          ...state.picks,
          today: DayPick(
            albumUri: album.uri,
            lastTrackUri: songs.isEmpty ? null : songs.last.uri,
          ),
        }, today),
      );
      state = AlbumOfTheDayRules.advance(
        state,
        AlbumOfTheDayRules.finishedDays(state.picks, history.plays),
      );
      await spotify.saveAlbumOfTheDayState(state);
      final int streak = AlbumOfTheDayRules.streak(state, today);
      _set(ListRows(items: <ListItem>[_row(album, songs, streak)]));
    } on Exception catch (error) {
      _set(ListRows(error: error, errorMessage: libraryErrorMessage(error)));
    } finally {
      _running = false;
    }
  }

  ListItem _row(SpotifyAlbum album, List<SpotifyTrack> songs, int streak) =>
      ListItem(
        title: album.name,
        detail: streak > 0
            ? AlbumOfTheDayRules.streakLabel(streak)
            : _artistNames(album),
        art: SpotifyArt(album.images),
        startsPlayback: songs.isNotEmpty,
        onSelect: songs.isEmpty
            ? null
            : (BuildContext context) =>
                  SpotifyMenus.playAlbum(context, album, songs),
      );

  static String? _artistNames(SpotifyAlbum album) {
    final String names = album.artists
        .map((SpotifyArtist artist) => artist.name)
        .join(', ');
    return names.isEmpty ? null : names;
  }

  // As many items as a list can have: every page.
  static const int _everything = 1 << 30;

  static void _noop() {}

  void _set(ListRows rows) {
    if (_disposed) {
      return;
    }
    _value = rows;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _albums.removeListener(_listChanged);
    _tracks?.removeListener(_noop);
    super.dispose();
  }
}
