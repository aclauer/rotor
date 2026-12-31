import 'package:flutter/foundation.dart';

import 'package:rotor/src/playback/playback.dart';

/// A [Playback] that counts the commands given to it, so something that
/// sends several in a row can tell that the user gave one meanwhile.
///
/// Every command from the app goes through it. Commands sent to [inner]
/// don't count.
class CountedPlayback implements Playback {
  CountedPlayback(this.inner);

  final Playback inner;

  /// How many commands were given so far.
  int get commands => _commands;
  int _commands = 0;

  /// How many of them decide whether music plays: ⏯ and playing something.
  int get playCommands => _playCommands;
  int _playCommands = 0;

  Future<void> _count(Future<void> Function() command) {
    _commands++;
    return command();
  }

  @override
  ValueListenable<PlaybackState> get state => inner.state;

  @override
  Stream<PlayerState> get playerStates => inner.playerStates;

  @override
  Stream<PlaybackError> get errors => inner.errors;

  @override
  Future<void> play(PlayRequest request) {
    _playCommands++;
    return _count(() => inner.play(request));
  }

  @override
  Future<void> togglePlayPause() {
    _playCommands++;
    return _count(inner.togglePlayPause);
  }

  @override
  Future<void> skipNext() => _count(inner.skipNext);

  @override
  Future<void> skipPrevious() => _count(inner.skipPrevious);

  @override
  Future<void> seek(Duration position) => _count(() => inner.seek(position));

  @override
  Future<Uint8List?> fetchImage(String imageRef) => inner.fetchImage(imageRef);
}
