import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import 'package:rotor/src/history/history_store.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';

/// One play of a song, as the listening history keeps it.
@immutable
class HistoryPlay {
  const HistoryPlay({
    required this.trackUri,
    required this.name,
    required this.artists,
    required this.duration,
    required this.playedAt,
    this.artistUris = const <String>[],
    this.album,
    this.contextUri,
    this.image,
    this.explicit = false,
  });

  /// The play as Spotify reported it.
  factory HistoryPlay.fromSpotify(SpotifyPlay play) => HistoryPlay(
    trackUri: play.track.uri,
    name: play.track.name,
    artists: List<String>.unmodifiable(
      play.track.artists.map((SpotifyArtist artist) => artist.name),
    ),
    artistUris: List<String>.unmodifiable(
      play.track.artists.map((SpotifyArtist artist) => artist.uri),
    ),
    album: play.track.album?.name,
    duration: play.track.duration,
    playedAt: play.playedAt.toUtc(),
    contextUri: play.contextUri,
    image: SpotifyImage.pick(play.track.images, size: imageSize),
    explicit: play.track.explicit,
  );

  /// The width the kept cover should reach, in pixels: about the art panel
  /// on a large phone at 3x. The smallest cover at least this wide is kept.
  static const int imageSize = 480;

  final String trackUri;
  final String name;

  /// The credited artists' names.
  final List<String> artists;

  /// The credited artists' Spotify URIs, in the order of [artists], or
  /// empty for a play saved before they were kept.
  final List<String> artistUris;

  /// The album's name, if known.
  final String? album;
  final Duration duration;

  /// When Spotify recorded the play, about when it ended, in UTC.
  final DateTime playedAt;

  /// The playlist, album or other list the song played from, if known.
  final String? contextUri;

  /// The album cover for the art panel, if known.
  final SpotifyImage? image;

  /// Whether Spotify marks the song as explicit; false for a play saved
  /// without it.
  final bool explicit;

  /// What makes two plays the same play: the time and the song.
  String get key => '${playedAt.millisecondsSinceEpoch} $trackUri';

  /// About when the play started: [playedAt] less the song's length.
  DateTime get startedAt => playedAt.subtract(duration);

  /// The artists, joined for a list row.
  String get artistNames => artists.join(', ');

  /// The song as a [SpotifyTrack], for the song rows of other lists.
  SpotifyTrack toTrack() => SpotifyTrack(
    id: trackUri.split(':').last,
    uri: trackUri,
    name: name,
    duration: duration,
    artists: <SpotifyArtist>[
      for (final String artist in artists)
        SpotifyArtist(id: '', uri: '', name: artist),
    ],
    album: (album?.isEmpty ?? true)
        ? null
        : SpotifyAlbum(id: '', uri: '', name: album!),
    images: <SpotifyImage>[?image],
    explicit: explicit,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'uri': trackUri,
    'name': name,
    'artists': artists,
    if (artistUris.isNotEmpty) 'artistUris': artistUris,
    if (album != null) 'album': album,
    'durationMs': duration.inMilliseconds,
    'playedAt': playedAt.millisecondsSinceEpoch,
    if (contextUri != null) 'context': contextUri,
    if (image case final SpotifyImage image)
      'image': <String, Object?>{
        'url': image.url,
        if (image.width != null) 'width': image.width,
        if (image.height != null) 'height': image.height,
      },
    if (explicit) 'explicit': true,
  };

