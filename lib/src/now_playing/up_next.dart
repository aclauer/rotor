import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/track_progress.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_queue.dart';

/// What plays after the current song, for the Up Next panel of Now Playing.
///
/// Spotify's queue is read once when the panel opens, and once after each new
/// song, when it has played for [settleDelay], so skipping through songs
/// doesn't read it for each. It's never polled.
///
/// The Web API can be behind the player. An answer counts only if the song
/// it says plays is the one [playback] reports; otherwise it's asked for
/// again after each of [retryDelays], and then [outOfDateMessage] shows
/// rather than a wrong list. When the new song is the first row, that row
/// goes at once, and the others stay while the answer is on its way.
///
/// A song added through Rotor (`added`) reads it again too, up to as many
/// times, until the song is there. So does one added just before the panel
/// opened (`recentlyAdded`).
class UpNextSource extends ChangeNotifier implements ListSource {
  UpNextSource({
    required this.queue,
    required this.playback,
    Stream<String>? added,
    Set<String> recentlyAdded = const <String>{},
    this.onError,
  }) : _player = playback.state.value.player {
    playback.state.addListener(_stateChanged);
    _added = added?.listen(_songAdded);
    _awaited.addAll(recentlyAdded);
    _value = _rows();
  }

  final SpotifyQueue queue;
  final Playback playback;

  /// Hears about each failed request.
  final void Function(Object error)? onError;

  /// How long a new song plays before the queue is read again.
  static const Duration settleDelay = Duration(milliseconds: 700);

  /// The waits before asking again after an answer about another song.
  static const List<Duration> retryDelays = <Duration>[
    Duration(seconds: 1),
    Duration(seconds: 2),
  ];

  /// The detail of the row [starting] until it plays.
  static const String startingDetail = 'Starting…';

  static const String emptyMessage = 'Nothing up next';
  static const String outOfDateMessage =
      "Spotify's list doesn't match this song yet.";

  PlayerState? _player;
  List<SpotifyTrack?> _entries = const <SpotifyTrack?>[];

  // An ID per entry, which it keeps as the others change.
  List<int> _ids = const <int>[];
  int _nextId = 0;

  /// The ID of the entry that plays now, or null when what plays wasn't in
  /// the list.
  int? get current => _current;
  int? _current;

  /// How many times another song started while the list was open.
  int get songs => _songs;
  int _songs = 0;

  /// The ID of the entry about to play, or null. Meanwhile its row says so,
  /// and the queue isn't read: the rows stay until it plays.
  int? get starting => _starting;
  int? _starting;
  set starting(int? id) {
    if (id == _starting || _isDisposed) {
      return;
    }
    final bool ended = id == null;
    _starting = id;
    _startingSong = _startingAt < 0 ? null : _entries[_startingAt];
    _cancel();
    _update();
    if (ended) {
      _timer = Timer(settleDelay, _read);
    }
  }

  int get _startingAt => _ids.indexWhere((int id) => id == _starting);

  /// The song [starting], or null when it wasn't in the list.
  SpotifyTrack? get startingSong => _startingSong;
  SpotifyTrack? _startingSong;

  /// What comes after [startingSong].
  List<SpotifyTrack?> get afterStarting => _entries.sublist(_startingAt + 1);

  /// Whether the song [starting] is the very next one.
  bool get isStartingNext => _startingAt == 0;

  bool _isDisposed = false;

  StreamSubscription<String>? _added;

  // The songs added that no answer had yet.
  final Set<String> _awaited = <String>{};
  Object? _error;
  bool _asked = false;
  bool _isLoading = true;

  // Counts requests, so the answer to an old one is ignored.
  int _request = 0;
  Timer? _timer;
  DateTime? _retryFrom;

  /// Changes when the rows become those of another list.
  int get order => _order;
  int _order = 0;

  /// An ID per row, which it keeps as the others come and go, so the
  /// highlight can stay on its song.
  List<int> get rowIds => <int>[
    for (int i = 0; i < _entries.length; i++)
      if (_entries[i] != null) _ids[i],
  ];

  /// Whether the list can be seen. While it can't, the queue isn't read:
  /// that waits until it can.
  bool get isInFront => _isInFront;
  bool _isInFront = true;
  bool _isWaiting = false;
  set isInFront(bool value) {
    _isInFront = value;
    if (value && _isWaiting) {
      _read();
    }
  }

  late ListRows _value;

  @override
  ListRows get value => _value;

