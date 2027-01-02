import 'dart:async';
import 'dart:math';

import 'fake_catalog.dart';

/// Plays songs the way Spotify does, without sound.
///
/// The position moves with real time, a song that ends starts the next one,
/// and every change is reported through [onChange], whether Rotor asked for
/// it or it was made elsewhere, such as in the Spotify app.
class FakePlayer {
  FakePlayer(this.catalog);

  final FakeCatalog catalog;

  /// Called after every change.
  void Function()? onChange;

  /// Finished plays, newest first, as Spotify's recently played list.
  final List<Json> history = <Json>[];

  /// Where the user stopped in each episode.
  final Map<String, Duration> stoppedAt = <String, Duration>{};

  /// How long a song has to play before Spotify counts it as played.
  static const Duration countsAsPlayed = Duration(seconds: 30);

  /// How long a song can play before Previous starts it over.
  static const Duration restartsAfter = Duration(seconds: 3);

  List<String> _queue = const <String>[];
  int _index = 0;
  String? contextUri;
  bool shuffle = false;
  bool paused = true;
  double podcastSpeed = 1;

  /// Whether an episode starts where the user stopped, without being asked.
  bool resumesEpisodes = false;

  Duration _position = Duration.zero;
  final Stopwatch _moving = Stopwatch();
  Timer? _end;
  bool _disposed = false;

  /// What the queue holds from the current song on.
  List<String> get upcoming => _queue.skip(_index).toList();

  /// The song before the current one in the queue, if any.
  String? get previousUri => _index > 0 ? _queue[_index - 1] : null;

  Json? get current => _queue.isEmpty ? null : catalog.tracks[_queue[_index]];

  String? get currentName => current?['name'] as String?;

  Duration get duration =>
      Duration(milliseconds: current?['duration_ms'] as int? ?? 0);

  bool get isEpisode => current?['type'] == 'episode';

  double get _speed => isEpisode ? podcastSpeed : 1;

  Duration get position {
    final Duration now = _position + _moving.elapsed * _speed;
    return now > duration ? duration : now;
  }

  // How many of the songs after the current one the user added.
  int _added = 0;

  /// Plays [uri] after the songs added before it, ahead of the others.
  void add(String uri) => _queue.insert(_index + 1 + _added++, uri);

  /// Plays [queue] from [index], and after its first song those that were
  /// added and haven't played.
  void start(
    List<String> queue, {
    int index = 0,
    String? context,
    Duration? at,
    bool startsAnywhere = false,
  }) {
    _leave();
    final List<String> added = _queue.skip(_index + 1).take(_added).toList();
    contextUri = context;
    _queue = List<String>.of(queue);
    _index = index;
    _added = added.length;
    if (shuffle) {
      // The same order every time, so a test can tell what comes next.
      final Random random = Random(3);
      final String? first = startsAnywhere ? null : _queue.removeAt(index);
      _queue.shuffle(random);
      if (first != null) {
        _queue.insert(0, first);
      }
      _index = 0;
    }
    _queue.insertAll(_index + 1, added);
    paused = false;
    _moveTo(at ?? _startOf(current));
  }

  Duration _startOf(Json? track) => resumesEpisodes && track != null
      ? stoppedAt[FakeCatalog.uriOf(track)] ?? Duration.zero
      : Duration.zero;

  void pause() {
    _position = position;
    paused = true;
    _update();
  }

  void resume() {
    if (_queue.isNotEmpty) {
      _position = position;
      paused = false;
      _update();
    }
  }

  void next() {
    if (_queue.isEmpty) {
      return;
    }
    _leave();
    if (_index + 1 < _queue.length) {
      _index++;
      _added = max(0, _added - 1);
    } else {
      // The end of the list: back to its start, paused.
      _index = 0;
      paused = true;
    }
    _moveTo(_startOf(current));
  }

  /// Goes back a song. With [restarts], one that has played for a while
  /// starts over instead.
  void previous({bool restarts = true}) {
    if (_queue.isEmpty) {
      return;
    }
    if ((!restarts || position < restartsAfter) && _index > 0) {
      _leave();
      _index--;
    }
    _moveTo(Duration.zero);
  }

  void seek(Duration to) => _moveTo(to > duration ? duration : to);

  void setShuffle(bool on) {
    if (on == shuffle) {
      return;
    }
    shuffle = on;
    onChange?.call();
  }

  void setPodcastSpeed(double speed) {
    _position = position;
    podcastSpeed = speed;
    _update();
  }

  /// Lets the song end [left] from now, as if it had played until then.
  void skipToEnd({Duration left = const Duration(milliseconds: 1500)}) =>
      seek(duration - left);

  /// Stops for good: nothing plays or is reported from here on.
  void dispose() {
    _disposed = true;
    onChange = null;
    _end?.cancel();
    _moving.stop();
  }

  void _leave() {
    final Json? track = current;
    if (track == null) {
      return;
    }
    if (isEpisode) {
      stoppedAt[FakeCatalog.uriOf(track)] = position;
    } else if (position >= countsAsPlayed) {
      history.insert(0, <String, Object?>{
        'track': track,
        'played_at': DateTime.now().toUtc().toIso8601String(),
        'context': contextUri == null
            ? null
            : <String, Object?>{'uri': contextUri},
      });
    }
  }

  void _moveTo(Duration position) {
    _position = position;
    _update();
  }

  void _update() {
    _end?.cancel();
    _moving
      ..stop()
      ..reset();
    if (!paused && _queue.isNotEmpty && !_disposed) {
      _moving.start();
      _end = Timer((duration - _position) * (1 / _speed), next);
    }
    onChange?.call();
  }
}
