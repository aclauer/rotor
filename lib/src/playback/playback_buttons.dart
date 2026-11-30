import 'dart:async';

import 'package:rotor/src/playback/playback.dart';

/// What the click wheel's playback buttons do: the one place they're wired.
///
/// The device shell calls these for ⏯ (bottom), ⏮ (left) and ⏭ (right),
/// on every screen. Without a [Playback] they do nothing.
class PlaybackButtons {
  const PlaybackButtons(this.playback);

  final Playback? playback;

  /// ⏯: pauses, or resumes. Connects to Spotify first if needed.
  void playPause() => _run((Playback playback) => playback.togglePlayPause());

  /// ⏮: the previous track, or the start of this one after a few seconds,
  /// as Spotify decides.
  void previous() => _run((Playback playback) => playback.skipPrevious());

  /// ⏭: the next track.
  void next() => _run((Playback playback) => playback.skipNext());

  void _run(Future<void> Function(Playback playback) command) {
    final Playback? playback = this.playback;
    if (playback != null) {
      unawaited(command(playback));
    }
  }
}
