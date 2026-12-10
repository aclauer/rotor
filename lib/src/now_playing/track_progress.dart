import 'dart:math' as math;

import 'package:rotor/src/playback/playback.dart';

/// The maths behind the Now Playing progress bar: where playback is between
/// player states, how far a scrub step and an episode skip move, and the
/// times shown.
abstract final class TrackProgress {
  /// The smallest distance one scrub step moves.
  static const Duration minScrubStep = Duration(seconds: 5);

  /// At most this many steps cover a whole track, so a long episode takes
  /// a few turns, not dozens.
  static const int maxScrubSteps = 120;

  /// Where [player] is at [now]: its reported position, moved on by the time
  /// since it was received at its playback speed while it plays, and kept
  /// within the track.
  ///
  /// Spotify reports a new state only when something changes, such as a
  /// pause, a seek or a new track, so the position in between is worked out
  /// here.
  static Duration positionAt(PlayerState player, DateTime now) => advance(
    player,
    from: player.position,
    since: player.reportedAt,
    now: now,
  );

  /// Where [player] is at [now] if it was at [from] at [since]: moved on
  /// while it plays, at its playback speed, and kept within the track.
  static Duration advance(
    PlayerState player, {
    required Duration from,
    required DateTime? since,
    required DateTime now,
  }) {
    Duration position = from;
    if (!player.isPaused && since != null) {
      final double speed = player.playbackSpeed > 0 ? player.playbackSpeed : 1;
      final Duration elapsed = now.difference(since);
      if (elapsed > Duration.zero) {
        position += elapsed * speed;
      }
    }
    return clamp(position, player.duration);
  }

  /// [position] kept between zero and [duration]. With no known duration,
  /// only kept above zero.
  static Duration clamp(Duration position, Duration duration) {
    if (position < Duration.zero) {
      return Duration.zero;
    }
    if (duration > Duration.zero && position > duration) {
      return duration;
    }
    return position;
  }

  /// How far through [duration] [position] is, from 0 to 1.
  static double fraction(Duration position, Duration duration) {
    if (duration <= Duration.zero) {
      return 0;
    }
    return (position.inMicroseconds / duration.inMicroseconds).clamp(0, 1);
  }

  /// How far one scrub step moves in a track of [duration]: [minScrubStep],
  /// or more for long tracks, in whole seconds, so [maxScrubSteps] cover it.
  static Duration scrubStep(Duration duration) {
    final int seconds = (duration.inMilliseconds / 1000 / maxScrubSteps).ceil();
    return Duration(seconds: math.max(minScrubStep.inSeconds, seconds));
  }

  /// How far ⏮ skips back in an episode.
  static const Duration skipBack = Duration(seconds: 15);

  /// How far ⏭ skips forward in an episode.
  static const Duration skipForward = Duration(seconds: 30);

  /// Where a skip of [by] (negative for back) from [from] lands in a track
  /// of [duration]: never before the start, never later than [endMargin]
  /// before the end, and never backwards for a skip forwards (from later
  /// than that).
  static Duration skipped(
    Duration from,
    Duration by,
    Duration duration, {
    Duration endMargin = Duration.zero,
  }) {
    final Duration end = duration > endMargin
        ? duration - endMargin
        : Duration.zero;
    Duration to = from + by;
    if (to > end) {
      to = end;
    }
    if (to < Duration.zero) {
      to = Duration.zero;
    }
    if (by > Duration.zero && to < from) {
      return from;
    }
    return to;
  }

  /// The elapsed time, such as `1:24`, or `1:02:03` past an hour.
  static String elapsedText(Duration position) => _clock(position.inSeconds);

  /// The time left, such as `-1:58`, counted from the whole seconds shown as
  /// elapsed, so the two always add up to the track's length.
  static String remainingText(Duration position, Duration duration) {
    final int left = math.max(0, duration.inSeconds - position.inSeconds);
    return '-${_clock(left)}';
  }

  static String _clock(int totalSeconds) {
    final int seconds = math.max(0, totalSeconds);
    final int hours = seconds ~/ 3600;
    final int minutes = seconds ~/ 60 % 60;
    final String secs = (seconds % 60).toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:$secs';
    }
    return '$minutes:$secs';
  }
}
