import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One day's album, as saved: enough of the album to show and play it
/// without loading the saved albums, and, once its songs have loaded, its
/// last song and how many songs it has, which say whether it was played to
/// the end.
@immutable
class DayPick {
  const DayPick({required this.album, this.lastTrackUri, this.trackCount});

  final SpotifyAlbum album;
  final String? lastTrackUri;
  final int? trackCount;

  String get albumUri => album.uri;

  Map<String, Object?> toJson() => <String, Object?>{
    'album': albumJson(album),
    'last': ?lastTrackUri,
    'tracks': ?trackCount,
  };

  /// [album] in the Web API's shape, as [SpotifyAlbum.tryParse] reads it.
  static Map<String, Object?> albumJson(SpotifyAlbum album) =>
      <String, Object?>{
        'id': album.id,
        'uri': album.uri,
        'name': album.name,
        'artists': <Object?>[
          for (final SpotifyArtist artist in album.artists)
            <String, Object?>{
              'id': artist.id,
              'uri': artist.uri,
              'name': artist.name,
            },
        ],
        'images': <Object?>[
          for (final SpotifyImage image in album.images)
            <String, Object?>{
              'url': image.url,
              'width': ?image.width,
              'height': ?image.height,
            },
        ],
        'total_tracks': ?album.totalTracks,
        'release_date': ?album.releaseDate,
      };

  /// Reads [toJson]'s map, or returns null if it isn't one.
  static DayPick? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final SpotifyAlbum? album = SpotifyAlbum.tryParse(json['album']);
    final Object? last = json['last'];
    final Object? tracks = json['tracks'];
    if (album == null) {
      return null;
    }
    return DayPick(
      album: album,
      lastTrackUri: last is String ? last : null,
      trackCount: tracks is int ? tracks : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DayPick &&
      other.albumUri == albumUri &&
      other.lastTrackUri == lastTrackUri &&
      other.trackCount == trackCount;

  @override
  int get hashCode => Object.hash(albumUri, lastTrackUri, trackCount);
}

/// What Album of the Day keeps on the phone for one user: the recent days'
/// albums, and the streak of days whose album was played to its last song,
/// as the day it reached ([runEnd]) and how many days long it is
/// ([runLength]).
///
/// Days are [HistoryRules.dateOf] dates: midnight UTC of the local
/// calendar date.
@immutable
class AlbumOfTheDayState {
  AlbumOfTheDayState({
    Map<DateTime, DayPick> picks = const <DateTime, DayPick>{},
    this.runEnd,
    this.runLength = 0,
  }) : picks = Map<DateTime, DayPick>.unmodifiable(picks);

  /// The document format.
  static const int version = 2;

  /// Each recent day's album.
  final Map<DateTime, DayPick> picks;

  /// The last day of the streak, or null before the first finished day.
  final DateTime? runEnd;

  /// How many days in a row, up to [runEnd], had their album finished.
  final int runLength;

  AlbumOfTheDayState copyWith({Map<DateTime, DayPick>? picks}) =>
      AlbumOfTheDayState(
        picks: picks ?? this.picks,
        runEnd: runEnd,
        runLength: runLength,
      );

