import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/extras/stopwatch.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

import '../support/fake_settings_store.dart';

/// A clock the test moves by hand.
class _Clock {
  DateTime now = DateTime(2026, 12, 10, 21, 41);

  void advance(Duration time) => now = now.add(time);
}

void main() {
  late _Clock clock;
  late FakeSettingsStore store;
  late RotorStopwatch stopwatch;

  RotorStopwatch make() =>
      RotorStopwatch(settings: RotorSettings(store), now: () => clock.now);

  setUp(() {
    clock = _Clock();
    store = FakeSettingsStore();
    stopwatch = make();
  });

  test('formats minutes, seconds and hundredths, then hours', () {
    expect(formatStopwatchTime(Duration.zero), '00:00.00');
    expect(
      formatStopwatchTime(
        const Duration(minutes: 1, seconds: 2, milliseconds: 349),
      ),
      '01:02.34',
    );
    expect(
      formatStopwatchTime(
        const Duration(minutes: 59, seconds: 59, milliseconds: 999),
      ),
      '59:59.99',
    );
    expect(
      formatStopwatchTime(
        const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 450),
      ),
      '1:02:03.45',
    );
  });

  test('runs from the clock, and pauses and resumes', () {
    expect(stopwatch.isReset, isTrue);
    stopwatch.toggle();
    expect(stopwatch.isRunning, isTrue);
    clock.advance(const Duration(seconds: 3, milliseconds: 250));
    expect(stopwatch.elapsed, const Duration(seconds: 3, milliseconds: 250));

    stopwatch.toggle();
    clock.advance(const Duration(minutes: 5));
    expect(stopwatch.isRunning, isFalse);
    expect(stopwatch.elapsed, const Duration(seconds: 3, milliseconds: 250));

    stopwatch.toggle();
    clock.advance(const Duration(seconds: 1));
    expect(stopwatch.elapsed, const Duration(seconds: 4, milliseconds: 250));
  });

  test('counts time that passed with nothing reading it', () {
    stopwatch.toggle();
    // As in the background: no frames, no timers, only the clock.
    clock.advance(const Duration(hours: 2));
    expect(stopwatch.elapsed, const Duration(hours: 2));
  });

  test('a clock that goes back never takes time off', () {
    stopwatch.toggle();
    clock.advance(const Duration(seconds: 10));
    expect(stopwatch.elapsed, const Duration(seconds: 10));
    clock.advance(const Duration(seconds: -30));
    expect(stopwatch.elapsed, const Duration(seconds: 10));
    clock.advance(const Duration(seconds: 5));
    expect(stopwatch.elapsed, const Duration(seconds: 15));
    stopwatch.toggle();
    expect(stopwatch.elapsed, const Duration(seconds: 15));
  });

  test('a clock that goes back less than a split keeps the time', () {
    stopwatch.toggle();
    clock.advance(const Duration(seconds: 10));
    stopwatch.lap();
    clock.advance(const Duration(seconds: -4));
    expect(stopwatch.elapsed, const Duration(seconds: 10));
    expect(stopwatch.currentSplit, Duration.zero);
    stopwatch.lap();
    expect(stopwatch.laps.last.split, Duration.zero);
    expect(stopwatch.laps.last.total, const Duration(seconds: 10));
    clock.advance(const Duration(seconds: 3));
    expect(stopwatch.elapsed, const Duration(seconds: 13));
  });

  test('a clock that jumps forward counts the jump', () {
    stopwatch.toggle();
    clock.advance(const Duration(hours: 3));
    expect(stopwatch.elapsed, const Duration(hours: 3));
  });

  test('records laps with their split, total and song while running', () {
    expect(stopwatch.lap(song: 'Early'), isFalse);
    stopwatch.toggle();
    clock.advance(const Duration(seconds: 10));
    expect(stopwatch.lap(song: 'Song A', artist: 'Artist A'), isTrue);
    clock.advance(const Duration(seconds: 4));
    expect(stopwatch.currentSplit, const Duration(seconds: 4));
    expect(stopwatch.lap(), isTrue);

    expect(stopwatch.laps, const <StopwatchLap>[
      StopwatchLap(
        split: Duration(seconds: 10),
        total: Duration(seconds: 10),
        song: 'Song A',
        artist: 'Artist A',
      ),
      StopwatchLap(split: Duration(seconds: 4), total: Duration(seconds: 14)),
    ]);

    stopwatch.toggle();
    expect(stopwatch.lap(song: 'Paused'), isFalse);
    expect(stopwatch.laps, hasLength(2));
  });

  test('resets only while paused', () {
    expect(stopwatch.reset(), isFalse);
    stopwatch.toggle();
    clock.advance(const Duration(seconds: 1));
    expect(stopwatch.reset(), isFalse);
    expect(stopwatch.isRunning, isTrue);

    stopwatch.toggle();
    expect(stopwatch.reset(), isTrue);
    expect(stopwatch.isReset, isTrue);
    expect(stopwatch.elapsed, Duration.zero);
  });

  test('a reset without laps saves no log', () {
    stopwatch
      ..toggle()
      ..toggle();
    clock.advance(const Duration(seconds: 1));
    stopwatch.reset();
    expect(stopwatch.logs, isEmpty);
    expect(store.strings, isNot(contains(RotorSettings.stopwatchLogsKey)));
  });

  test('a reset with laps saves a session that a relaunch reads', () {
    final DateTime started = clock.now;
    stopwatch.toggle();
    clock.advance(const Duration(seconds: 30));
    stopwatch.lap(song: 'Song A');
    clock.advance(const Duration(seconds: 15));
    stopwatch
      ..toggle()
      ..reset();

    final StopwatchSession session = stopwatch.logs.single;
    expect(session.startedAt, started);
    expect(session.total, const Duration(seconds: 45));
    expect(session.laps.first.song, 'Song A');
    expect(store.strings, contains(RotorSettings.stopwatchLogsKey));

    final RotorStopwatch relaunched = make();
    final StopwatchSession read = relaunched.logs.single;
    expect(read.startedAt, started);
    expect(read.total, const Duration(seconds: 45));
    expect(read.laps, session.laps);
  });

  test('a reset saves the time after the last lap as a last lap', () {
    stopwatch.toggle();
    clock.advance(const Duration(seconds: 30));
    stopwatch.lap(song: 'Song A', artist: 'Artist A');
    clock.advance(const Duration(seconds: 12));
    stopwatch.toggle();
    clock.advance(const Duration(minutes: 5));
    stopwatch.reset(song: 'Song B', artist: 'Artist B');

    final StopwatchSession session = stopwatch.logs.single;
    expect(session.total, const Duration(seconds: 42));
    expect(session.laps, const <StopwatchLap>[
      StopwatchLap(
        split: Duration(seconds: 30),
        total: Duration(seconds: 30),
        song: 'Song A',
        artist: 'Artist A',
      ),
      StopwatchLap(
        split: Duration(seconds: 12),
        total: Duration(seconds: 42),
        song: 'Song B',
        artist: 'Artist B',
      ),
    ]);
    // The splits add up to the total.
    expect(
      session.laps.fold(Duration.zero, (Duration sum, StopwatchLap lap) {
        return sum + lap.split;
      }),
      session.total,
    );
  });

  test('a reset right after a lap adds no empty lap', () {
    stopwatch.toggle();
    clock.advance(const Duration(seconds: 30));
    stopwatch
      ..lap(song: 'Song A')
      ..toggle()
      ..reset(song: 'Song B');
    expect(stopwatch.logs.single.laps.single.song, 'Song A');
    expect(stopwatch.logs.single.total, const Duration(seconds: 30));
  });

  test('clearing the logs removes them, for a relaunch too', () {
    stopwatch.toggle();
    clock.advance(const Duration(seconds: 3));
    stopwatch
      ..lap()
      ..toggle()
      ..reset();
    expect(stopwatch.logs, hasLength(1));
    int changes = 0;
    stopwatch
      ..addListener(() => changes++)
      ..clearLogs();
    expect(changes, 1);
    expect(stopwatch.logs, isEmpty);
    expect(store.strings, isNot(contains(RotorSettings.stopwatchLogsKey)));
    expect(make().logs, isEmpty);
  });

  test('keeps the last 20 sessions, newest first', () {
    for (int i = 0; i < 25; i++) {
      stopwatch.toggle();
      clock.advance(Duration(seconds: i + 1));
      stopwatch
        ..lap(song: 'Run $i')
        ..toggle()
        ..reset();
    }
    expect(stopwatch.logs, hasLength(RotorStopwatch.maxLogs));
    expect(stopwatch.logs.first.laps.single.song, 'Run 24');
    expect(stopwatch.logs.last.laps.single.song, 'Run 5');
    expect(make().logs, hasLength(RotorStopwatch.maxLogs));
  });

  test('logs that cannot be read are empty, and bad entries are skipped', () {
    store.strings[RotorSettings.stopwatchLogsKey] = 'not json';
    expect(make().logs, isEmpty);

    store.strings[RotorSettings.stopwatchLogsKey] = jsonEncode(<Object?>[
      'nope',
      <String, Object?>{
        'started': 0,
        'total': 1000,
        'laps': <Object?>[
          <String, Object?>{'split': 1000, 'total': 1000},
          'bad lap',
        ],
      },
    ]);
    final List<StopwatchSession> logs = make().logs;
    expect(logs.single.total, const Duration(seconds: 1));
    expect(logs.single.laps.single.song, isNull);
  });

  test('notifies listeners on each change', () {
    int changes = 0;
    stopwatch.addListener(() => changes++);
    stopwatch.toggle();
    stopwatch.lap();
    stopwatch.toggle();
    stopwatch.reset();
    expect(changes, 4);
  });

  group('the run in progress', () {
    test('is saved on each change and read back after a relaunch', () {
      final DateTime started = clock.now;
      stopwatch.toggle();
      clock.advance(const Duration(seconds: 20));
      stopwatch.lap(song: 'Song A', artist: 'Artist A');
      expect(store.strings, contains(RotorSettings.stopwatchStateKey));

      // The app is closed for a minute while it runs.
      clock.advance(const Duration(minutes: 1));
      final RotorStopwatch relaunched = make();
      expect(relaunched.isRunning, isTrue);
      expect(relaunched.elapsed, const Duration(seconds: 80));
      expect(relaunched.laps, stopwatch.laps);

      relaunched
        ..toggle()
        ..reset();
      expect(relaunched.logs.single.startedAt, started);
      expect(store.strings, isNot(contains(RotorSettings.stopwatchStateKey)));
      expect(make().isReset, isTrue);
    });

    test('a paused run comes back paused', () {
      stopwatch.toggle();
      clock.advance(const Duration(seconds: 7));
      stopwatch.toggle();
      clock.advance(const Duration(minutes: 5));
      final RotorStopwatch relaunched = make();
      expect(relaunched.isRunning, isFalse);
      expect(relaunched.elapsed, const Duration(seconds: 7));
    });

    test('a damaged saved run starts reset', () {
      for (final String damaged in <String>[
        'not json',
        '[]',
        '{"banked": -5, "shown": 0, "laps": []}',
        '{"banked": "x", "shown": 0, "laps": []}',
        '{"banked": 0, "shown": 0, "laps": {}}',
      ]) {
        store.strings[RotorSettings.stopwatchStateKey] = damaged;
        expect(make().isReset, isTrue, reason: damaged);
      }
    });
  });

  test('logs with values out of range are left out', () {
    store.strings[RotorSettings.stopwatchLogsKey] = jsonEncode(<Object?>[
      <String, Object?>{'started': -1, 'total': 1000, 'laps': <Object?>[]},
      <String, Object?>{'started': 0, 'total': 1 << 62, 'laps': <Object?>[]},
      <String, Object?>{'started': 0, 'total': 1000, 'laps': 'x'},
      <String, Object?>{
        'started': 0,
        'total': 5000,
        'laps': <Object?>[
          <String, Object?>{'split': -1, 'total': 1000},
          <String, Object?>{'split': 3000, 'total': 1000},
          <String, Object?>{'split': 1000, 'total': 1000, 'song': 7},
        ],
      },
    ]);
    final StopwatchSession session = make().logs.single;
    expect(session.total, const Duration(seconds: 5));
    expect(session.laps.single.song, isNull);

    store.strings[RotorSettings.stopwatchLogsKey] = '{"a": 1}';
    expect(make().logs, isEmpty);
  });

  test('speaks the time in whole units', () {
    expect(spokenStopwatchTime(Duration.zero), '0 seconds');
    expect(
      spokenStopwatchTime(const Duration(minutes: 1, seconds: 2)),
      '1 minute 2 seconds',
    );
    expect(
      spokenStopwatchTime(const Duration(hours: 1, seconds: 1)),
      '1 hour 1 second',
    );
  });
}