  @override
  void request(int count) {
    if (_starting != null) {
      return;
    }
    if (!_asked) {
      _asked = true;
      _read();
    } else if (_error != null) {
      if (_retryFrom?.isAfter(clock.now()) ?? false) {
        // Too soon: the same rows as a new value let a later turn try again.
        _update();
      } else {
        _error = null;
        _isLoading = true;
        _update();
        _read();
      }
    }
  }

  void _stateChanged() {
    final PlayerState? old = _player;
    final PlayerState? player = playback.state.value.player;
    if (player == old) {
      return;
    }
    _player = player;
    if (!_asked) {
      return;
    }
    if (old != null && player != null && old.trackUri == player.trackUri) {
      if (_starting != null) {
        // The same song was chosen, and only that starts it over now, unless
        // it had barely begun.
        final SpotifyTrack? song = startingSong;
        if (song != null &&
            _isPlaying(player, song.uri, song.name) &&
            _startsOver(old, player, margin: const Duration(seconds: 1))) {
          _songs++;
          _drop(_startingAt + 1);
          _update();
        }
      } else if (_mayRepeat(old, player)) {
        // The rows stay until the answer tells.
        _cancel();
        _timer = Timer(settleDelay, _read);
      }
      return;
    }
    _cancel();
    _awaited.clear();
    _error = null;
    _songs++;
    if (_starting != null) {
      // Other songs show at most for a moment, and the list stays until the
      // chosen one plays.
      final SpotifyTrack? song = startingSong;
      if (song == null || !_isPlaying(player, song.uri, song.name)) {
        _current = null;
      } else if (_startingAt < 0) {
        _current = _starting;
      } else {
        _drop(_startingAt + 1);
      }
      _update();
      return;
    }
    final int index = _entries.indexWhere(
      (SpotifyTrack? track) =>
          track != null && _isPlaying(player, track.uri, track.name),
    );
    if (index >= 0) {
      _drop(index + 1);
    } else if (_entries.isNotEmpty && _entries.first == null) {
      // An entry that can't be recognized may well be this one.
      _drop(1);
    } else {
      _current = null;
      _replace();
    }
    _isLoading = _entries.isEmpty;
    _update();
    _timer = Timer(settleDelay, _read);
  }

  /// Whether [player] may be the first row's song, played after itself: the
  /// song starts over, and is also the one that follows it. Without that, a
  /// song that starts over is still the same one, such as after ⏮.
  bool _mayRepeat(PlayerState old, PlayerState player) {
    final SpotifyTrack? next = _entries.firstOrNull;
    return next != null &&
        _isPlaying(player, next.uri, next.name) &&
        _startsOver(old, player);
  }

  /// Whether the song is further back than it would be had it played on, by
  /// more than [margin].
  static bool _startsOver(
    PlayerState old,
    PlayerState player, {
    Duration margin = Duration.zero,
  }) =>
      player.position + margin <
      TrackProgress.positionAt(old, player.reportedAt ?? clock.now());

  /// Whether [player] plays the song or episode [uri], called [name].
  /// Spotify can play a song under another URI than the one listed, so the
  /// same name counts too.
  static bool _isPlaying(PlayerState? player, String uri, String name) =>
      player != null &&
      player.hasTrack &&
      (player.trackUri == uri || (name.isNotEmpty && player.trackName == name));

  /// Takes the first [count] entries off, of which the last plays now.
  void _drop(int count) {
    _current = _ids[count - 1];
    _entries = _entries.sublist(count);
    _ids = _ids.sublist(count);
  }

  void _cancel() {
    _request++;
    _timer?.cancel();
  }

  /// Shows [entries]. Those already shown keep their IDs; when there are
  /// none, it's another list, and the highlight starts over.
  void _replace([List<SpotifyTrack?> entries = const <SpotifyTrack?>[]]) {
    final List<int?> kept = _keptIds(entries);
    if (kept.every((int? id) => id == null)) {
      _order++;
    }
    _entries = entries;
    _ids = <int>[for (final int? id in kept) id ?? _nextId++];
  }