  String encode() => jsonEncode(<String, Object?>{
    'version': version,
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
    final Object? picks = json['picks'];
    final Object? runEnd = json['runEnd'];
    final Object? runLength = json['runLength'];
    final DateTime? end = runEnd is String ? _parseDay(runEnd) : null;
    return AlbumOfTheDayState(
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

/// When the history last saw each album played, worked out in one pass over
/// the plays. A play counts for the album it played from; a play without a
/// context counts for every album of its name by one of its artists, as
/// the history keeps albums and artists by name.
class AlbumPlays {
  AlbumPlays(Iterable<HistoryPlay> plays, {LocalTime? localTime}) {
    final LocalTime local = localTime ?? _deviceLocalTime;
    for (final HistoryPlay play in plays) {
      final DateTime day = HistoryRules.dateOf(play.playedAt, local);
      final String? context = play.contextUri;
      if (context != null) {
        _keepLatest(_byContext, context, day);
      } else if (play.album case final String album) {
        for (final String artist in play.artists) {
          _keepLatest(_byName, _nameKey(album, artist), day);
        }
      }
    }
  }

  final Map<String, DateTime> _byContext = <String, DateTime>{};
  final Map<String, DateTime> _byName = <String, DateTime>{};

  /// The last day [album] was played, or null if the history has none.
  DateTime? lastPlayed(SpotifyAlbum album) {
    DateTime? last = _byContext[album.uri];
    for (final SpotifyArtist artist in album.artists) {
      final DateTime? day = _byName[_nameKey(album.name, artist.name)];
      if (day != null && (last == null || day.isAfter(last))) {
        last = day;
      }
    }
    return last;
  }

  static String _nameKey(String album, String artist) => '$album\u0000$artist';

  static void _keepLatest(Map<String, DateTime> map, String key, DateTime day) {
    final DateTime? current = map[key];
    if (current == null || day.isAfter(current)) {
      map[key] = day;
    }
  }
}

/// The rules of Album of the Day, all pure, so they don't depend on the
/// store, the clock or the network.
abstract final class AlbumOfTheDayRules {
  /// How many days of picks are kept, today included: the days the history
  /// can tell about.
  static const int pickDays = HistoryRules.keepDays + 1;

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

  /// How likely an album last played on [lastPlayed] is to be picked on
  /// [day], from 0 to 1: 1 when the history has no play of it, less the
  /// more recently it was played.
  static double weight(DateTime? lastPlayed, DateTime day) {
    if (lastPlayed == null) {
      return 1;
    }
    final int daysAgo = day.difference(lastPlayed).inDays.clamp(0, pickDays);
    // Played today weighs least, never nothing, so a library played in
    // full still has an album of the day.
    return (daysAgo + 1) / (pickDays + 2);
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
    LocalTime? localTime,
  }) {
    final Map<String, SpotifyAlbum> byUri = <String, SpotifyAlbum>{
      for (final SpotifyAlbum album in albums) album.uri: album,
    };
    if (byUri.isEmpty) {
      return null;
    }
    final List<SpotifyAlbum> sorted = byUri.values.toList()
      ..sort((SpotifyAlbum a, SpotifyAlbum b) => a.uri.compareTo(b.uri));
    final AlbumPlays played = AlbumPlays(plays, localTime: localTime);
    final List<double> weights = <double>[
      for (final SpotifyAlbum album in sorted)
        weight(played.lastPlayed(album), day),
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

  /// The days among [picks] whose album was played to its last song. Each
  /// listening session ([HistoryRules.sessions]) counts for the day its
  /// first song started, so an album played late into the night still
  /// counts for its day, and each play for that one day only.
  ///
  /// The last song counts when it played from the album, or doesn't say where
  /// it played from, and the day's sessions also played more than half of the
  /// album's songs: shuffled, the last song may come first. A play from
  /// somewhere else, such as the liked songs, never does.
  static Set<DateTime> finishedDays(
    Map<DateTime, DayPick> picks,
    Iterable<HistoryPlay> plays, {
    LocalTime? localTime,
  }) {
    final LocalTime local = localTime ?? _deviceLocalTime;
    final List<HistoryPlay> sorted = plays.toList()
      ..sort(
        (HistoryPlay a, HistoryPlay b) => a.playedAt.compareTo(b.playedAt),
      );
    final Map<DateTime, List<HistoryPlay>> playsOf =
        <DateTime, List<HistoryPlay>>{};
    for (final HistorySession session in HistoryRules.sessions(sorted)) {
      final DateTime day = HistoryRules.dateOf(session.start, local);
      (playsOf[day] ??= <HistoryPlay>[]).addAll(session.plays);
    }
    return <DateTime>{
      for (final MapEntry<DateTime, List<HistoryPlay>>(key: day, value: played)
          in playsOf.entries)
        if (picks[day] case final DayPick pick when _finished(pick, played))
          day,
    };
  }

  // Whether the [plays] of a day finished its [pick].
  static bool _finished(DayPick pick, List<HistoryPlay> plays) =>
      pick.lastTrackUri != null &&
      _mostOfAlbum(plays, pick) &&
      plays.any(
        (HistoryPlay play) =>
            play.trackUri == pick.lastTrackUri &&
            (play.contextUri == null || play.contextUri == pick.albumUri),
      );

  // Whether [plays] have more than half of [pick]'s songs, counted by the
  // plays from the album, or from an album of its name.
  static bool _mostOfAlbum(List<HistoryPlay> plays, DayPick pick) {
    final int? count = pick.trackCount;
    if (count == null || count == 0) {
      return false;
    }
    final Set<String> songs = <String>{
      for (final HistoryPlay play in plays)
        if (play.contextUri == pick.albumUri || play.album == pick.album.name)
          play.trackUri,
    };
    return songs.length * 2 > count;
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

  /// [picks] without the days before the [pickDays] up to [today].
  static Map<DateTime, DayPick> prune(
    Map<DateTime, DayPick> picks,
    DateTime today,
  ) => <DateTime, DayPick>{
    for (final MapEntry<DateTime, DayPick> pick in picks.entries)
      if (today.difference(pick.key).inDays < pickDays) pick.key: pick.value,
  };

  /// The detail of the album's row: "Day 3" during a streak.
  static String streakLabel(int days) => 'Day $days';
}

DateTime _deviceLocalTime(DateTime utc) => utc.toLocal();

/// Where each user's Album of the Day state is saved between launches, as
/// one text document per user, so one user's state never replaces
/// another's.
abstract interface class AlbumOfTheDayStore {
  /// User [userId]'s saved document, or null if nothing was saved.
  Future<String?> read(String userId);

  /// Saves [document] as user [userId]'s, replacing what was saved.
  Future<void> write(String userId, String document);
}

/// An [AlbumOfTheDayStore] in memory only. Used when nothing else is
/// given, such as in tests.
class MemoryAlbumOfTheDayStore implements AlbumOfTheDayStore {
  MemoryAlbumOfTheDayStore([Map<String, String>? documents])
    : documents = documents ?? <String, String>{};

  /// What was saved last, by user ID.
  final Map<String, String> documents;

  @override
  Future<String?> read(String userId) async => documents[userId];

  @override
  Future<void> write(String userId, String document) async {
    documents[userId] = document;
  }
}

/// An [AlbumOfTheDayStore] backed by `shared_preferences`, under one key per
/// user ([keyFor]).
class SharedPreferencesAlbumOfTheDayStore implements AlbumOfTheDayStore {
  SharedPreferencesAlbumOfTheDayStore({SharedPreferencesAsync? preferences})
    : _preferences = preferences ?? SharedPreferencesAsync();

  /// The key user [userId]'s document is saved under.
  static String keyFor(String userId) => 'albumOfTheDay.$userId';

  final SharedPreferencesAsync _preferences;

  @override
  Future<String?> read(String userId) => _preferences.getString(keyFor(userId));

  @override
  Future<void> write(String userId, String document) =>
      _preferences.setString(keyFor(userId), document);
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
/// Holding the center button on it opens its [LibraryOptions], as on any
/// album row.
///
/// Today's album is kept in the [AlbumOfTheDayStore], so it stays the same
/// all day, even as the history or the library changes, and shows at once
/// when the screen opens again. Picking it first needs every saved album.
/// A kept album that the saved albums, once all loaded, no longer hold is
/// picked again. Without the user's ID, such as while the profile can't
/// load, the screen picks an album but saves nothing, so no user's state
/// is changed.
class AlbumOfTheDaySource extends ChangeNotifier implements ListSource {
  AlbumOfTheDaySource(this.spotify) {
    _albums = spotify.savedAlbums..addListener(_listChanged);
    unawaited(_run());
  }

  final RotorSpotify spotify;

  late final CachedList<SpotifyAlbum> _albums;
  CachedList<SpotifyTrack>? _tracks;
  SpotifyAlbum? _album;
  ListRows _value = ListRows.loading;
  bool _running = false;
  bool _disposed = false;

  @override
  ListRows get value => _value;

  @override
  void request(int count) {
    // The screen asks after an error only for the user: try again.
    if (_value.error != null && !_running) {
      unawaited(_run());
    }
  }

  void _listChanged() {
    // A refresh of the saved albums, such as after one is removed, or the
    // last of them loading, may show that today's album isn't saved: check
    // again.
    if (_running || _value.error != null) {
      return;
    }
    final SpotifyAlbum? album = _album;
    if (_albums.isStale ||
        (album != null && _albumsReady && !_isSaved(album))) {
      unawaited(_run());
    }
  }

  // Whether every saved album is loaded and up to date.
  bool get _albumsReady => _albums.isComplete && !_albums.isStale;

  Future<void> _run() async {
    _running = true;
    // Rows already shown stay while the screen checks again.
    _set(
      _value.items.isEmpty
          ? ListRows.loading
          : ListRows(items: _value.items, isLoading: true),
    );
    try {
      final String? userId = await spotify.loadUserId();
      final ListeningHistory history = spotify.history;
      await history.load();
      final DateTime today = HistoryRules.dateOf(spotify.clock());
      AlbumOfTheDayState state = userId == null
          ? AlbumOfTheDayState()
          : await spotify.albumOfTheDayState(userId);
      SpotifyAlbum? album = state.picks[today]?.album;
      if (album != null && _albums.isStale) {
        // Out of date: check the kept album against the new list.
        await _albums.loadAtLeast(_everything);
      }
      if (album != null && _albumsReady && !_isSaved(album)) {
        album = null;
      }
      if (album != null) {
        // Shown at once, with the streak as saved.
        _set(
          ListRows(
            items: <ListItem>[
              _row(album, AlbumOfTheDayRules.streak(state, today)),
            ],
            isLoading: true,
          ),
        );
      } else {
        await _albums.loadAtLeast(_everything);
        final List<SpotifyAlbum> albums = _albums.items;
        album = AlbumOfTheDayRules.pick(albums, today, history.plays);
        if (album == null) {
          _set(const ListRows(emptyMessage: SpotifyMenus.noAlbumsMessage));
          return;
        }
      }
      _album = album;
      final List<SpotifyTrack> songs = await _songs(album);
      state = state.copyWith(
        picks: AlbumOfTheDayRules.prune(<DateTime, DayPick>{
          ...state.picks,
          today: DayPick(
            album: album,
            lastTrackUri: songs.isEmpty ? null : songs.last.uri,
            trackCount: songs.length,
          ),
        }, today),
      );
      state = AlbumOfTheDayRules.advance(
        state,
        AlbumOfTheDayRules.finishedDays(state.picks, history.plays),
      );
      if (userId != null) {
        await spotify.saveAlbumOfTheDayState(userId, state);
      }
      _set(
        ListRows(
          items: <ListItem>[
            _row(album, AlbumOfTheDayRules.streak(state, today)),
          ],
        ),
      );
    } on Exception catch (error) {
      _set(
        ListRows(
          items: _value.items,
          error: error,
          errorMessage: libraryErrorMessage(error),
        ),
      );
    } finally {
      _running = false;
    }
  }

  bool _isSaved(SpotifyAlbum album) =>
      _albums.items.any((SpotifyAlbum saved) => saved.uri == album.uri);

  /// Every song of [album], in track order.
  Future<List<SpotifyTrack>> _songs(SpotifyAlbum album) async {
    final CachedList<SpotifyTrack> tracks = spotify.albumTracks(album);
    if (!identical(tracks, _tracks)) {
      _tracks?.removeListener(_noop);
      // Listening keeps the songs loading until they're all in.
      _tracks = tracks..addListener(_noop);
    }
    await tracks.loadAtLeast(_everything);
    return tracks.items;
  }

  ListItem _row(SpotifyAlbum album, int streak) => ListItem(
    title: album.name,
    detail: streak > 0
        ? AlbumOfTheDayRules.streakLabel(streak)
        : _artistNames(album),
    art: SpotifyArt(album.images),
    startsPlayback: true,
    onSelect: (BuildContext context) => unawaited(_play(context, album)),
    onHold: LibraryOptions.onHold(
      uri: album.uri,
      title: album.name,
      art: SpotifyArt(album.images),
      info: AlbumInfo(album),
    ),
  );

  Future<void> _play(BuildContext context, SpotifyAlbum album) async {
    final List<SpotifyTrack> songs;
    try {
      songs = await _songs(album);
    } on Exception {
      // The list shows the error.
      return;
    }
    if (context.mounted) {
      SpotifyMenus.playAlbum(context, album, songs);
    }
  }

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
