import 'dart:async';

import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_queue.dart';

import '../spotify/fakes.dart';
import 'fake_playback.dart';

/// A made-up Spotify player with a queue: a [FakePlayback] whose ⏭ plays the
/// next of [upcoming], and the [SpotifyQueue] that lists them.
class FakeQueuePlayer extends FakePlayback implements SpotifyQueue {
  FakeQueuePlayer(this.current, List<SpotifyTrack?> upcoming)
    : upcoming = List<SpotifyTrack?>.of(upcoming);

  SpotifyTrack current;

  /// What plays next. A null is a song Spotify passes over by itself.
  List<SpotifyTrack?> upcoming;

  bool isPaused = true;

  bool? isShuffling;

  /// ⏯ waits for it, if set.
  Completer<void>? toggleGate;

  /// The list the songs are from, if any.
  String? contextUri;

  /// How many times the queue was read.
  int reads = 0;

  /// The songs added, in order.
  final List<String> added = <String>[];

  /// Thrown by [add] while set.
  Exception? addError;

  /// [add] waits for it, if set.
  Completer<void>? addGate;

  /// Whether [upNext] doesn't list added songs yet.
  bool hidesAdded = false;

  // How many of [upcoming] were added, which play before the others.
  int _queued = 0;

  /// Thrown by [upNext] while set.
  Object? queueError;

  /// Answers of [upNext] to give first, before the right ones.
  final List<SpotifyUpNext> lateAnswers = <SpotifyUpNext>[];

  /// Answers of [upNext] wait for it, if set.
  Completer<void>? queueGate;

  /// Whether ⏭ reports the song it plays.
  bool reportsSkips = true;

  static ({String uri, String name}) nameOf(SpotifyTrack track) =>
      (uri: track.uri, name: track.name);

  /// Reports the current song at [position].
  void reportCurrent({Duration position = Duration.zero}) => report(
    PlayerState(
      trackUri: current.uri,
      trackName: current.name,
      artistName: current.artistNames,
      albumName: 'Night Routes',
      position: position,
      duration: current.duration,
      isPaused: isPaused,
      isEpisode: current.isEpisode,
      contextUri: contextUri,
      isShuffling: isShuffling,
    ),
  );

  /// Plays the next song, as when the current one ends.
  void advance() {
    while (upcoming.isNotEmpty && upcoming.first == null) {
      upcoming.removeAt(0);
    }
    if (upcoming.isNotEmpty) {
      current = upcoming.removeAt(0)!;
      _queued = _queued > 0 ? _queued - 1 : 0;
    }
  }

  @override
  Future<void> skipNext() async {
    await super.skipNext();
    if (error == null) {
      advance();
      if (reportsSkips) {
        reportCurrent();
      }
    }
  }

  @override
  Future<void> play(PlayRequest request) async {
    await super.play(request);
    if (request is PlayInContext) {
      while (current.uri != request.trackUri && upcoming.isNotEmpty) {
        advance();
      }
      reportCurrent();
    }
  }

  @override
  Future<void> togglePlayPause() async {
    await super.togglePlayPause();
    await toggleGate?.future;
    isPaused = !isPaused;
    reportCurrent();
  }

  /// What [contextInOrder] answers.
  String? orderedContext;

  /// [contextInOrder] waits for it, if set.
  Completer<void>? orderGate;

  @override
  Future<String?> contextInOrder() async {
    await orderGate?.future;
    return orderedContext;
  }

  @override
  Future<void> add(String uri) async {
    added.add(uri);
    await addGate?.future;
    if (addError case final Exception error) {
      throw error;
    }
    upcoming.insert(_queued++, fakeTrack(uri.split(':').last));
  }

  @override
  Future<SpotifyUpNext> upNext() async {
    reads++;
    final SpotifyUpNext answer = lateAnswers.isNotEmpty
        ? lateAnswers.removeAt(0)
        : SpotifyUpNext(
            current: nameOf(current),
            entries: hidesAdded
                ? upcoming.sublist(_queued)
                : List<SpotifyTrack?>.of(upcoming),
          );
    await queueGate?.future;
    if (queueError case final Object error) {
      // ignore: only_throw_errors
      throw error;
    }
    return answer;
  }
}
