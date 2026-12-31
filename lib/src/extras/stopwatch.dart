import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/settings/rotor_settings.dart';

/// The longest time a saved stopwatch value may hold. Anything longer, or
/// negative, is taken as damaged and isn't read.
const Duration _maxSavedTime = Duration(days: 1000);

/// [json] as a time saved in milliseconds, or null if it isn't one.
Duration? _savedTime(Object? json) =>
    json is int && json >= 0 && json <= _maxSavedTime.inMilliseconds
    ? Duration(milliseconds: json)
    : null;

/// [json] as a moment saved in milliseconds since the epoch, or null if it
/// isn't one.
DateTime? _savedMoment(Object? json) =>
    json is int && json >= 0 && json <= _maxSavedMoment
    ? DateTime.fromMillisecondsSinceEpoch(json)
    : null;

/// The latest moment a saved value may hold: the year 9999.
const int _maxSavedMoment = 253402300799000;

/// One lap of the stopwatch.
@immutable
class StopwatchLap {
  const StopwatchLap({
    required this.split,
    required this.total,
    this.song,
    this.artist,
  });

  /// How long the lap took: from the previous lap, or the start, to this
  /// one.
  final Duration split;

  /// The stopwatch's time when the lap was recorded.
  final Duration total;

  /// The title of the song playing when the lap was recorded, or null if
  /// nothing was playing.
  final String? song;

  /// The song's artist, or null if unknown or nothing was playing.
  final String? artist;

  /// The song and its artist for a row, such as "Song · Artist", or null
  /// without a song.
  String? get songAndArtist {
    final String? song = this.song;
    if (song == null) {
      return null;
    }
    final String? artist = this.artist;
    return artist == null ? song : '$song · $artist';
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'split': split.inMilliseconds,
    'total': total.inMilliseconds,
    if (song != null) 'song': song,
    if (artist != null) 'artist': artist,
  };

  /// Reads a lap [toJson] wrote, or returns null if it's not one.
  static StopwatchLap? fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final Duration? split = _savedTime(json['split']);
    final Duration? total = _savedTime(json['total']);
    final Object? song = json['song'];
    final Object? artist = json['artist'];
    if (split == null || total == null || split > total) {
      return null;
    }
    return StopwatchLap(
      split: split,
      total: total,
      song: song is String ? song : null,
      artist: artist is String && song is String ? artist : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StopwatchLap &&
      other.split == split &&
      other.total == total &&
      other.song == song &&
      other.artist == artist;

  @override
  int get hashCode => Object.hash(split, total, song, artist);
}

/// Reads the laps in [json], leaving out the ones that can't be read, or
/// returns null if it isn't a list.
List<StopwatchLap>? _lapsFromJson(Object? json) => json is List<Object?>
    ? List<StopwatchLap>.unmodifiable(
        json.map(StopwatchLap.fromJson).whereType<StopwatchLap>(),
      )
    : null;

/// A stopwatch run that was reset with laps, as Stopwatch → Logs keeps it.
@immutable
class StopwatchSession {
  const StopwatchSession({
    required this.startedAt,
    required this.total,
    required this.laps,
  });

  /// When the stopwatch was first started, on the phone's clock.
  final DateTime startedAt;

  /// The stopwatch's time when it was reset.
  final Duration total;

  /// The laps, first to last.
  final List<StopwatchLap> laps;

  Map<String, Object?> toJson() => <String, Object?>{
    'started': startedAt.millisecondsSinceEpoch,
    'total': total.inMilliseconds,
    'laps': <Object?>[for (final StopwatchLap lap in laps) lap.toJson()],
  };

  /// Reads a session [toJson] wrote, or returns null if it's not one. Laps
  /// that can't be read are left out.
  static StopwatchSession? fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final DateTime? started = _savedMoment(json['started']);
    final Duration? total = _savedTime(json['total']);
    final List<StopwatchLap>? laps = _lapsFromJson(json['laps']);
    if (started == null || total == null || laps == null) {
      return null;
    }
    return StopwatchSession(startedAt: started, total: total, laps: laps);
  }
}

