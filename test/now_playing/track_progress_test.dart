import 'package:flutter_test/flutter_test.dart';

import 'package:rotor/src/now_playing/track_progress.dart';
import 'package:rotor/src/playback/playback.dart';

final DateTime _received = DateTime.utc(2026, 11, 30, 8);

PlayerState _player({
  Duration position = const Duration(minutes: 1),
  Duration duration = const Duration(minutes: 3),
  bool paused = false,
  double speed = 1,
  DateTime? reportedAt,
}) => PlayerState(
  trackUri: 'spotify:track:a',
  trackName: 'Song',
  artistName: 'Artist',
  albumName: 'Album',
  position: position,
  duration: duration,
  isPaused: paused,
  playbackSpeed: speed,
  reportedAt: reportedAt ?? _received,
);

DateTime _after(Duration elapsed) => _received.add(elapsed);

void main() {
  group('positionAt', () {
    test('moves on from the reported position while playing', () {
      expect(
        TrackProgress.positionAt(
          _player(),
          _after(const Duration(seconds: 2, milliseconds: 500)),
        ),
        const Duration(minutes: 1, seconds: 2, milliseconds: 500),
      );
    });

    test('stays while paused', () {
      expect(
        TrackProgress.positionAt(
          _player(paused: true),
          _after(const Duration(seconds: 30)),
        ),
        const Duration(minutes: 1),
      );
    });

    test('follows the playback speed', () {
      expect(
        TrackProgress.positionAt(
          _player(speed: 1.5),
          _after(const Duration(seconds: 10)),
        ),
        const Duration(minutes: 1, seconds: 15),
      );
    });

    test('treats a speed of 0 while playing as normal speed', () {
      expect(
        TrackProgress.positionAt(
          _player(speed: 0),
          _after(const Duration(seconds: 10)),
        ),
        const Duration(minutes: 1, seconds: 10),
      );
    });

    test('stops at the end of the track', () {
      expect(
        TrackProgress.positionAt(_player(), _after(const Duration(hours: 1))),
        const Duration(minutes: 3),
      );
    });

    test('doesn\'t go back for a clock before the report', () {
      expect(
        TrackProgress.positionAt(
          _player(),
          _received.subtract(const Duration(seconds: 5)),
        ),
        const Duration(minutes: 1),
      );
    });

    test('a state never received stays where it is', () {
      const PlayerState unstamped = PlayerState(
        trackUri: 'spotify:track:a',
        trackName: '',
        artistName: '',
        albumName: '',
        position: Duration(seconds: 7),
        duration: Duration(minutes: 3),
        isPaused: false,
      );
      expect(
        TrackProgress.positionAt(unstamped, _after(const Duration(minutes: 1))),
        const Duration(seconds: 7),
      );
    });

    test('advance moves on from another position and time', () {
      expect(
        TrackProgress.advance(
          _player(),
          from: const Duration(minutes: 2),
          since: _after(const Duration(seconds: 10)),
          now: _after(const Duration(seconds: 13)),
        ),
        const Duration(minutes: 2, seconds: 3),
      );
    });
  });

  group('skipped', () {
    const Duration hour = Duration(hours: 1);
    const Duration margin = Duration(seconds: 1);

    test('skips by the intervals of the iPod\'s podcasts', () {
      expect(TrackProgress.skipBack, const Duration(seconds: 15));
      expect(TrackProgress.skipForward, const Duration(seconds: 30));
      expect(
        TrackProgress.skipped(
          const Duration(minutes: 10),
          TrackProgress.skipForward,
          hour,
        ),
        const Duration(minutes: 10, seconds: 30),
      );
      expect(
        TrackProgress.skipped(
          const Duration(minutes: 10),
          -TrackProgress.skipBack,
          hour,
        ),
        const Duration(minutes: 9, seconds: 45),
      );
    });

    test('never goes before the start', () {
      expect(
        TrackProgress.skipped(
          const Duration(seconds: 10),
          -TrackProgress.skipBack,
          hour,
        ),
        Duration.zero,
      );
      expect(
        TrackProgress.skipped(Duration.zero, -TrackProgress.skipBack, hour),
        Duration.zero,
      );
    });

    test('stops the margin before the end', () {
      expect(
        TrackProgress.skipped(
          hour - const Duration(seconds: 10),
          TrackProgress.skipForward,
          hour,
          endMargin: margin,
        ),
        hour - margin,
      );
      expect(
        TrackProgress.skipped(
          hour - const Duration(seconds: 10),
          TrackProgress.skipForward,
          hour,
        ),
        hour,
      );
    });

    test('never goes back for a skip forward', () {
      // Already past the margin, such as from Spotify's own position.
      expect(
        TrackProgress.skipped(
          hour - const Duration(milliseconds: 200),
          TrackProgress.skipForward,
          hour,
          endMargin: margin,
        ),
        hour - const Duration(milliseconds: 200),
      );
    });

    test('a track shorter than the margin stays at the start', () {
      expect(
        TrackProgress.skipped(
          Duration.zero,
          TrackProgress.skipForward,
          const Duration(milliseconds: 500),
          endMargin: margin,
        ),
        Duration.zero,
      );
    });
  });

  test('clamp keeps a position within the track', () {
    const Duration track = Duration(minutes: 3);
    expect(
      TrackProgress.clamp(const Duration(seconds: -1), track),
      Duration.zero,
    );
    expect(TrackProgress.clamp(const Duration(minutes: 4), track), track);
    expect(
      TrackProgress.clamp(const Duration(minutes: 1), track),
      const Duration(minutes: 1),
    );
    // No known length: only kept above zero.
    expect(
      TrackProgress.clamp(const Duration(minutes: 4), Duration.zero),
      const Duration(minutes: 4),
    );
  });

  test('fraction is how far through the track, from 0 to 1', () {
    const Duration track = Duration(minutes: 4);
    expect(TrackProgress.fraction(Duration.zero, track), 0);
    expect(TrackProgress.fraction(const Duration(minutes: 1), track), 0.25);
    expect(TrackProgress.fraction(const Duration(minutes: 5), track), 1);
    expect(
      TrackProgress.fraction(const Duration(minutes: 1), Duration.zero),
      0,
    );
  });

  test('a scrub step is 5 s, or more so 120 steps cover a long track', () {
    expect(
      TrackProgress.scrubStep(const Duration(minutes: 3)),
      const Duration(seconds: 5),
    );
    expect(
      TrackProgress.scrubStep(const Duration(minutes: 10)),
      const Duration(seconds: 5),
    );
    expect(
      TrackProgress.scrubStep(const Duration(minutes: 11)),
      const Duration(seconds: 6),
    );
    expect(
      TrackProgress.scrubStep(const Duration(hours: 1)),
      const Duration(seconds: 30),
    );
    expect(TrackProgress.scrubStep(Duration.zero), const Duration(seconds: 5));
  });

  group('times', () {
    test('elapsed shows minutes and seconds, and hours past an hour', () {
      expect(TrackProgress.elapsedText(Duration.zero), '0:00');
      expect(
        TrackProgress.elapsedText(
          const Duration(minutes: 1, seconds: 24, milliseconds: 900),
        ),
        '1:24',
      );
      expect(
        TrackProgress.elapsedText(const Duration(minutes: 12, seconds: 5)),
        '12:05',
      );
      expect(
        TrackProgress.elapsedText(
          const Duration(hours: 1, minutes: 2, seconds: 3),
        ),
        '1:02:03',
      );
    });

    test('remaining counts down from the length, with a minus', () {
      const Duration track = Duration(minutes: 3, seconds: 22);
      expect(
        TrackProgress.remainingText(
          const Duration(minutes: 1, seconds: 24, milliseconds: 900),
          track,
        ),
        '-1:58',
      );
      expect(TrackProgress.remainingText(Duration.zero, track), '-3:22');
      expect(TrackProgress.remainingText(track, track), '-0:00');
      expect(
        TrackProgress.remainingText(const Duration(minutes: 5), track),
        '-0:00',
      );
      expect(
        TrackProgress.remainingText(
          Duration.zero,
          const Duration(hours: 1, minutes: 5),
        ),
        '-1:05:00',
      );
    });
  });
}
