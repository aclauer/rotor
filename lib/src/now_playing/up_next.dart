import 'dart:async';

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
class UpNextSource extends ChangeNotifier implements ListSource {
  UpNextSource({
    required this.queue,
    required this.playback,
    required this.onChosen,
    this.onError,
  }) : _player = playback.state.value.player {
    playback.state.addListener(_stateChanged);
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
  int _removed = 0;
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
    _error = null;
    final SpotifyTrack? next = _entries.firstOrNull;
    if (next != null && isPlaying(player, next.uri, next.name)) {
      _entries = _entries.sublist(1);
      _removed++;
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

  void _replace([List<SpotifyTrack?> entries = const <SpotifyTrack?>[]]) {
    _entries = entries;
    _order++;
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
    if (counts) {
      // The same list, further along, keeps the highlight where it is.
      if (_continues(answer.entries)) {
        _entries = answer.entries;
      } else {
        _replace(answer.entries);
      }
      _isLoading = false;
      _update();
    } else if (!isLastTry) {
      _timer = Timer(retryDelays[attempt], () => unawaited(_ask(attempt + 1)));
    } else {
      _replace();
      _fail(const UpNextOutOfDate());
    }
  }

  /// Whether the rows shown are the start of [entries].
  bool _continues(List<SpotifyTrack?> entries) {
    if (_entries.isEmpty || entries.length < _entries.length) {
      return false;
    }
    for (int i = 0; i < _entries.length; i++) {
      if (_entries[i]?.uri != entries[i]?.uri) {
        return false;
      }
    }
    return true;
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
      removedFromTop: _removed,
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
    playback.state.removeListener(_stateChanged);
    super.dispose();
  }
}

/// Spotify's queue is still about another song than the one playing.
class UpNextOutOfDate implements Exception {
  const UpNextOutOfDate();
}
