import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/settings/rotor_settings.dart';

/// One lap of the stopwatch.
@immutable
class StopwatchLap {
  const StopwatchLap({required this.split, required this.total, this.song});

  /// How long the lap took: from the previous lap, or the start, to this
  /// one.
  final Duration split;

  /// The stopwatch's time when the lap was recorded.
  final Duration total;

  /// The title of the song playing when the lap was recorded, or null if
  /// nothing was playing.
  final String? song;

  Map<String, Object?> toJson() => <String, Object?>{
    'split': split.inMilliseconds,
    'total': total.inMilliseconds,
    if (song != null) 'song': song,
  };

  /// Reads a lap [toJson] wrote, or returns null if it's not one.
  static StopwatchLap? fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final Object? split = json['split'];
    final Object? total = json['total'];
    final Object? song = json['song'];
    if (split is! int || total is! int) {
      return null;
    }
    return StopwatchLap(
      split: Duration(milliseconds: split),
      total: Duration(milliseconds: total),
      song: song is String ? song : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StopwatchLap &&
      other.split == split &&
      other.total == total &&
      other.song == song;

  @override
  int get hashCode => Object.hash(split, total, song);
}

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
    final Object? started = json['started'];
    final Object? total = json['total'];
    final Object? laps = json['laps'];
    if (started is! int || total is! int || laps is! List<Object?>) {
      return null;
    }
    return StopwatchSession(
      startedAt: DateTime.fromMillisecondsSinceEpoch(started),
      total: Duration(milliseconds: total),
      laps: List<StopwatchLap>.unmodifiable(
        laps.map(StopwatchLap.fromJson).whereType<StopwatchLap>(),
      ),
    );
  }
}

/// The stopwatch in Extras → Stopwatch, and its logs.
///
/// It keeps running while its screen is closed: the time is worked out from
/// the clock each time it's read, never counted in frames or timer ticks,
/// so it stays right while the app is in the background.
///
/// Resetting a run that has laps saves it as a [StopwatchSession] in
/// [logs], newest first, keeping the last [maxLogs]. The logs are kept in
/// the [RotorSettings] store, on the phone only.
class RotorStopwatch extends ChangeNotifier {
  RotorStopwatch({this._settings, DateTime Function()? now})
    : _now = now ?? (() => clock.now());

  final RotorSettings? _settings;
  final DateTime Function() _now;

  /// How many sessions [logs] keeps.
  static const int maxLogs = 20;

  // The time run before the last start, and when it last started, while
  // running.
  Duration _banked = Duration.zero;
  DateTime? _runningSince;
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

  /// The time run so far. A clock that went backwards counts as no time.
  Duration get elapsed {
    final DateTime? since = _runningSince;
    if (since == null) {
      return _banked;
    }
    final Duration running = _now().difference(since);
    return running.isNegative ? _banked : _banked + running;
  }

  /// The time since the last lap, or since the start without laps.
  Duration get currentSplit =>
      elapsed - (_laps.isEmpty ? Duration.zero : _laps.last.total);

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
    }
    notifyListeners();
  }

  /// Records a lap with [song], the title of what's playing, while running.
  /// Returns whether it did.
  bool lap({String? song}) {
    if (!isRunning) {
      return false;
    }
    final Duration total = elapsed;
    final Duration last = _laps.isEmpty ? Duration.zero : _laps.last.total;
    _laps.add(StopwatchLap(split: total - last, total: total, song: song));
    notifyListeners();
    return true;
  }

  /// Sets the paused stopwatch back to zero, saving the run in [logs] if it
  /// has laps. Returns whether it did: a running or already reset stopwatch
  /// is left alone.
  bool reset() {
    if (isRunning || isReset) {
      return false;
    }
    if (_laps.isNotEmpty) {
      _saveLog(
        StopwatchSession(
          startedAt: _startedAt ?? _now(),
          total: _banked,
          laps: List<StopwatchLap>.unmodifiable(_laps),
        ),
      );
    }
    _banked = Duration.zero;
    _startedAt = null;
    _laps.clear();
    notifyListeners();
    return true;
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
    } on FormatException {
      return <StopwatchSession>[];
    }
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
