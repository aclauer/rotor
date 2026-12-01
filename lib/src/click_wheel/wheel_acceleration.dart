import 'dart:collection';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

/// One speed band of [WheelAccelerationConfig.levels]: at or above
/// [stepsPerSecond], each wheel step moves [rowsPerStep] rows.
@immutable
class WheelAccelerationLevel {
  const WheelAccelerationLevel(this.stepsPerSecond, this.rowsPerStep)
    : assert(stepsPerSecond > 0),
      assert(rowsPerStep > 1);

  /// The wheel speed that reaches this level, in steps per second. At 15° per
  /// step, 24 steps per second is one turn per second.
  final double stepsPerSecond;

  /// How many rows each step moves at this level.
  final int rowsPerStep;

  @override
  bool operator ==(Object other) =>
      other is WheelAccelerationLevel &&
      other.stepsPerSecond == stepsPerSecond &&
      other.rowsPerStep == rowsPerStep;

  @override
  int get hashCode => Object.hash(stepsPerSecond, rowsPerStep);
}

/// The numbers that tune [WheelAcceleration], kept together so they're easy
/// to change while trying the wheel on a phone.
@immutable
class WheelAccelerationConfig {
  const WheelAccelerationConfig({
    this.window = const Duration(milliseconds: 150),
    this.minSpan = const Duration(milliseconds: 100),
    this.levels = defaultLevels,
    this.holdFactor = 0.8,
    this.minListScreens = 2,
    this.minRows = 100,
    this.lookaheadSteps = 32,
  }) : assert(holdFactor > 0 && holdFactor <= 1),
       assert(minListScreens >= 0),
       assert(minRows >= 0),
       assert(lookaheadSteps >= 0);

  /// The defaults, a starting point for tuning on a phone: two rows per step
  /// from 1.25 turns per second, four from 1.75, and eight from 2.25 (at 15°
  /// per step).
  static const List<WheelAccelerationLevel> defaultLevels =
      <WheelAccelerationLevel>[
        WheelAccelerationLevel(30, 2),
        WheelAccelerationLevel(42, 4),
        WheelAccelerationLevel(54, 8),
      ];

  /// No acceleration: every step moves one row.
  static const WheelAccelerationConfig off = WheelAccelerationConfig(
    levels: <WheelAccelerationLevel>[],
  );

  /// How far back the speed is measured. Steps older than this are
  /// forgotten, so after a pause this long the wheel is back to one row per
  /// step.
  final Duration window;

  /// The least time the remembered steps must span before the speed counts.
  /// It must be shorter than [window].
  /// Until then the speed is taken as zero, so a short burst of steps, or a
  /// spin that has only just started, never accelerates.
  final Duration minSpan;

  /// The speed bands, from slowest to fastest, each moving more rows per
  /// step than the one before. Below the first, each step moves one row.
  final List<WheelAccelerationLevel> levels;

  /// A level is kept until the speed falls below this share of the speed
  /// that reached it, so a speed near a band's edge doesn't flicker between
  /// two levels.
  final double holdFactor;

  /// Only lists longer than this many screenfuls of rows accelerate, so
  /// short menus always move one row per step. Used by the list screen, not
  /// by [WheelAcceleration].
  final double minListScreens;

  /// Only lists longer than this many rows accelerate, however tall the
  /// screen, so a list that one or two turns already cover keeps the
  /// precision of one row per step. Used by the list screen.
  final int minRows;

  /// While accelerating, the list screen asks its source for this many steps'
  /// worth of rows past the highlight, on top of a screenful, so a fast spin
  /// doesn't run into rows that haven't loaded. 32 steps is about half a
  /// second of spinning.
  final int lookaheadSteps;

  @override
  bool operator ==(Object other) =>
      other is WheelAccelerationConfig &&
      other.window == window &&
      other.minSpan == minSpan &&
      listEquals(other.levels, levels) &&
      other.holdFactor == holdFactor &&
      other.minListScreens == minListScreens &&
      other.minRows == minRows &&
      other.lookaheadSteps == lookaheadSteps;

  @override
  int get hashCode => Object.hash(
    window,
    minSpan,
    Object.hashAll(levels),
    holdFactor,
    minListScreens,
    minRows,
    lookaheadSteps,
  );
}

