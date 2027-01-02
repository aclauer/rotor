import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'package:rotor/src/now_playing/track_progress.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/similar/similar_songs.dart';
import 'package:rotor/src/similar/song_name.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// A [Playback] that goes on with similar music after a song that asks for
/// it ([PlayRequest.similarTo]), and otherwise passes everything to [inner].
///
/// The song starts as it would without this. Once it plays, similar songs are
/// looked up in the background. What follows is only replaced between two
/// songs, as a new list can't be sent to Spotify without a break: when the
/// next song of the album has just begun, or when the music stops after a
/// song with none after it.
///
/// **When in doubt, it does nothing,** and the album plays on, as the user
/// pressed nothing:
///
/// - Only the song right after the last one of the album counts as the album
///   going on. A song the user queued plays, and anything else, such as
///   another list or a jump, ends the plan.
/// - It has to come when the one before was due to end, or sooner, as after a
///   skip. So nothing starts when Rotor was away meanwhile.
/// - Nothing happens for a few seconds after ⏯, or if the music is paused.
/// - Losing the connection, turning it off or a new selection ends the plan,
///   its requests included.
/// - It plays only through [GoesOn.goOn], once, whether or not that works.
class SimilarPlayback implements PlansAhead {
  /// [isOn] is asked before each step, and again whenever [changes] tells.
  SimilarPlayback(
    this.inner, {
    required this._source,
    required this._playable,
    required this._albumSongs,
    required this._isOn,
    required this._changes,
  }) {
    _states = inner.playerStates.listen(_changed);
    inner.state.addListener(_connectionChanged);
    _changes.addListener(_switched);
  }

  /// The fewest similar songs worth replacing the album for.
  static const int minSongs = 3;

  /// The most similar songs that follow.
  static const int maxSongs = 30;

  /// How far into a song of the album it may still be replaced.
  static const Duration startWindow = Duration(seconds: 3);

  /// How long a replacement that has begun may still send something.
  static const Duration sendWindow = Duration(seconds: 2);

  /// How far from a song's expected end its end may be reported.
  static const Duration endWindow = Duration(seconds: 5);

  /// How long after ⏯ nothing happens by itself.
  static const Duration afterToggle = Duration(seconds: 5);

  /// How long the music has to stay stopped after the song.
  static const Duration stopSettle = Duration(seconds: 1);

  /// How long the song may take to start.
  static const Duration startLimit = Duration(minutes: 1);

  /// How many songs from outside the album may play before it gives up.
  static const int maxOthers = 20;

  final GoesOn inner;
  final SimilarSongsSource _source;

  /// The songs, from the first that can play.
  final Future<List<SimilarSong>> Function(
    List<SimilarSong> songs,
    Cancellation cancelled,
  )
  _playable;

  /// The songs of the album with the given URI, in order.
  final Future<List<SpotifyTrack>> Function(String albumUri) _albumSongs;
  final bool Function() _isOn;
  final Listenable _changes;
  late final StreamSubscription<PlayerState> _states;

  _Plan? _plan;
  DateTime? _toggledAt;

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

  @override
  void forgetPlan() => _drop();

  @override
  Future<void> togglePlayPause() {
    _toggledAt = clock.now();
    return inner.togglePlayPause();
  }

  @override
  Future<void> skipNext() => inner.skipNext();

  @override
  Future<void> skipPrevious() => inner.skipPrevious();

  @override
  Future<void> seek(Duration position) => inner.seek(position);

  @override
  Future<Uint8List?> fetchImage(String imageRef) => inner.fetchImage(imageRef);

  /// Ends the plan for the last selection, and its requests.
  void _drop() {
    _plan?.cancel();
    _plan = null;
  }

  void dispose() {
    _drop();
    _changes.removeListener(_switched);
    inner.state.removeListener(_connectionChanged);
    unawaited(_states.cancel());
  }

  void _switched() {
    if (!_isOn()) {
      _drop();
    }
  }

  bool get _isConnected =>
      inner.state.value.connection == PlaybackConnection.connected;

  void _connectionChanged() {
    // What plays meanwhile isn't known, nor whether the user changed it.
    if ((_plan?.hasStarted ?? false) && !_isConnected) {
      _drop();
    }
  }

