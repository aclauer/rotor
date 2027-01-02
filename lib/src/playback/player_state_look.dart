import 'package:rotor/src/playback/playback.dart';

/// How far a position may be from where it was expected before that counts as
/// a seek.
const Duration seekTolerance = Duration(seconds: 2);

/// Whether something that showed [shown], and moves the position on by
/// itself while playing, looks the same with the later [player]. So what
/// iOS draws outside the app is only told about changes that show.
bool looksSame(PlayerState? shown, PlayerState player) {
  if (shown == null ||
      shown.trackUri != player.trackUri ||
      shown.trackName != player.trackName ||
      shown.artistName != player.artistName ||
      shown.albumName != player.albumName ||
      shown.imageRef != player.imageRef ||
      shown.duration != player.duration ||
      shown.isPaused != player.isPaused ||
      (!player.isPaused && shown.playbackSpeed != player.playbackSpeed)) {
    return false;
  }
  Duration expected = shown.position;
  final DateTime? from = shown.reportedAt;
  final DateTime? to = player.reportedAt;
  if (!shown.isPaused && from != null && to != null) {
    expected += to.difference(from) * shown.playbackSpeed;
  }
  return (player.position - expected).abs() < seekTolerance;
}
