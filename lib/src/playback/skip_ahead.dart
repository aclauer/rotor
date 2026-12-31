import 'dart:async';

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// Whether [player] plays the song or episode [uri], called [name]. Spotify
/// can play a song under another URI than the one listed, so the same name
/// counts too.
bool isPlaying(PlayerState? player, String uri, String name) =>
    player != null &&
    player.hasTrack &&
    (player.trackUri == uri || (name.isNotEmpty && player.trackName == name));

/// Plays entry [index] of [entries], what plays after the current song, by
/// skipping forward to it, and returns whether it got there without an
/// error.
///
/// Spotify has no command to jump ahead. Skipping keeps everything after the
/// song as it is: the rest of the list, the songs the user queued, and the
/// shuffle order. The songs passed are taken off the queue, and may sound
/// for a moment.
///
/// It waits for [playback] to report each song before the next skip, so it
/// stops in time if Spotify passes some songs by itself, such as ones it
/// can't play. If none of them is reported within [stepTimeout], it gives
/// up, since the skip may have been lost. Music that was paused plays once
/// it's there.
Future<bool> skipAhead(
  Playback playback,
  List<SpotifyTrack?> entries,
  int index,
) async {
  bool failed = false;
  final StreamSubscription<PlaybackError> errors = playback.errors.listen(
    (_) => failed = true,
  );
  final bool wasPaused = playback.state.value.player?.isPaused ?? false;
  try {
    int at = -1;
    while (at < index) {
      final int next = at + 1;
      await playback.skipNext();
      if (failed) {
        return false;
      }
      final int? reached = await _reached(playback, entries, next, index);
      if (reached == null) {
        return false;
      }
      at = reached;
    }
    if (wasPaused && (playback.state.value.player?.isPaused ?? false)) {
      await playback.togglePlayPause();
    }
    return !failed;
  } finally {
    unawaited(errors.cancel());
  }
}

/// How long [skipAhead] waits for each song to be reported.
const Duration stepTimeout = Duration(seconds: 2);

/// The entry playing after a skip that should have gone to [next]: that one
/// once it's reported, or else a later one up to [last] if that's what plays
/// by then, or null if it's none of them. An entry that can't be shown can't
/// be recognized, so it counts as reached.
Future<int?> _reached(
  Playback playback,
  List<SpotifyTrack?> entries,
  int next,
  int last,
) async {
  bool isAt(int index) {
    final SpotifyTrack? track = entries[index];
    return track != null &&
        isPlaying(playback.state.value.player, track.uri, track.name);
  }

  if (entries[next] == null) {
    return next;
  }
  if (!isAt(next)) {
    final Completer<void> reported = Completer<void>();
    void check() {
      if (isAt(next) && !reported.isCompleted) {
        reported.complete();
      }
    }

    playback.state.addListener(check);
    await reported.future.timeout(stepTimeout, onTimeout: () {});
    playback.state.removeListener(check);
  }
  for (int reached = next; reached <= last; reached++) {
    if (isAt(reached)) {
      return reached;
    }
  }
  return null;
}
