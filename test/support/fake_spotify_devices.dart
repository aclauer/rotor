import 'dart:async';

import 'package:rotor/src/spotify/spotify_devices.dart';

/// A [SpotifyDevices] in memory. A transfer makes the device active, as
/// Spotify does.
class FakeSpotifyDevices implements SpotifyDevices {
  FakeSpotifyDevices({
    List<SpotifyDevice> devices = const <SpotifyDevice>[],
    this.playing = false,
  }) : list = List<SpotifyDevice>.of(devices);

  /// The devices Spotify lists.
  List<SpotifyDevice> list;

  /// What [isPlaying] answers.
  bool playing;

  /// Thrown by every call while set.
  Exception? error;

  /// Thrown by [transfer] only, while set.
  Exception? transferError;

  /// Whether Spotify still lists the old active device after a transfer,
  /// as it can for a while.
  bool reportsLate = false;

  /// When set, every call waits for it to complete.
  Completer<void>? gate;

  /// How many times the devices were loaded.
  int loads = 0;

  /// Each transfer: the device ID and whether it asked to play.
  final List<(String, bool)> transfers = <(String, bool)>[];

  Future<void> _call() async {
    await gate?.future;
    final Exception? error = this.error;
    if (error != null) {
      throw error;
    }
  }

  @override
  Future<List<SpotifyDevice>> devices() async {
    loads++;
    await _call();
    return List<SpotifyDevice>.of(list);
  }

  @override
  Future<bool> isPlaying() async {
    await _call();
    return playing;
  }

  @override
  Future<void> transfer(String deviceId, {required bool play}) async {
    await _call();
    final Exception? error = transferError;
    if (error != null) {
      throw error;
    }
    transfers.add((deviceId, play));
    if (reportsLate) {
      return;
    }
    list = <SpotifyDevice>[
      for (final SpotifyDevice d in list)
        d.copyWith(isActive: d.id == deviceId),
    ];
  }
}
