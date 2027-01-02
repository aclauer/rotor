import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:rotor/src/playback/playback.dart';

/// A [Playback] that counts the commands given to it, so something that
/// sends several in a row can tell that the user gave one meanwhile.
///
/// Every command from the app goes through it. Commands sent to [inner]
/// don't count.
class CountedPlayback implements Playback {
  CountedPlayback(this.inner) {
    inner.errors.listen(_errors.add, onDone: _errors.close);
  }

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
  Stream<PlaybackError> get errors => _errors.stream;
  final StreamController<PlaybackError> _errors =
      StreamController<PlaybackError>.broadcast(sync: true);

  /// Tells of [error] as if the player had.
  void report(PlaybackError error) {
    if (!_errors.isClosed) {
      _errors.add(error);
    }
  }

  /// The songs last listed to be played in order, as URIs, or none: what a
  /// player without a context goes by.
  List<String> get listed => switch (_request) {
    PlayTrackList(:final List<String> uris) => uris,
    PlayInContext(:final List<String> queueUris) => queueUris,
    PlayShuffled(:final ShuffleQueue? queue) => queue?.uris ?? const <String>[],
    _ => const <String>[],
  };
  PlayRequest? _request;

  /// Forgets what [inner] would have played after a song by itself, before a
  /// command that isn't counted and isn't a play.
  void forgetPlan() {
    if (inner case final PlansAhead inner) {
      inner.forgetPlan();
    }
  }

  /// Plays [request] as part of a command that was counted already.
  Future<void> playOn(PlayRequest request) {
    _request = request;
    return inner.play(request);
  }

  @override
  Future<void> play(PlayRequest request) {
    _playCommands++;
    return _count(() => playOn(request));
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