/// The stopwatch in Extras → Stopwatch, and its logs.
///
/// It keeps running while its screen is closed: the time is worked out from
/// the clock each time it's read, never counted in frames or timer ticks,
/// so it stays right while the app is in the background.
///
/// The time never goes down. When the clock goes back, such as after the
/// phone's time is corrected, the stopwatch keeps the time it last showed
/// and counts on from the new clock time. A clock that jumps forward counts
/// the jump as time run, as time spent away from the app does.
///
/// The run in progress is saved in the [RotorSettings] store on every
/// change and read back when the stopwatch is made, so a run survives the
/// app being closed; a running stopwatch counts the time it was closed.
///
/// Resetting a run that has laps saves it as a [StopwatchSession] in
/// [logs], newest first, keeping the last [maxLogs], until [clearLogs].
/// Everything is kept on the phone only.
class RotorStopwatch extends ChangeNotifier {
  RotorStopwatch({this._settings, DateTime Function()? now})
    : _now = now ?? (() => clock.now()) {
    _restore();
  }

  final RotorSettings? _settings;
  final DateTime Function() _now;

  /// How many sessions [logs] keeps.
  static const int maxLogs = 20;

  // The time run before the last start or clock correction, when the
  // stopwatch last started counting while running, and the most time it
  // has shown, which it never goes below.
  Duration _banked = Duration.zero;
  DateTime? _runningSince;
  Duration _shown = Duration.zero;
  DateTime? _startedAt;
  final List<StopwatchLap> _laps = <StopwatchLap>[];
  List<StopwatchSession>? _logs;

  /// The closest stopwatch above [context], or null.
  static RotorStopwatch? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<StopwatchScope>()?.stopwatch;

  /// Whether the stopwatch is running.
  bool get isRunning => _runningSince != null;

  /// Whether the stopwatch is at zero, with no laps.
  bool get isReset => !isRunning && _banked == Duration.zero && _laps.isEmpty;

  /// The time run so far. It never goes down: see the class comment.
  Duration get elapsed {
    final DateTime? since = _runningSince;
    if (since == null) {
      return _banked;
    }
    final DateTime now = _now();
    final Duration time = _banked + now.difference(since);
    if (now.isBefore(since) || time < _shown) {
      // The clock went back: keep what was shown and count on from now.
      _banked = _shown;
      _runningSince = now;
      return _shown;
    }
    return _shown = time;
  }

  /// The time since the last lap, or since the start without laps.
  Duration get currentSplit => _since(_lastLapTotal, elapsed);

  Duration get _lastLapTotal =>
      _laps.isEmpty ? Duration.zero : _laps.last.total;

  static Duration _since(Duration from, Duration to) =>
      to < from ? Duration.zero : to - from;

  /// The laps of this run, first to last.
  List<StopwatchLap> get laps => List<StopwatchLap>.unmodifiable(_laps);

  /// Starts the stopwatch, or pauses it while it runs.
  void toggle() {
    if (isRunning) {
      _banked = elapsed;
      _runningSince = null;
    } else {
      final DateTime now = _now();
      _startedAt ??= now;
      _runningSince = now;
      _shown = _banked;
    }
    _changed();
  }

  /// Records a lap with [song], the title of what's playing, and its
  /// [artist], while running. Returns whether it did.
  bool lap({String? song, String? artist}) {
    if (!isRunning) {
      return false;
    }
    final Duration total = elapsed;
    _laps.add(
      StopwatchLap(
        split: _since(_lastLapTotal, total),
        total: total,
        song: song,
        artist: song == null ? null : artist,
      ),
    );
    _changed();
    return true;
  }

  /// Sets the paused stopwatch back to zero, saving the run in [logs] if it
  /// has laps. Returns whether it did: a running or already reset stopwatch
  /// is left alone.
  ///
  /// As on the iPod, the time since the last lap is saved as one more lap,
  /// with [song] and its [artist], so a session's laps add up to its total.
  bool reset({String? song, String? artist}) {
    if (isRunning || isReset) {
      return false;
    }
    if (_laps.isNotEmpty) {
      final Duration total = _banked;
      _saveLog(
        StopwatchSession(
          startedAt: _startedAt ?? _now(),
          total: total,
          laps: List<StopwatchLap>.unmodifiable(<StopwatchLap>[
            ..._laps,
            if (total > _lastLapTotal)
              StopwatchLap(
                split: total - _lastLapTotal,
                total: total,
                song: song,
                artist: song == null ? null : artist,
              ),
          ]),
        ),
      );
    }
    _banked = Duration.zero;
    _shown = Duration.zero;
    _startedAt = null;
    _laps.clear();
    _changed();
    return true;
  }

  void _changed() {
    _saveState();
    notifyListeners();
  }