  void _changed(PlayerState player) {
    final _Plan? plan = _plan;
    if (plan == null || plan.isGoingOn) {
      return;
    }
    if (!_isOn()) {
      _drop();
      return;
    }
    final bool isSong = plan.isSong(player);
    if (!plan.hasStarted) {
      if (isSong && !player.isPaused && _isConnected) {
        plan
          ..hasStarted = true
          ..begin(player);
        unawaited(_look(plan));
      } else if (clock.now().difference(plan.chosenAt) > startLimit) {
        _drop();
      }
      return;
    }
    if (player.contextUri != null &&
        player.contextUri != plan.album &&
        !(isSong && plan.album == null)) {
      // Something else was started, here or in the Spotify app.
      _drop();
      return;
    }
    if (player.trackUri != plan.track) {
      plan.begin(player);
    } else if (player.isPaused) {
      plan.paused(player);
    } else {
      plan.plays(player);
    }
    if (!plan.follow()) {
      _drop();
      return;
    }
    if (isSong && player.isPaused && _hasEnded(plan)) {
      // Between two songs, a pause may be reported while the next loads.
      plan.stopped ??= Timer(stopSettle, () {
        plan.stopped = null;
        if (identical(_plan, plan) && _hasEnded(plan)) {
          unawaited(_goOn(plan, () => _hasEnded(plan)));
        }
      });
    }
    _replaceAlbum(plan);
  }

  /// Looks for similar songs, then reads the album to know what would
  /// follow. Whatever fails, the album plays on.
  Future<void> _look(_Plan plan) async {
    bool isWanted() => identical(_plan, plan) && _isOn();
    try {
      final List<SimilarSong> found = await _source.find(
        plan.song,
        cancelled: plan.cancelled,
      );
      if (!isWanted()) {
        return;
      }
      final List<SimilarSong> songs = found.length < minSongs
          ? const <SimilarSong>[]
          : SimilarPicker.pick<SimilarSong>(
              await _playable(found, plan.cancelled),
              song: plan.song,
              max: maxSongs,
              title: (SimilarSong song) => song.title,
              artist: (SimilarSong song) => song.artist,
            );
      if (!isWanted() || songs.length < minSongs) {
        return;
      }
      final String? album = plan.album;
      final List<SpotifyTrack>? albumSongs = album == null
          ? null
          : await _albumSongs(album);
      if (!isWanted() || !plan.ready(songs, albumSongs)) {
        return;
      }
      _replaceAlbum(plan);
    } on Object catch (error) {
      debugPrint('Similar songs: none (${error.runtimeType})');
    } finally {
      if (identical(_plan, plan) && plan.songs == null) {
        _drop();
      }
    }
  }

  /// Plays the similar songs if the next song of the album has just begun.
  void _replaceAlbum(_Plan plan) {
    if (_hasJustBegun(plan, startWindow)) {
      unawaited(
        _goOn(plan, () => _hasJustBegun(plan, startWindow + sendWindow)),
      );
    }
  }

  bool get _wasJustToggled {
    final DateTime? toggledAt = _toggledAt;
    return toggledAt != null &&
        clock.now().difference(toggledAt) <= afterToggle;
  }

  /// Whether the song playing now is the next one of the album and began no
  /// longer than [window] ago, when the one before it was due or sooner.
  bool _hasJustBegun(_Plan plan, Duration window) {
    final PlayerState? player = inner.state.value.player;
    final DateTime now = clock.now();
    return plan.isAtNext &&
        player != null &&
        player.trackUri == plan.track &&
        !player.isPaused &&
        !_wasJustToggled &&
        now.difference(plan.trackSince!) <= window &&
        TrackProgress.positionAt(player, now) <= window;
  }

  /// Whether the song has just played to its end, with none after it.
  bool _hasEnded(_Plan plan) {
    final PlayerState? player = inner.state.value.player;
    final DateTime? due = plan.dueAt;
    return plan.isLast &&
        player != null &&
        player.isPaused &&
        plan.isSong(player) &&
        _Plan.isAtAnEnd(player) &&
        !_wasJustToggled &&
        due != null &&
        clock.now().difference(due).abs() <= endWindow;
  }

  /// Plays the similar songs, as long as [isRight] holds.
  Future<void> _goOn(_Plan plan, bool Function() isRight) async {
    final List<SimilarSong>? songs = plan.songs;
    bool isWanted() =>
        identical(_plan, plan) && _isOn() && _isConnected && isRight();
    if (songs == null || plan.isGoingOn || !isWanted()) {
      return;
    }
    plan.isGoingOn = true;
    final bool plays = await inner.goOn(
      // The song itself comes first, so that ⏮ goes back to it.
      PlayTrackList(<String>[
        plan.uri,
        for (final SimilarSong song in songs) song.uri,
      ], index: 1),
      isWanted: isWanted,
    );
    debugPrint('Similar songs: ${plays ? 'they follow' : 'not played'}');
    if (identical(_plan, plan)) {
      _drop();
    }
  }
}

/// What to do after one selection, and what has played since.
class _Plan {
  _Plan(this.song, PlayRequest request)
    : uri = request.startUri,
      album = switch (request) {
        PlayInContext(:final String contextUri) => contextUri,
        _ => null,
      };

  final SongName song;
  final String uri;

  /// The album the song was started in, or null when it plays on its own.
  final String? album;
  final DateTime chosenAt = clock.now();
  final Cancellation cancelled = Cancellation();