  /// The ID of each of [entries] that is already shown, in the longest run
  /// of them that is in the same order as before, else null.
  List<int?> _keptIds(List<SpotifyTrack?> entries) {
    bool same(int before, int now) =>
        _entries[before]?.uri == entries[now]?.uri;
    // The most entries that can be kept from each pair of places on.
    final List<List<int>> most = List<List<int>>.generate(
      _entries.length + 1,
      (_) => List<int>.filled(entries.length + 1, 0),
    );
    for (int before = _entries.length - 1; before >= 0; before--) {
      for (int now = entries.length - 1; now >= 0; now--) {
        most[before][now] = same(before, now)
            ? most[before + 1][now + 1] + 1
            : math.max(most[before + 1][now], most[before][now + 1]);
      }
    }
    final List<int?> kept = List<int?>.filled(entries.length, null);
    int before = 0;
    int now = 0;
    while (before < _entries.length && now < entries.length) {
      if (same(before, now)) {
        kept[now++] = _ids[before++];
      } else if (most[before + 1][now] >= most[before][now + 1]) {
        before++;
      } else {
        now++;
      }
    }
    return kept;
  }

  void _songAdded(String uri) {
    _awaited.add(uri);
    if (_asked && _starting == null) {
      _cancel();
      _timer = Timer(settleDelay, _read);
    }
  }

  /// Whether [entries] has a song in [_awaited] no more often than the rows
  /// shown.
  bool _lacksAwaited(List<SpotifyTrack?> entries) {
    int count(List<SpotifyTrack?> entries, String uri) =>
        entries.where((SpotifyTrack? track) => track?.uri == uri).length;
    return _awaited.any(
      (String uri) => count(entries, uri) <= count(_entries, uri),
    );
  }

  void _read() => unawaited(_ask(0));

  Future<void> _ask(int attempt) async {
    _cancel();
    _isWaiting = !_isInFront;
    if (_isWaiting) {
      return;
    }
    final int request = _request;
    final SpotifyUpNext answer;
    try {
      answer = await queue.upNext();
    } on Object catch (error) {
      if (request == _request) {
        onError?.call(error);
        _fail(error);
      }
      return;
    }
    if (request != _request) {
      return;
    }
    final bool isLastTry = attempt == retryDelays.length;
    final bool counts = switch (answer.current) {
      (:final String uri, :final String name) => _isPlaying(_player, uri, name),
      // Nothing is loaded on any device, unless Spotify is only late.
      null => isLastTry && answer.entries.isEmpty,
    };
    if (counts && !isLastTry && _lacksAwaited(answer.entries)) {
      // Not there yet: what shows stays.
      _timer = Timer(retryDelays[attempt], () => unawaited(_ask(attempt + 1)));
    } else if (counts) {
      _awaited.clear();
      _replace(answer.entries);
      _isLoading = false;
      _error = null;
      _update();
    } else if (!isLastTry) {
      _timer = Timer(retryDelays[attempt], () => unawaited(_ask(attempt + 1)));
    } else {
      _replace();
      _fail(const UpNextOutOfDate());
    }
  }

  void _fail(Object error) {
    _error = error;
    _isLoading = false;
    _retryFrom = clock.now().add(
      switch (error) {
            SpotifyRateLimited(:final Duration? retryAfter) ||
            SpotifyQuotaExceeded(:final Duration? retryAfter) => retryAfter,
            _ => null,
          } ??
          CachedList.defaultRetryGap,
    );
    _update();
  }

  void _update() {
    _value = _rows();
    notifyListeners();
  }

  ListRows _rows() {
    final Object? error = _error;
    return ListRows(
      items: List<ListItem>.unmodifiable(<ListItem>[
        for (int i = 0; i < _entries.length; i++)
          if (_entries[i] case final SpotifyTrack track) _row(track, _ids[i]),
      ]),
      isLoading: _isLoading,
      error: error,
      errorMessage: switch (error) {
        null => null,
        UpNextOutOfDate() => outOfDateMessage,
        _ => libraryErrorMessage(error),
      },
      // Once its last song starts, there's nothing to say yet.
      emptyMessage: _starting == null ? emptyMessage : null,
      order: _order,
    );
  }

  ListItem _row(SpotifyTrack track, int id) {
    final String artists = track.artistNames;
    return ListItem(
      title: track.name,
      detail: id == _starting
          ? startingDetail
          : artists.isEmpty
          ? null
          : artists,
      speaksDetail: id == _starting,
      art: SpotifyArt(track.images),
      explicit: track.explicit && !track.isEpisode,
      onHold: SpotifyMenus.libraryOptions(track),
    );
  }

  @override
  void dispose() {
    _isDisposed = true;
    _cancel();
    unawaited(_added?.cancel());
    playback.state.removeListener(_stateChanged);
    super.dispose();
  }
}

/// Spotify's queue is still about another song than the one playing.
class UpNextOutOfDate implements Exception {
  const UpNextOutOfDate();
}
