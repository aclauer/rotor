import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'package:rotor/src/now_playing/track_progress.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/similar/similar_songs.dart';
import 'package:rotor/src/similar/song_name.dart';

/// A [Playback] that goes on with similar music after a song that asks for
/// it ([PlayRequest.similarTo]), and otherwise passes everything to [inner].
///
/// The song starts as it would without this. Once it plays, similar songs are
/// looked up in the background. What follows is only replaced between two
/// songs, as a new list can't be sent to Spotify without a break: when the
/// next song of the album has just begun, or when the music stops after the
/// song. Songs the user queued play first, as they come before the rest of
/// the album.
///
/// Without an answer by then, the album plays on, and the next start of one
/// of its songs is the next chance. Any new selection ends the search for the
/// one before it. Nothing is ever connected or opened for it.
class SimilarPlayback implements Playback {
  SimilarPlayback(
    this.inner, {
    required this._source,
    required this._playable,
    required this._isOn,
  }) {
    _states = inner.playerStates.listen(_changed);
  }

  /// The fewest similar songs worth replacing the album for.
  static const int minSongs = 3;

  /// The most similar songs that follow.
  static const int maxSongs = 30;

  /// How far into a song of the album it may still be replaced.
  static const Duration startWindow = Duration(seconds: 3);

  /// How close to its end the song must have been for a stop to count as its
  /// end rather than a pause.
  static const Duration endMargin = Duration(seconds: 3);

  /// How long the music has to stay stopped after the song.
  static const Duration stopSettle = Duration(seconds: 1);

  /// How long the song may take to start.
  static const Duration startLimit = Duration(minutes: 1);

  /// How many other songs may play before it gives up waiting for the album.
  static const int maxOthers = 20;

  final Playback inner;
  final SimilarSongsSource _source;
  final Future<List<SimilarSong>> Function(List<SimilarSong> songs) _playable;
  final bool Function() _isOn;
  late final StreamSubscription<PlayerState> _states;

  _Plan? _plan;
  DateTime? _commandedAt;

  @override
  ValueListenable<PlaybackState> get state => inner.state;

  @override
  Stream<PlayerState> get playerStates => inner.playerStates;

  @override
  Stream<PlaybackError> get errors => inner.errors;

  @override
  Future<void> play(PlayRequest request) {
    _drop();
    final SongName? song = request.similarTo;
    if (song != null && _isOn()) {
      _plan = _Plan(song, request);
    }
    return inner.play(request);
  }

  Future<void> _command(Future<void> Function() command) {
    _commandedAt = clock.now();
    return command();
  }

  @override
  Future<void> togglePlayPause() => _command(inner.togglePlayPause);

  @override
  Future<void> skipNext() => _command(inner.skipNext);

  @override
  Future<void> skipPrevious() => _command(inner.skipPrevious);

  @override
  Future<void> seek(Duration position) => _command(() => inner.seek(position));

  @override
  Future<Uint8List?> fetchImage(String imageRef) => inner.fetchImage(imageRef);

  /// Ends the search for the last selection, and its request.
  void _drop() {
    _plan?.cancel();
    _plan = null;
  }

  void dispose() {
    _drop();
    unawaited(_states.cancel());
  }

  void _changed(PlayerState player) {
    final _Plan? plan = _plan;
    if (plan == null) {
      return;
    }
    if (!_isOn()) {
      _drop();
      return;
    }
    if (plan.isSong(player)) {
      if (!player.isPaused) {
        if (!plan.hasStarted) {
          plan.hasStarted = true;
          unawaited(_look(plan));
        }
        plan
          ..playing = player
          ..albumName = player.albumName
          ..track = null;
      } else if (_hasEnded(plan, player)) {
        // Between two songs, a pause may be reported while the next loads.
        plan.stopped ??= Timer(stopSettle, () {
          plan.stopped = null;
          final PlayerState? now = inner.state.value.player;
          if (identical(_plan, plan) &&
              now != null &&
              now.isPaused &&
              plan.isSong(now) &&
              _hasEnded(plan, now)) {
            _goOn(plan);
          }
        });
      } else {
        // Paused: only playing on can still lead to its end.
        plan.playing = null;
      }
      return;
    }
    if (!plan.hasStarted) {
      // A song from before the selection, unless it never starts.
      if (clock.now().difference(plan.chosenAt) > startLimit) {
        _drop();
      }
      return;
    }
    if (player.trackUri != plan.track) {
      plan
        ..track = player.trackUri
        ..trackSince = clock.now();
      if (++plan.others > maxOthers) {
        _drop();
        return;
      }
    }
    _replaceAlbum(plan, player);
  }