  bool hasStarted = false;
  bool isGoingOn = false;

  /// The song playing now, whichever it is, and since when.
  String? track;
  DateTime? trackSince;

  /// When the song playing now should end, or null while it's paused.
  DateTime? dueAt;

  /// The songs that began since the last [follow], each with whether it came
  /// when it could.
  final List<({PlayerState player, bool isInTime})> _begun =
      <({PlayerState player, bool isInTime})>[];

  /// How long the chosen song is.
  Duration _length = Duration.zero;

  List<SpotifyTrack>? _albumSongs;
  int _place = 0;
  int _others = 0;

  /// Whether the song playing now is the one right after the last one of the
  /// album, and nobody paused it.
  bool get isAtNext => _isNext && !_wasPaused;
  bool _isNext = false;
  bool _wasPaused = false;

  /// Whether nothing comes after the chosen song, and it's the last one
  /// played.
  bool get isLast =>
      songs != null &&
      track != null &&
      (album == null || _place == (_albumSongs?.length ?? 0) - 1);

  /// Runs while the music may have stopped after the song.
  Timer? stopped;

  /// The similar songs, once everything needed is known.
  List<SimilarSong>? songs;

  void cancel() {
    stopped?.cancel();
    cancelled.cancel();
  }

  /// Whether [player] has the chosen song. Spotify may play it under another
  /// URI.
  bool isSong(PlayerState player) =>
      player.trackUri == uri ||
      (player.trackName == song.title &&
          player.artistName.startsWith(song.artists.first) &&
          player.contextUri == album);

  /// Whether [player] is at its start or its end, where a list that has
  /// ended stops.
  static bool isAtAnEnd(PlayerState player) =>
      player.duration > Duration.zero &&
      (player.position <= const Duration(seconds: 1) ||
          player.position >= player.duration);

  void begin(PlayerState player) {
    final DateTime now = clock.now();
    final DateTime? due = dueAt;
    _begun.add((
      player: player,
      isInTime: due != null && now.difference(due) <= SimilarPlayback.endWindow,
    ));
    if (track == null) {
      _length = player.duration;
    }
    track = player.trackUri;
    trackSince = now;
    _wasPaused = false;
    dueAt = null;
    if (!player.isPaused) {
      plays(player);
    }
  }

  void plays(PlayerState player) =>
      dueAt = clock.now().add(player.duration - player.position);

  void paused(PlayerState player) {
    final DateTime? due = dueAt;
    final bool mayHaveEnded =
        due != null &&
        isAtAnEnd(player) &&
        clock.now().difference(due).abs() <= SimilarPlayback.endWindow;
    if (!mayHaveEnded) {
      dueAt = null;
      if (player.position > Duration.zero) {
        // Paused by someone, rather than still loading.
        _wasPaused = true;
      }
    }
  }

  /// Takes what the search found. Answers false if the song isn't where it
  /// should be in its album.
  bool ready(List<SimilarSong> found, List<SpotifyTrack>? albumSongs) {
    if (albumSongs != null) {
      _place = albumSongs.indexWhere((SpotifyTrack track) => track.uri == uri);
      if (_place < 0) {
        // Spotify may list another copy of it.
        _place = albumSongs.indexWhere(
          (SpotifyTrack track) =>
              track.name == song.title && _isAsLong(track, _length),
        );
      }
      if (_place < 0) {
        return false;
      }
    }
    _albumSongs = albumSongs;
    songs = found;
    if (!follow()) {
      songs = null;
      return false;
    }
    return true;
  }

  /// Follows the songs that began through the album, once it's known.
  /// Answers false when they aren't the album going on, nor songs from a
  /// queue.
  bool follow() {
    if (songs == null) {
      return true;
    }
    for (final (:PlayerState player, :bool isInTime) in _begun) {
      final int place = isSong(player) ? _placeOfSong : _placeOf(player);
      _isNext = false;
      if (place < 0) {
        if (album == null || ++_others > SimilarPlayback.maxOthers) {
          return false;
        }
        continue;
      }
      // ⏮ goes back one song. Anything else was chosen.
      if ((place - _place).abs() > 1) {
        return false;
      }
      _isNext = place == _place + 1 && isInTime;
      _place = place;
    }
    _begun.clear();
    return true;
  }

  late final int _placeOfSong = album == null ? 0 : _place;

  int _placeOf(PlayerState player) =>
      _albumSongs?.indexWhere(
        (SpotifyTrack track) =>
            track.uri == player.trackUri ||
            (track.name == player.trackName &&
                _isAsLong(track, player.duration)),
      ) ??
      -1;

  static bool _isAsLong(SpotifyTrack track, Duration length) =>
      (track.duration - length).abs() <= const Duration(seconds: 2);
}
