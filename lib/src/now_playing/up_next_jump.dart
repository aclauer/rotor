import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/now_playing/up_next.dart';
import 'package:rotor/src/playback/counted_playback.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// Plays a song of the Up Next list, so that what follows it still does.
///
/// Spotify has no command to jump ahead in its queue. When [inContext] knows
/// a playlist or album that goes on just like the list, playing that from
/// the song is one command. Otherwise it skips forward a song at a time,
/// which keeps the shuffled order and the songs the user queued. The songs
/// passed leave the list as they go by, and may sound for a moment.
///
/// It waits until each skip shows in the list, so it never skips past the
/// song when Spotify passes some by itself. It gives up when a skip doesn't
/// show within [stepTimeout], or when the song doesn't stay for [settle].
///
/// Before each command it checks that it's still wanted: it stops for good
/// after [stop], once [mayGoOn] answers false, and after any other command
/// from the user.
class UpNextJump {
  UpNextJump({
    required this.playback,
    required this.source,
    required this.mayGoOn,
    required this.inContext,
    this.pausesFirst = false,
  }) : _commands = playback.commands,
       _playCommands = playback.playCommands;

  final CountedPlayback playback;
  final UpNextSource source;

  /// Whether the user is still where they chose the song.
  final bool Function() mayGoOn;

  /// A request that plays the last of the songs given from a playlist or
  /// album that has them all, in order, right after the current one, or null
  /// if that isn't certain.
  final Future<PlayRequest?> Function(List<SpotifyTrack?> path) inContext;

  /// Whether music that plays is paused while it skips, so the songs passed
  /// may not sound. An experiment.
  final bool pausesFirst;

  static const Duration stepTimeout = Duration(seconds: 2);
  static const Duration startTimeout = Duration(seconds: 4);
  static const Duration settle = Duration(milliseconds: 700);

  /// How long [inContext] may take before it skips instead.
  static const Duration contextTimeout = Duration(seconds: 1);

  /// How long a song plays before a skip to the same song again, so that one
  /// can be told from it: only its position says that it started over.
  static const Duration repeatDelay = Duration(milliseconds: 1500);

  bool _isStopped = false;
  final int _commands;
  final int _playCommands;

  /// Sends no more commands.
  void stop() => _isStopped = true;

  /// Whether it may send another command.
  bool get isWanted =>
      !_isStopped && playback.commands == _commands && mayGoOn();

  bool get _hasArrived =>
      source.starting != null && source.current == source.starting;

  bool get _isPaused => playback.state.value.player?.isPaused ?? false;

  /// Plays the song [UpNextSource.starting] names, also when that changes on
  /// the way, and returns whether it does.
  Future<bool> run() async {
    final Playback inner = playback.inner;
    final bool wasPaused = _isPaused;
    bool failed = false;
    final StreamSubscription<PlaybackError> errors = playback.errors.listen(
      (_) => failed = true,
    );
    try {
      final int? id = source.starting;
      final List<SpotifyTrack?>? path = source.pathToStarting;
      final PlayRequest? request = path == null
          ? null
          : await inContext(path)
                .timeout(contextTimeout, onTimeout: () => null);
      if (request != null && isWanted && source.starting == id) {
        final int songs = source.songs;
        await inner.play(request);
        if (failed || !isWanted || !await _nextSong(songs, startTimeout)) {
          return false;
        }
        if (source.current != id) {
          return false;
        }
      } else if (pausesFirst && !wasPaused && isWanted) {
        await inner.togglePlayPause();
        if (!isWanted) {
          return false;
        }
        await _until(() => _isPaused, stepTimeout);
      }
      while (true) {
        while (!_hasArrived) {
          final List<SpotifyTrack?>? path = source.pathToStarting;
          if (failed || !isWanted || path == null) {
            return false;
          }
          if (path.first?.uri == playback.state.value.player?.trackUri) {
            await Future<void>.delayed(repeatDelay);
            if (!isWanted) {
              return false;
            }
          }
          final int songs = source.songs;
          await inner.skipNext();
          if (failed || !isWanted || !await _nextSong(songs, stepTimeout)) {
            return false;
          }
        }
        await Future<void>.delayed(settle);
        if (_hasArrived) {
          return true;
        }
        // Another song was chosen during the rest, which this goes on to, or
        // the song didn't stay, which ends it.
      }
    } finally {
      // Music paused before plays once the song is there, and music paused by
      // this plays however it ended. Paused states can also come while a song
      // loads, so this reads the state only after a rest, and leaves alone
      // what the user decided meanwhile.
      final bool pausedByThis = pausesFirst && !wasPaused;
      if (pausedByThis && !_hasArrived) {
        await Future<void>.delayed(settle);
      }
      if (_isPaused &&
          playback.playCommands == _playCommands &&
          (pausedByThis || (!failed && _hasArrived && isWanted)) &&
          !_isInBackground) {
        await inner.togglePlayPause();
      }
      unawaited(errors.cancel());
    }
  }

  /// From there, playing could open the Spotify app.
  static bool get _isInBackground =>
      switch (WidgetsBinding.instance.lifecycleState) {
        AppLifecycleState.hidden ||
        AppLifecycleState.paused ||
        AppLifecycleState.detached => true,
        _ => false,
      };

  Future<bool> _nextSong(int before, Duration timeout) =>
      _until(() => source.songs != before, timeout);

  /// Waits until [condition] holds, and returns whether it did in time. It's
  /// checked whenever the list or the player changes.
  Future<bool> _until(bool Function() condition, Duration timeout) async {
    if (condition()) {
      return true;
    }
    final Completer<void> done = Completer<void>();
    void check() {
      if (condition() && !done.isCompleted) {
        done.complete();
      }
    }

    source.addListener(check);
    playback.state.addListener(check);
    await done.future.timeout(timeout, onTimeout: () {});
    source.removeListener(check);
    playback.state.removeListener(check);
    return condition();
  }
}

/// The request that plays the last of [path] in the playlist or album
/// [contextUri], whose songs are [songs] as far as loaded, or null unless
/// [path] is exactly what follows [currentUri] there.
///
/// A song that is in the list twice makes its place uncertain. So does a
/// short [path], which could match by chance; skipping is quick then anyway.
PlayRequest? requestInContext({
  required String contextUri,
  required List<SpotifyTrack> songs,
  required String currentUri,
  required List<SpotifyTrack?> path,
}) {
  int count(String uri) =>
      songs.where((SpotifyTrack song) => song.uri == uri).length;
  final SpotifyTrack? target = path.lastOrNull;
  final int start =
      songs.indexWhere((SpotifyTrack song) => song.uri == currentUri) + 1;
  if (path.length < minContextPath ||
      target == null ||
      count(currentUri) != 1 ||
      count(target.uri) != 1 ||
      start + path.length > songs.length) {
    return null;
  }
  for (int i = 0; i < path.length; i++) {
    if (songs[start + i].uri != path[i]?.uri) {
      return null;
    }
  }
  final SpotifyTrack song = songs[start + path.length - 1];
  final int? position = song.position;
  return position == null
      ? null
      : PlayRequest.inContext(
          contextUri: contextUri,
          trackUri: song.uri,
          index: position,
          trackName: song.name,
        );
}

/// The fewest songs [requestInContext] goes by.
const int minContextPath = 4;