  /// Reads [toJson]'s map, or returns null if it isn't one.
  static HistoryPlay? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final Object? uri = json['uri'];
    final Object? name = json['name'];
    final Object? artists = json['artists'];
    final Object? artistUris = json['artistUris'];
    final Object? album = json['album'];
    final Object? durationMs = json['durationMs'];
    final Object? playedAt = json['playedAt'];
    final Object? context = json['context'];
    if (uri is! String ||
        uri.isEmpty ||
        name is! String ||
        artists is! List<Object?> ||
        durationMs is! int ||
        playedAt is! int) {
      return null;
    }
    return HistoryPlay(
      trackUri: uri,
      name: name,
      artists: List<String>.unmodifiable(artists.whereType<String>()),
      artistUris: artistUris is List<Object?>
          ? List<String>.unmodifiable(artistUris.whereType<String>())
          : const <String>[],
      album: album is String ? album : null,
      duration: Duration(milliseconds: durationMs),
      playedAt: DateTime.fromMillisecondsSinceEpoch(playedAt, isUtc: true),
      contextUri: context is String ? context : null,
      image: SpotifyImage.tryParse(json['image']),
      explicit: json['explicit'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HistoryPlay &&
      other.trackUri == trackUri &&
      other.name == name &&
      listEquals(other.artists, artists) &&
      listEquals(other.artistUris, artistUris) &&
      other.album == album &&
      other.duration == duration &&
      other.playedAt == playedAt &&
      other.contextUri == contextUri &&
      other.image?.url == image?.url &&
      other.explicit == explicit;

  @override
  int get hashCode => Object.hash(
    trackUri,
    name,
    Object.hashAll(artists),
    Object.hashAll(artistUris),
    album,
    duration,
    playedAt,
    contextUri,
    image?.url,
    explicit,
  );
}

/// Plays with no long gap between them, in play order.
@immutable
class HistorySession {
  HistorySession(List<HistoryPlay> plays)
    : assert(plays.isNotEmpty, 'A session has at least one play.'),
      plays = List<HistoryPlay>.unmodifiable(plays);

  /// The plays, oldest first.
  final List<HistoryPlay> plays;

  /// About when the first song started.
  DateTime get start => plays.first.startedAt;

  /// When the last song was recorded.
  DateTime get end => plays.last.playedAt;
}

/// The sessions of one day.
@immutable
class HistoryDay {
  HistoryDay(this.date, List<HistorySession> sessions)
    : sessions = List<HistorySession>.unmodifiable(sessions);

  /// The day, as midnight UTC of the same calendar date as the local day,
  /// so days compare and count without time zones.
  final DateTime date;

  /// The sessions, newest first.
  final List<HistorySession> sessions;

  /// How many songs played that day.
  int get songCount => sessions.fold(
    0,
    (int count, HistorySession session) => count + session.plays.length,
  );
}

/// Turns a UTC time into the local time of the day boundaries.
typedef LocalTime = DateTime Function(DateTime utc);

DateTime _deviceLocalTime(DateTime utc) => utc.toLocal();

/// The listening history's rules: what counts as the same play, how long
/// plays are kept, and how they group into days and sessions. All pure, so
/// they don't depend on the store or the network.
abstract final class HistoryRules {
  /// How many days before today plays are kept: with today, the last 7
  /// days. The oldest is kept from its start, in the device's time zone,
  /// so it is whole.
  static const int keepDays = 6;

  /// A gap between two plays this long or longer starts a new session.
  static const Duration sessionGap = Duration(minutes: 30);

  /// [existing] and [incoming] together, each play once, oldest first.
  /// A play in both keeps [incoming]'s copy.
  static List<HistoryPlay> merge(
    Iterable<HistoryPlay> existing,
    Iterable<HistoryPlay> incoming,
  ) {
    final Map<String, HistoryPlay> byKey = <String, HistoryPlay>{
      for (final HistoryPlay play in existing) play.key: play,
      for (final HistoryPlay play in incoming) play.key: play,
    };
    return byKey.values.toList()..sort(_byTime);
  }

  /// The oldest time kept at [now]: the device's local midnight starting
  /// the day [keepDays] before [now]'s day.
  static DateTime oldestKept(DateTime now) {
    final DateTime local = now.toLocal();
    return DateTime(local.year, local.month, local.day - keepDays).toUtc();
  }

  /// [plays] without those recorded before [oldestKept] at [now].
  static List<HistoryPlay> prune(Iterable<HistoryPlay> plays, DateTime now) {
    final DateTime oldest = oldestKept(now);
    return <HistoryPlay>[
      for (final HistoryPlay play in plays)
        if (!play.playedAt.isBefore(oldest)) play,
    ];
  }

  /// The newest play's time: plays after it are new.
  static DateTime? cursor(Iterable<HistoryPlay> plays) {
    DateTime? latest;
    for (final HistoryPlay play in plays) {
      if (latest == null || play.playedAt.isAfter(latest)) {
        latest = play.playedAt;
      }
    }
    return latest;
  }

  /// [plays] by local day, newest day first, each split into sessions,
  /// newest first. A day holds the plays recorded on it in [localTime];
  /// a session that runs past midnight is split there.
  static List<HistoryDay> group(
    Iterable<HistoryPlay> plays, {
    LocalTime localTime = _deviceLocalTime,
    Duration gap = sessionGap,
  }) {
    final List<HistoryPlay> sorted = plays.toList()..sort(_byTime);
    final Map<DateTime, List<HistoryPlay>> byDay =
        <DateTime, List<HistoryPlay>>{};
    for (final HistoryPlay play in sorted) {
      byDay
          .putIfAbsent(dateOf(play.playedAt, localTime), () => <HistoryPlay>[])
          .add(play);
    }
    final List<HistoryDay> days = <HistoryDay>[
      for (final MapEntry<DateTime, List<HistoryPlay>> day in byDay.entries)
        HistoryDay(day.key, sessions(day.value, gap: gap).reversed.toList()),
    ]..sort((HistoryDay a, HistoryDay b) => b.date.compareTo(a.date));
    return days;
  }

  /// [plays], oldest first, split wherever nothing played for [gap] or
  /// more: from one play's end ([HistoryPlay.playedAt]) to the next one's
  /// start ([HistoryPlay.startedAt]), so a long song doesn't count as idle
  /// time. A song skipped early can seem to start before the previous one
  /// ended, which counts as no gap. The sessions are oldest first.
  static List<HistorySession> sessions(
    List<HistoryPlay> plays, {
    Duration gap = sessionGap,
  }) {
    final List<HistorySession> sessions = <HistorySession>[];
    List<HistoryPlay> current = <HistoryPlay>[];
    for (final HistoryPlay play in plays) {
      if (current.isNotEmpty && idleBefore(play, current.last) >= gap) {
        sessions.add(HistorySession(current));
        current = <HistoryPlay>[];
      }
      current.add(play);
    }
    if (current.isNotEmpty) {
      sessions.add(HistorySession(current));
    }
    return sessions;
  }

  /// How long nothing played between [previous] ending and [play]
  /// starting, never less than zero.
  static Duration idleBefore(HistoryPlay play, HistoryPlay previous) {
    final Duration idle = play.startedAt.difference(previous.playedAt);
    return idle.isNegative ? Duration.zero : idle;
  }

  /// The local calendar date of [time], as midnight UTC.
  static DateTime dateOf(
    DateTime time, [
    LocalTime localTime = _deviceLocalTime,
  ]) {
    final DateTime local = localTime(time.toUtc());
    return DateTime.utc(local.year, local.month, local.day);
  }

  /// A day row's name: "Today", "Yesterday", or the weekday and date, such
  /// as "Monday, Dec 7". [today] is a [dateOf].
  static String dayLabel(DateTime date, DateTime today) {
    final int daysAgo = today.difference(date).inDays;
    return switch (daysAgo) {
      0 => 'Today',
      1 => 'Yesterday',
      _ => DateFormat('EEEE, MMM d', 'en_US').format(date),
    };
  }

  /// A session row's name: its times, such as "8:14 PM – 9:02 PM", or one
  /// time when both are the same.
  static String sessionLabel(
    HistorySession session, {
    LocalTime localTime = _deviceLocalTime,
  }) {
    final DateFormat format = DateFormat('h:mm a', 'en_US');
    final String start = format.format(localTime(session.start.toUtc()));
    final String end = format.format(localTime(session.end.toUtc()));
    return start == end ? start : '$start – $end';
  }

  /// How long [session] ran, in whole minutes: the elapsed minutes between
  /// the minute-truncated times [sessionLabel] shows, so a length always
  /// matches the times beside it. Every length shown for a session, and
  /// every count by length, uses this.
  static int sessionMinutes(HistorySession session) =>
      _wholeMinutes(session.end) - _wholeMinutes(session.start);

  /// Whole minutes since the epoch. Time zone offsets are whole minutes,
  /// so this cuts a time to the minute in any of them.
  static int _wholeMinutes(DateTime time) =>
      time.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute;

  /// "1 song", "14 songs".
  static String songCount(int count) => count == 1 ? '1 song' : '$count songs';

  static int _byTime(HistoryPlay a, HistoryPlay b) {
    final int byTime = a.playedAt.compareTo(b.playedAt);
    return byTime != 0 ? byTime : a.trackUri.compareTo(b.trackUri);
  }
}

/// The songs played today and over the [HistoryRules.keepDays] days before,
/// kept on the device.
///
/// Spotify only remembers the last 50 plays, so Rotor keeps its own copy:
/// - [refresh] asks Spotify for the plays after the newest one kept (all
///   of the last 50 when none are kept), adds the new ones, drops plays
///   older than [HistoryRules.oldestKept], and saves to the [store].
/// - Refreshes don't overlap: a refresh asked for while one runs waits for
///   it.
/// - A saved document that can't be read is treated as empty and replaced
///   on the next save.
/// - The plays belong to one Spotify user. Until [userId] is known, the
///   history shows no plays, and a refresh asks [loadUser] for the user
///   and waits; [userChanged] runs it once the user is known. If the user
///   can't be loaded, [error] is a [HistoryUserUnavailable]. Plays saved
///   for another user, or for no user, are hidden, and dropped before new
///   ones are added, so a login change doesn't need to delete them.
class ListeningHistory extends ChangeNotifier {
  ListeningHistory({
    required this.fetch,
    required this.store,
    this.userId,
    this.loadUser,
    this.onError,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  /// The document format saved in the [store].
  static const int version = 1;

  /// Asks Spotify for the plays after a time, or the last plays.
  final Future<List<SpotifyPlay>> Function({DateTime? after}) fetch;

  final HistoryStore store;

  /// The logged-in user's ID, or null while it isn't known.
  final String? Function()? userId;

  /// Loads the logged-in user, such as the Spotify profile, so [userId]
  /// knows it. Completes when the load ends, whether it worked or not.
  final Future<void> Function()? loadUser;

  /// Called with each refresh error, such as a login that ended.
  final void Function(Object error)? onError;

  /// The current time, for pruning.
  final DateTime Function() clock;

  List<HistoryPlay> _plays = const <HistoryPlay>[];
  String? _user;
  Future<void>? _loading;
  bool _loaded = false;
  Future<void>? _refreshing;
  int _refreshingGeneration = 0;
  bool _waitingForUser = false;
  Future<void>? _loadingUser;
  Object? _error;
  DateTime? _failedAt;
  int _generation = 0;

  /// Whether the user the plays belong to is known, or no [userId] was
  /// given.
  bool get hasUser => userId == null || userId!() != null;

  /// The plays kept, oldest first. Empty until the user is known, and
  /// while the kept plays belong to someone else.
  List<HistoryPlay> get plays {
    if (userId != null) {
      final String? user = userId!();
      if (user == null || user != _user) {
        return const <HistoryPlay>[];
      }
    }
    return UnmodifiableListView<HistoryPlay>(_plays);
  }

  /// Whether the saved plays have been read.
  bool get isLoaded => _loaded;

  /// Whether a [refresh] runs, or waits for [loadUser].
  bool get isRefreshing => _refreshing != null || _loadingUser != null;

  /// Why the last refresh failed, or null.
  Object? get error => _error;

  /// When the last refresh failed, or null.
  DateTime? get failedAt => _failedAt;

  /// Reads the saved plays, once.
  Future<void> load() => _loading ??= _read();

  Future<void> _read() async {
    final int generation = _generation;
    try {
      final String? document = await store.read();
      if (generation != _generation) {
        // Cleared while reading: what was saved is gone.
      } else if (document != null) {
        final (String? user, List<HistoryPlay> plays) = decode(document);
        _user = user;
        _plays = HistoryRules.prune(
          HistoryRules.merge(const <HistoryPlay>[], plays),
          clock(),
        );
      }
    } on Object {
      // The text isn't printed: it's the user's listening history.
      debugPrint('Listening history was unreadable; starting a new one.');
      _plays = const <HistoryPlay>[];
      _user = null;
    }
    _loaded = true;
    notifyListeners();
  }

  /// Adds the plays Spotify recorded since the newest one kept. While a
  /// refresh runs for the current login, returns that one; one running for
  /// an older login is followed by a new one. Until the user is known, it
  /// reads the saved plays and asks [loadUser] for the user, and refreshes
  /// once the user is known.
  Future<void> refresh() {
    if (!hasUser) {
      _waitingForUser = true;
      return _loadingUser ??= _loadUser();
    }
    final Future<void>? running = _refreshing;
    final int generation = _generation;
    if (running != null && _refreshingGeneration == generation) {
      return running;
    }
    late final Future<void> refreshing;
    refreshing = (running ?? Future<void>.value()).then((_) async {
      try {
        await _refresh(generation);
      } finally {
        if (identical(_refreshing, refreshing)) {
          _refreshing = null;
        }
        notifyListeners();
      }
    });
    _refreshing = refreshing;
    _refreshingGeneration = generation;
    notifyListeners();
    return refreshing;
  }

  Future<void> _loadUser() async {
    final int generation = _generation;
    notifyListeners();
    try {
      await load();
      try {
        await loadUser?.call();
      } on Object {
        // Seen below: the user is still unknown.
      }
      // A load for an older login says nothing about this one.
      if (generation == _generation && !hasUser && loadUser != null) {
        _error = const HistoryUserUnavailable();
        _failedAt = clock();
      }
    } finally {
      if (generation == _generation) {
        _loadingUser = null;
      }
    }
    userChanged();
  }

  /// Tells the history that the logged-in user may have changed, such as
  /// when the profile loads. Once the user is known, a refresh that was
  /// asked for while it wasn't runs.
  void userChanged() {
    if (_waitingForUser && hasUser) {
      _waitingForUser = false;
      unawaited(refresh());
    }
    notifyListeners();
  }

  Future<void> _refresh(int generation) async {
    if (generation != _generation) {
      return;
    }
    try {
      await load();
      final String? user = userId?.call();
      if (userId != null && user != _user) {
        _plays = const <HistoryPlay>[];
        _user = null;
      }
      final List<SpotifyPlay> fetched = await fetch(
        after: HistoryRules.cursor(_plays),
      );
      if (generation != _generation) {
        return;
      }
      _user = user ?? _user;
      _plays = HistoryRules.prune(
        HistoryRules.merge(_plays, fetched.map(HistoryPlay.fromSpotify)),
        clock(),
      );
      _error = null;
      _failedAt = null;
      await _save();
    } on Object catch (error) {
      if (generation == _generation) {
        _error = error;
        _failedAt = clock();
        onError?.call(error);
      }
    }
  }

  /// Drops the result of a refresh that is running, for when the login
  /// changes while it runs.
  void cancel() {
    _generation++;
  }

  /// For when the login changes: drops a refresh or user load that is
  /// running, and the last error. The kept plays stay, hidden unless they belong to the next
  /// user; a refresh still wanted runs once that user is known.
  void loginChanged() {
    cancel();
    // The next refresh loads the new login's user.
    _loadingUser = null;
    _error = null;
    _failedAt = null;
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      await store.write(encode(_user, _plays));
    } on Object {
      debugPrint("Listening history couldn't be saved.");
    }
  }

  /// The saved document for [plays] of [user].
  static String encode(String? user, List<HistoryPlay> plays) =>
      jsonEncode(<String, Object?>{
        'version': version,
        'user': ?user,
        'plays': <Object?>[for (final HistoryPlay play in plays) play.toJson()],
      });

  /// Reads [encode]'s document. Plays that can't be read are skipped.
  /// Throws a [FormatException] if the document isn't one.
  static (String?, List<HistoryPlay>) decode(String document) {
    final Object? json = jsonDecode(document);
    if (json is! Map<String, Object?> || json['version'] != version) {
      throw const FormatException('Not a listening history');
    }
    final Object? user = json['user'];
    final Object? plays = json['plays'];
    if (plays is! List<Object?>) {
      throw const FormatException('Not a listening history');
    }
    return (
      user is String ? user : null,
      <HistoryPlay>[
        for (final Object? play in plays) ?HistoryPlay.tryParse(play),
      ],
    );
  }
}

/// The user the history belongs to couldn't be loaded, such as when the
/// Spotify profile fails to load while offline.
class HistoryUserUnavailable implements Exception {
  const HistoryUserUnavailable();

  /// What the list shows.
  static const String message = "Couldn't load your Spotify account.";

  @override
  String toString() => 'HistoryUserUnavailable: $message';
}

/// Refreshes the [history] when the app starts logged in, when it comes
/// back to the foreground, and when a login starts, so the history misses
/// as few of Spotify's last 50 plays as it can.
class HistoryRefresher {
  HistoryRefresher({
    required this.history,
    required this.login,
    required this.isLoggedIn,
    required this.foreground,
  });

  final ListeningHistory history;

  /// Notifies when the login changes.
  final Listenable login;

  /// Whether a Spotify login is active.
  final bool Function() isLoggedIn;

  /// Whether the app is in the foreground.
  final ValueListenable<bool> foreground;

  bool _could = false;
  bool _started = false;

  /// Starts following the login and [foreground]. Call once.
  void start() {
    assert(!_started, 'HistoryRefresher.start was called twice');
    _started = true;
    login.addListener(_update);
    foreground.addListener(_update);
    _update();
  }

  void _update() {
    final bool can = isLoggedIn() && foreground.value;
    if (can && !_could) {
      unawaited(history.refresh());
    }
    _could = can;
  }

  /// Stops following.
  void dispose() {
    if (_started) {
      login.removeListener(_update);
      foreground.removeListener(_update);
    }
  }
}
