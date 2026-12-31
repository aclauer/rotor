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
import 'package:rotor/src/playback/skip_ahead.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_queue.dart';

/// What plays after the current song, for the Up Next page of Now Playing.
///
/// Spotify's queue is read once when the page opens, and once after each new
/// song, when it has played for [settleDelay], so skipping through songs
/// doesn't read it for each. It's never polled.
///
/// The Web API can be behind the player. An answer counts only if the song
/// it says plays is the one [playback] reports; otherwise it's asked for
/// again after each of [retryDelays], and then [outOfDateMessage] shows
/// rather than a wrong list. When the new song is the first row, that row
/// goes at once, and the others stay while the answer is on its way.
///
/// A song added through Rotor ([added]) reads it again too, up to as many
/// times, until the song is there.
class UpNextSource extends ChangeNotifier implements ListSource {
  UpNextSource({
    required this.queue,
    required this.playback,
    required this.onChosen,
    Stream<String>? added,
    this.onError,
  }) : _player = playback.state.value.player {
    playback.state.addListener(_stateChanged);
    _added = added?.listen(_songAdded);
    _value = _rows();
  }

  final SpotifyQueue queue;
  final Playback playback;

  /// Called when the center button is pressed on the row of entry `index`
  /// of `entries`, with the source, which waits until [resume] once it's
  /// told to [showStarting].
  final void Function(
    UpNextSource source,
    List<SpotifyTrack?> entries,
    int index,
  )
  onChosen;

  /// Hears about each failed request.
  final void Function(Object error)? onError;

  /// How long a new song plays before the queue is read again.
  static const Duration settleDelay = Duration(milliseconds: 700);

  /// The waits before asking again after an answer about another song.
  static const List<Duration> retryDelays = <Duration>[
    Duration(seconds: 1),
    Duration(seconds: 2),
  ];

  static const String emptyMessage = 'Nothing up next';
  static const String outOfDateMessage =
      "Spotify's list doesn't match this song yet.";

  /// The detail of the row chosen until it plays.
  static const String startingDetail = 'Starting…';

  PlayerState? _player;
  List<SpotifyTrack?> _entries = const <SpotifyTrack?>[];

  // An ID per entry, which it keeps as the others change.
  List<int> _ids = const <int>[];
  int _nextId = 0;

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

  bool _isDisposed = false;
  int? _startingIndex;
  int _order = 0;
  late ListRows _value;

  @override
  ListRows get value => _value;

  @override
  void request(int count) {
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

  /// Shows that entry [index] is about to play, and leaves the rows alone
  /// until [resume].
  void showStarting(int index) {
    _startingIndex = index;
    _cancel();
    _update();
  }

  /// Reads the queue again, after [showStarting]. Does nothing once the
  /// list has closed.
  void resume() {
    if (_isDisposed) {
      return;
    }
    _startingIndex = null;
    _player = playback.state.value.player;
    _replace();
    _isLoading = true;
    _error = null;
    _update();
    _read();
  }

  void _stateChanged() {
    final PlayerState? old = _player;
    final PlayerState? player = playback.state.value.player;
    if (_startingIndex != null || player == old) {
      return;
    }
    _player = player;
    if (old != null && player != null && !_isNewSong(old, player)) {
      return;
    }
    if (!_asked) {
      return;
    }
    _cancel();
    _awaited.clear();
    _error = null;
    final SpotifyTrack? next = _entries.firstOrNull;
    if (next != null && isPlaying(player, next.uri, next.name)) {
      _entries = _entries.sublist(1);
      _ids = _ids.sublist(1);
    } else {
      _replace();
    }
    _isLoading = _entries.isEmpty;
    _update();
    _timer = Timer(settleDelay, _read);
  }

  /// Whether [player] is another song than [old], or the same one played
  /// again from the start.
  static bool _isNewSong(PlayerState old, PlayerState player) {
    if (old.trackUri != player.trackUri) {
      return true;
    }
    const Duration start = Duration(seconds: 3);
    final Duration before = TrackProgress.positionAt(
      old,
      player.reportedAt ?? clock.now(),
    );
    return player.position < start && before > player.position + start;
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
    if (_asked && _startingIndex == null) {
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
      (:final String uri, :final String name) => isPlaying(_player, uri, name),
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
          if (_entries[i] case final SpotifyTrack track) _row(track, i),
      ]),
      isLoading: _isLoading,
      error: error,
      errorMessage: switch (error) {
        null => null,
        UpNextOutOfDate() => outOfDateMessage,
        _ => libraryErrorMessage(error),
      },
      emptyMessage: emptyMessage,
      order: _order,
      ids: <Object>[
        for (int i = 0; i < _entries.length; i++)
          if (_entries[i] != null) _ids[i],
      ],
    );
  }

  ListItem _row(SpotifyTrack track, int index) {
    final String artists = track.artistNames;
    return ListItem(
      title: track.name,
      detail: index == _startingIndex
          ? startingDetail
          : artists.isEmpty
          ? null
          : artists,
      art: SpotifyArt(track.images),
      explicit: track.explicit && !track.isEpisode,
      onSelect: (_) {
        if (_startingIndex == null) {
          onChosen(this, _entries, index);
        }
      },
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