  // The run in progress, saved after every change.
  void _saveState() {
    final RotorSettings? settings = _settings;
    if (settings == null) {
      return;
    }
    if (isReset) {
      settings.setStopwatchState(null);
      return;
    }
    final DateTime? since = _runningSince;
    final DateTime? started = _startedAt;
    settings.setStopwatchState(
      jsonEncode(<String, Object?>{
        'banked': _banked.inMilliseconds,
        'shown': _shown.inMilliseconds,
        if (since != null) 'since': since.millisecondsSinceEpoch,
        if (started != null) 'started': started.millisecondsSinceEpoch,
        'laps': <Object?>[for (final StopwatchLap lap in _laps) lap.toJson()],
      }),
    );
  }

  // Reads back the run saved by [_saveState]. A saved run that can't be
  // read starts the stopwatch reset.
  void _restore() {
    final String? saved = _settings?.stopwatchState;
    if (saved == null) {
      return;
    }
    try {
      final Object? json = jsonDecode(saved);
      if (json is! Map<String, Object?>) {
        return;
      }
      final Duration? banked = _savedTime(json['banked']);
      final Duration? shown = _savedTime(json['shown']);
      final List<StopwatchLap>? laps = _lapsFromJson(json['laps']);
      if (banked == null || shown == null || laps == null) {
        return;
      }
      _banked = banked;
      _shown = shown < banked ? banked : shown;
      _runningSince = _savedMoment(json['since']);
      _startedAt = _savedMoment(json['started']);
      _laps.addAll(laps);
    } on Object {
      // Damaged text reads as no run.
      return;
    }
  }

  /// The saved sessions, newest first.
  List<StopwatchSession> get logs =>
      List<StopwatchSession>.unmodifiable(_logs ??= _readLogs());

  List<StopwatchSession> _readLogs() {
    final String? saved = _settings?.stopwatchLogs;
    if (saved == null) {
      return <StopwatchSession>[];
    }
    try {
      final Object? json = jsonDecode(saved);
      if (json is! List<Object?>) {
        return <StopwatchSession>[];
      }
      return json
          .map(StopwatchSession.fromJson)
          .whereType<StopwatchSession>()
          .take(maxLogs)
          .toList();
    } on Object {
      // Damaged text reads as no logs.
      return <StopwatchSession>[];
    }
  }

  /// Removes every saved session from [logs].
  void clearLogs() {
    _logs = <StopwatchSession>[];
    _settings?.setStopwatchLogs(null);
    notifyListeners();
  }

  void _saveLog(StopwatchSession session) {
    final List<StopwatchSession> logs = <StopwatchSession>[
      session,
      ...this.logs,
    ].take(maxLogs).toList();
    _logs = logs;
    _settings?.setStopwatchLogs(
      jsonEncode(<Object?>[
        for (final StopwatchSession log in logs) log.toJson(),
      ]),
    );
  }
}

/// Provides a [RotorStopwatch] to the screens below it.
class StopwatchScope extends InheritedWidget {
  const StopwatchScope({
    required this.stopwatch,
    required super.child,
    super.key,
  });

  final RotorStopwatch stopwatch;

  @override
  bool updateShouldNotify(StopwatchScope oldWidget) =>
      stopwatch != oldWidget.stopwatch;
}

/// [time] as the stopwatch shows it: minutes, seconds and hundredths, such
/// as "01:02.34", with the hours first from an hour on, such as
/// "1:02:03.45".
String formatStopwatchTime(Duration time) {
  String two(int value) => value.toString().padLeft(2, '0');
  final int hundredths = time.inMilliseconds ~/ 10 % 100;
  final int seconds = time.inSeconds % 60;
  final int minutes = time.inMinutes % 60;
  final int hours = time.inHours;
  final String rest = '${two(minutes)}:${two(seconds)}.${two(hundredths)}';
  return hours > 0 ? '$hours:$rest' : rest;
}

/// [time] in whole units for a screen reader, such as "1 minute 2 seconds"
/// or "1 hour 5 seconds".
String spokenStopwatchTime(Duration time) {
  String unit(int count, String name) => '$count $name${count == 1 ? '' : 's'}';
  final int hours = time.inHours;
  final int minutes = time.inMinutes % 60;
  final int seconds = time.inSeconds % 60;
  return <String>[
    if (hours > 0) unit(hours, 'hour'),
    if (minutes > 0) unit(minutes, 'minute'),
    if (seconds > 0 || (hours == 0 && minutes == 0)) unit(seconds, 'second'),
  ].join(' ');
}
