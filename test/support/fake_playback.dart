import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'package:rotor/src/playback/playback.dart';

/// A [Playback] that records its commands and plays nothing.
///
/// Set [error] to make every command fail with it, the way the real one
/// does: the error goes to [errors] and the command ends normally.
class FakePlayback implements GoesOn {
  final ValueNotifier<PlaybackState> _state = ValueNotifier<PlaybackState>(
    const PlaybackState(),
  );
  final StreamController<PlayerState> _playerStates =
      StreamController<PlayerState>.broadcast();
  final StreamController<PlaybackError> _errors =
      StreamController<PlaybackError>.broadcast(sync: true);

  /// Every command, in order: a [PlayRequest], a [Duration] for a seek, or
  /// `'playPause'`, `'next'` or `'previous'`.
  final List<Object> commands = <Object>[];

  /// The [PlayRequest]s among [commands].
  List<PlayRequest> get requests => commands.whereType<PlayRequest>().toList();

  /// The [Duration]s of the seeks among [commands].
  List<Duration> get seeks => commands.whereType<Duration>().toList();

  /// Makes every command fail with it, if set.
  PlaybackError? error;

  /// Ends every [play] only when completed, if set.
  Completer<void>? playGate;

  /// The bytes [fetchImage] returns for each image reference. Others give
  /// null.
  final Map<String, Uint8List> images = <String, Uint8List>{};

  /// Every image reference [fetchImage] was asked for, in order.
  final List<String> imageRequests = <String>[];

  /// Completes [fetchImage]'s answers only when completed, if set.
  Completer<void>? imageGate;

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
  /// Like the real one, it's stamped with the time it arrived.
  void report(PlayerState player) {
    final PlayerState received = player.receivedAt(clock.now());
    _state.value = _state.value.copyWith(
      connection: PlaybackConnection.connected,
      player: received,
    );
    _playerStates.add(received);
  }

  Future<void> _run(Object command) async {
    commands.add(command);
    final PlaybackError? error = this.error;
    if (error != null) {
      _errors.add(error);
    }
  }

  @override
  Future<void> play(PlayRequest request) async {
    await _run(request);
    await playGate?.future;
  }

  /// The lists of each [goOn] that was still wanted when it was sent.
  final List<PlayTrackList> wentOn = <PlayTrackList>[];

  /// Whether Spotify takes the list of a [goOn].
  bool goesOn = true;

  /// How long a [goOn] takes until its request goes out.
  Duration goOnDelay = Duration.zero;

  @override
  Future<bool> goOn(
    PlayTrackList list, {
    required bool Function() isWanted,
  }) async {
    await Future<void>.delayed(goOnDelay);
    if (!isWanted()) {
      return false;
    }
    wentOn.add(list);
    return goesOn;
  }

  @override
  Future<void> togglePlayPause() => _run('playPause');

  @override
  Future<void> skipNext() => _run('next');

  @override
  Future<void> skipPrevious() => _run('previous');

  @override
  Future<void> seek(Duration position) => _run(position);

  @override
  Future<Uint8List?> fetchImage(String imageRef) async {
    imageRequests.add(imageRef);
    await imageGate?.future;
    return images[imageRef];
  }
}
