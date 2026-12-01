import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:rotor/src/playback/playback.dart';

/// A [Playback] that records its commands and plays nothing.
///
/// Set [error] to make every command fail with it, the way the real one
/// does: the error goes to [errors] and the command ends normally.
class FakePlayback implements Playback {
  final ValueNotifier<PlaybackState> _state = ValueNotifier<PlaybackState>(
    const PlaybackState(),
  );
  final StreamController<PlayerState> _playerStates =
      StreamController<PlayerState>.broadcast();
  final StreamController<PlaybackError> _errors =
      StreamController<PlaybackError>.broadcast(sync: true);

  /// Every command, in order: a [PlayRequest], or `'playPause'`, `'next'`
  /// or `'previous'`.
  final List<Object> commands = <Object>[];

  /// The [PlayRequest]s among [commands].
  List<PlayRequest> get requests => commands.whereType<PlayRequest>().toList();

  /// Makes every command fail with it, if set.
  PlaybackError? error;

  @override
  ValueListenable<PlaybackState> get state => _state;

  @override
  Stream<PlayerState> get playerStates => _playerStates.stream;

  @override
  Stream<PlaybackError> get errors => _errors.stream;

  /// Sets the connection, such as [PlaybackConnection.connecting].
  void setConnection(PlaybackConnection connection) {
    _state.value = _state.value.copyWith(connection: connection);
  }

  /// Reports [player] as Spotify's new player state.
  void report(PlayerState player) {
    _state.value = _state.value.copyWith(
      connection: PlaybackConnection.connected,
      player: player,
    );
    _playerStates.add(player);
  }

  Future<void> _run(Object command) async {
    commands.add(command);
    final PlaybackError? error = this.error;
    if (error != null) {
      _errors.add(error);
    }
  }

  @override
  Future<void> play(PlayRequest request) => _run(request);

  @override
  Future<void> togglePlayPause() => _run('playPause');

  @override
  Future<void> skipNext() => _run('next');

  @override
  Future<void> skipPrevious() => _run('previous');
}