  /// Looks for similar songs, and plays them if the moment is right when
  /// they arrive.
  Future<void> _look(_Plan plan) async {
    bool isWanted() => identical(_plan, plan);
    try {
      final List<SimilarSong> found = await _source.find(
        plan.song,
        cancelled: plan.cancelled,
      );
      if (!isWanted() || found.length < minSongs) {
        return;
      }
      final List<SimilarSong> playable = await _playable(found);
      if (!isWanted()) {
        return;
      }
      final List<SimilarSong> songs = SimilarPicker.pick<SimilarSong>(
        playable.where((SimilarSong song) => song.uri != plan.uri),
        song: plan.song,
        max: maxSongs,
        title: (SimilarSong song) => song.title,
        artist: (SimilarSong song) => song.artist,
      );
      if (songs.length < minSongs) {
        return;
      }
      plan.songs = songs;
      final PlayerState? player = inner.state.value.player;
      if (player != null && !plan.isSong(player)) {
        _replaceAlbum(plan, player);
      }
    } on SimilarSongsUnavailable {
      debugPrint('Similar songs: the service could not be asked');
    } finally {
      if (isWanted() && plan.songs == null) {
        // The album plays on.
        _drop();
      }
    }
  }

  /// Plays the similar songs if [player] has just begun the next song of the
  /// album.
  void _replaceAlbum(_Plan plan, PlayerState player) {
    final DateTime now = clock.now();
    final bool isNew =
        player.trackUri == plan.track &&
        now.difference(plan.trackSince!) <= startWindow &&
        TrackProgress.positionAt(player, now) <= startWindow;
    if (isNew && !player.isPaused && plan.isFromAlbum(player)) {
      _goOn(plan);
    }
  }

  /// Whether the song, which [player] shows paused, has played to its end
  /// with nothing after it. A pause by the user never counts.
  bool _hasEnded(_Plan plan, PlayerState player) {
    final PlayerState? playing = plan.playing;
    final DateTime now = clock.now();
    final DateTime? commandedAt = _commandedAt;
    if (playing == null ||
        player.duration <= Duration.zero ||
        (commandedAt != null && now.difference(commandedAt) <= endMargin)) {
      return false;
    }
    final bool isAtAnEnd =
        player.position <= const Duration(seconds: 1) ||
        player.position >= player.duration;
    return isAtAnEnd &&
        TrackProgress.positionAt(playing, now) >= player.duration - endMargin;
  }

  void _goOn(_Plan plan) {
    final List<SimilarSong>? songs = plan.songs;
    // While not connected, playing could open the Spotify app.
    if (songs == null ||
        inner.state.value.connection != PlaybackConnection.connected) {
      return;
    }
    _drop();
    debugPrint('Similar songs: ${songs.length} follow');
    // The song itself comes first, so that ⏮ goes back to it.
    unawaited(
      inner.play(
        PlayRequest.trackList(<String>[
          plan.uri,
          for (final SimilarSong song in songs) song.uri,
        ], index: 1),
      ),
    );
  }
}

/// What to do after one selection.
class _Plan {
  _Plan(this.song, PlayRequest request)
    : uri = request.startUri,
      _album = switch (request) {
        PlayInContext(:final String contextUri) => contextUri,
        _ => null,
      };

  final SongName song;
  final String uri;
  final String? _album;
  final DateTime chosenAt = clock.now();
  final Completer<void> _cancelled = Completer<void>();

  Future<void> get cancelled => _cancelled.future;

  bool hasStarted = false;

  /// The song's last state while it plays, or null while it's paused.
  PlayerState? playing;

  /// The song's album, as Spotify names it.
  String? albumName;

  /// The other song that plays, and since when.
  String? track;
  DateTime? trackSince;
  int others = 0;

  /// Runs while the music may have stopped after the song.
  Timer? stopped;

  /// The similar songs, once found.
  List<SimilarSong>? songs;

  void cancel() {
    stopped?.cancel();
    if (!_cancelled.isCompleted) {
      _cancelled.complete();
    }
  }

  /// Spotify may play the song under another URI.
  bool isSong(PlayerState player) =>
      player.trackUri == uri || player.trackName == song.title;

  /// Whether [player] plays another song of the album the song was started
  /// in, rather than one the user queued or started elsewhere.
  bool isFromAlbum(PlayerState player) =>
      _album != null &&
      (player.contextUri == null || player.contextUri == _album) &&
      player.albumName.isNotEmpty &&
      player.albumName == albumName;
}