/// Decides how many rows each click wheel step moves, from how fast the
/// wheel is turning.
///
/// Call [step] once per wheel step. It remembers when the steps came, works
/// out the speed over the last [WheelAccelerationConfig.window], and returns
/// the rows to move: 1 below the first level's speed, so slow turning is
/// exactly one row per step, and more on a fast, sustained spin. The rows
/// per step climb at most one level per step, and drop as soon as the speed
/// falls below a level's hold speed. Reversing direction starts over at 1,
/// and so does the time going backwards (the wall clock can be corrected).
///
/// Time comes from `clock` (package:clock), so tests can control it, or from
/// [now] when given.
class WheelAcceleration {
  WheelAcceleration({
    this.config = const WheelAccelerationConfig(),
    DateTime Function()? now,
  }) : _now = now ?? (() => clock.now()) {
    // Durations can't be compared in a const constructor, so the config is
    // checked here.
    assert(config.minSpan < config.window, 'minSpan must be under window.');
    assert(() {
      for (int i = 1; i < config.levels.length; i++) {
        final WheelAccelerationLevel before = config.levels[i - 1];
        final WheelAccelerationLevel level = config.levels[i];
        if (level.stepsPerSecond <= before.stepsPerSecond ||
            level.rowsPerStep <= before.rowsPerStep) {
          return false;
        }
      }
      return true;
    }(), 'Levels must go from slowest to fastest, with more rows each.');
  }

  final WheelAccelerationConfig config;
  final DateTime Function() _now;

  final Queue<DateTime> _steps = Queue<DateTime>();
  int _direction = 0;

  // 0 is one row per step; n is config.levels[n - 1].
  int _level = 0;

  // The speed measured at the last step, in steps per second.
  double _lastSpeed = 0;

  /// The rows per step of the last [step].
  int get rowsPerStep =>
      _level == 0 ? 1 : config.levels[_level - 1].rowsPerStep;

  /// Whether the wheel was turning at least as fast as the first level at the
  /// last [step], even if that step wasn't [step]'s `enabled`.
  bool get isFast =>
      config.levels.isNotEmpty &&
      _lastSpeed >= config.levels.first.stepsPerSecond;

  /// Records a wheel step in [direction] (+1 or -1, as from the wheel) and
  /// returns how many rows it moves, always at least 1. A [direction] of 0
  /// isn't a step: it changes nothing and returns 1.
  ///
  /// While [enabled] is false, such as on a list too short to accelerate,
  /// the speed is still measured ([isFast]) but the rows per step stay at 1,
  /// so once it's enabled again they climb a level at a time from 1.
  int step(int direction, {bool enabled = true}) {
    if (direction == 0) {
      return 1;
    }
    final DateTime now = _now();
    if (_steps.isNotEmpty && now.isBefore(_steps.last)) {
      reset();
    }
    if (direction.sign != _direction) {
      reset();
      _direction = direction.sign;
    }
    _steps.addLast(now);
    while (now.difference(_steps.first) > config.window) {
      _steps.removeFirst();
    }

    final double speed = _speed(now);
    _lastSpeed = speed;
    int reach = 0;
    int hold = 0;
    for (int i = 0; i < config.levels.length; i++) {
      final double threshold = config.levels[i].stepsPerSecond;
      if (speed >= threshold) {
        reach = i + 1;
      }
      if (speed >= threshold * config.holdFactor) {
        hold = i + 1;
      }
    }
    if (!enabled) {
      _level = 0;
    } else if (reach > _level) {
      _level++;
    } else if (hold < _level) {
      _level = hold;
    }
    return rowsPerStep;
  }

  /// Forgets the steps so far, back to one row per step.
  void reset() {
    _steps.clear();
    _direction = 0;
    _level = 0;
    _lastSpeed = 0;
  }

  /// Steps per second over the remembered steps, or 0 if they span less
  /// than [WheelAccelerationConfig.minSpan].
  double _speed(DateTime now) {
    final Duration span = now.difference(_steps.first);
    if (span < config.minSpan || span == Duration.zero) {
      return 0;
    }
    return (_steps.length - 1) *
        Duration.microsecondsPerSecond /
        span.inMicroseconds;
  }
}
