import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:rotor/src/now_playing/up_next.dart';
import 'package:rotor/src/playback/counted_playback.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// How a song of the Up Next list is played: see [upNextPlan].
class UpNextPlan {
  const UpNextPlan({required this.queued, required this.ways});

  /// How many entries at the top of the list the user queued, as far as
  /// Rotor can tell.
  final int queued;

  /// The ways to start the song and then what is shown after it, the best one
  /// first. Never empty.
  final List<PlayRequest> ways;
}

/// Plays a song of the Up Next list, so that what follows it still does.
///
/// Spotify has no command to jump ahead in what it plays next:
///
/// - **A song below the ones the user queued** starts anew, with what is shown
///   after it ([UpNextPlan.ways]): no other song is heard on the way, however
///   slowly songs start. Spotify keeps the queued ones, and plays them right
///   after it.
/// - **A song the user queued** is skipped to, since only that takes it and
///   those before it off Spotify's queue. Each skip goes out as soon as the
///   one before is answered, not once its song sounds, so hardly any of the
///   songs passed is heard.
/// - **The very next song** is one skip in any case, which changes nothing
///   else.
///
/// **It checks what plays.** Another song may show for a moment. If one still
/// plays once the command is answered and the song has had its time to start,
/// it skips on when that one is on the way, and otherwise starts the song
/// once more, another way. If that fails as well, it tells
/// ([SongNotStarted]), rather than leaving another song playing in silence.
///
/// Before each command it checks that it's still wanted: it stops for good
/// after [stop], once [mayGoOn] answers false, and after any other command
/// from the user.
class UpNextJump {
  UpNextJump({
    required this.playback,
    required this.source,
    required this.mayGoOn,
    required this.plan,
  }) : _commands = playback.commands,
       _playCommands = playback.playCommands;

  final CountedPlayback playback;
  final UpNextSource source;

  /// Whether the user is still where they chose the song.
  final bool Function() mayGoOn;

  /// How to play the entry at the index of a list.
  final UpNextPlan Function(List<SpotifyTrack?> entries, int index) plan;

  /// How long a command may take.
  static const Duration commandTimeout = Duration(seconds: 30);

  /// How long a song may take to show after that.
  static const Duration startTimeout = Duration(seconds: 6);

  /// How long of that no other song counts as wrong. In Rotor's own player, a
  /// song takes about 2 s to start on a good connection.
  static const Duration startsWithin = Duration(milliseconds: 2500);

  /// How long another song than the one chosen may play after that.
  static const Duration wrongAfter = Duration(milliseconds: 1500);

  /// How long the song has to stay.
  static const Duration settle = Duration(milliseconds: 700);

  /// How long a song plays before the same song is started again, so that one
  /// can be told from it: only its position says that it started over.
  static const Duration repeatDelay = Duration(milliseconds: 1500);

  bool _isStopped = false;
  final int _commands;
  final int _playCommands;
  bool _hasFailed = false;

  // The entry of the list that plays, as far as it's known, and the one the
  // skips sent so far lead to. -1 is the song before the list.
  int _at = -1;
  int _sentTo = -1;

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
    final StreamSubscription<PlaybackError> errors = playback.errors.listen(
      (_) => _hasFailed = true,
    );
    try {
      int? id;
      int tries = 0;
      bool maySkip = true;
      UpNextPlan plan = const UpNextPlan(queued: 0, ways: <PlayRequest>[]);
      while (true) {
        // -1 once it has started, for when it doesn't stay.
        final int target = source.startingAt;
        if (_hasFailed || !isWanted || source.starting == null) {
          return false;
        }
        if (source.starting != id) {
          // The first, or another one chosen on the way.
          if (target < 0) {
            return false;
          }
          id = source.starting;
          tries = 0;
          maySkip = true;
          plan = this.plan(source.entries, target);
        }
        if (source.startingSong?.uri == playback.state.value.player?.trackUri) {
          await Future<void>.delayed(repeatDelay);
          if (!isWanted) {
            return false;
          }
        }
        if (maySkip &&
            target > _sentTo &&
            (target == 0 || target < plan.queued)) {
          final int before = _at;
          source.keep(0, 0);
          playback.forgetPlan();
          if (await _plays(id!, _skipTo(id, target))) {
            return true;
          }
          if (source.starting != id) {
            continue;
          }
          _at = source.placePlaying(after: _at, upTo: _sentTo) ?? _at;
          _sentTo = _at;
          if (_at > before) {
            // Not all of them counted: the rest follows.
            continue;
          }
          maySkip = false;
        } else {
          final int way = math.min(tries, plan.ways.length - 1);
          source.keep(math.min(_sentTo + 1, plan.queued), plan.queued);
          if (await _plays(id!, playback.playOn(plan.ways[way]))) {
            return true;
          }
        }
        tries++;
        if (source.starting == id && tries == 2) {
          if (!_hasFailed && isWanted) {
            playback.report(const SongNotStarted());
          }
          return false;
        }
      }
    } finally {
      // Music paused before plays once the song is there, and what the user
      // decided meanwhile is left alone.
      if (_isPaused &&
          playback.playCommands == _playCommands &&
          !_hasFailed &&
          _hasArrived &&
          isWanted &&
          !_isInBackground) {
        await playback.inner.togglePlayPause();
      }
      unawaited(errors.cancel());
    }
  }

  /// Skips to the entry at [target], one command after the other.
  Future<void> _skipTo(int id, int target) async {
    while (_sentTo < target &&
        isWanted &&
        !_hasFailed &&
        source.starting == id) {
      _sentTo++;
      await playback.inner.skipNext();
    }
  }

  /// Waits for the song [id] to play and stay after [command], and returns
  /// whether it does. Ends early when another was chosen or this isn't wanted
  /// any more.
  Future<bool> _plays(int id, Future<void> command) async {
    final int songs = source.songs;
    bool isOver() =>
        _hasArrived || _hasFailed || !isWanted || source.starting != id;
    // A player may try for a while by itself, and what shows meanwhile may be
    // from before.
    await Future.any(<Future<void>>[command, _until(isOver, commandTimeout)]);
    await _until(isOver, startsWithin);
    await _until(
      () => isOver() || source.songs != songs,
      startTimeout - startsWithin,
    );
    if (source.songs != songs) {
      await _until(isOver, wrongAfter);
    }
    if (!_hasArrived) {
      return false;
    }
    // The list goes on from this song now.
    _at = -1;
    _sentTo = -1;
    await Future<void>.delayed(settle);
    return _hasArrived;
  }

  /// From there, playing could open the Spotify app.
  static bool get _isInBackground =>
      switch (WidgetsBinding.instance.lifecycleState) {
        AppLifecycleState.hidden ||
        AppLifecycleState.paused ||
        AppLifecycleState.detached => true,
        _ => false,
      };

  /// Waits until [condition] holds, or for [timeout]. It's checked whenever
  /// the list or the player changes, and once a second, as the user may have
  /// left without either.
  Future<void> _until(bool Function() condition, Duration timeout) async {
    if (condition()) {
      return;
    }
    final Completer<void> done = Completer<void>();
    void check() {
      if (condition() && !done.isCompleted) {
        done.complete();
      }
    }

    source.addListener(check);
    playback.state.addListener(check);
    final Timer timer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => check(),
    );
    await done.future.timeout(timeout, onTimeout: () {});
    timer.cancel();
    source.removeListener(check);
    playback.state.removeListener(check);
  }
}

/// How to play the entry at [index] of the Up Next list [entries], and then
/// what is shown after it.
///
/// **Which entries the user queued** ([UpNextPlan.queued]), Spotify doesn't
/// say. They always come first, and are told from the rest by where the
/// playlist or album that plays, or the list that was last chosen, goes on.
/// Without either, such as when Spotify shuffles, an entry at the top counts
/// if Rotor added it ([added]) or if it isn't in the playlist or album.
/// Others count as part of that: one starts at once, and Spotify plays it once
/// more when it comes to it in its queue.
///
/// **The ways**, best first:
///
/// 1. From the playlist, album or collection that plays ([contextUri]), so all
///    of it follows. Only if it goes on from the song as shown: [songs] is
///    what Rotor has loaded of it, in order. For a song that isn't among them
///    although there may be more ([hasAllSongs]), it's enough that Spotify
///    says it plays in order ([isShuffling]). The song is named by its URI,
///    never by its place alone, since a list may have changed.
/// 2. From the list of songs that was last chosen ([listed], as URIs), if that
///    goes on as shown.
/// 3. As a list of its own, with the songs shown, and after them what is left
///    of [songs]: in order, or when it plays shuffled, mixed by [random]. The
///    songs the user queued aren't in it, as Spotify plays those anyway.
UpNextPlan upNextPlan({
  required List<SpotifyTrack?> entries,
  required int index,
  required String? contextUri,
  required String? currentUri,
  required List<SpotifyTrack> songs,
  required bool hasAllSongs,
  required bool? isShuffling,
  required List<String> listed,
  List<String> added = const <String>[],
  String? alternativeContextUri,
  math.Random? random,
}) {
  final SpotifyTrack song = entries[index]!;
  final bool isInOrder = isShuffling == false;
  bool isListed(String uri, SpotifyTrack track) => uri == track.uri;
  final int queued =
      (isShuffling ?? false
          ? null
          : _startOf<SpotifyTrack>(
              songs,
              entries,
              _isSame,
              (SpotifyTrack song) => song.uri == currentUri,
              isInOrder: isInOrder,
            )) ??
      _startOf<String>(
        listed,
        entries,
        isListed,
        (String uri) => uri == currentUri,
        isInOrder: false,
      ) ??
      _queuedAtTop(
        entries,
        added,
        hasAllSongs ? songs : const <SpotifyTrack>[],
      );
  // After one of them, Spotify still has the others.
  final List<SpotifyTrack?> after = entries.sublist(
    math.max(index + 1, queued),
  );
  final List<String> shown = <String>[
    song.uri,
    for (final SpotifyTrack? track in after)
      if (track != null && _goesWith(track, song)) track.uri,
  ];
  final int? at = isShuffling ?? false
      ? null
      : _placeOf<SpotifyTrack>(
          songs,
          song,
          after,
          _isSame,
          isInOrder: isInOrder,
        );
  final bool mayComeLater =
      isInOrder &&
      index >= queued &&
      !hasAllSongs &&
      contextUri != null &&
      !contextUri.contains(':collection') &&
      !songs.any((SpotifyTrack other) => _isSame(other, song));
  final int? listedAt = _placeOf<String>(
    listed,
    song,
    after,
    isListed,
    isInOrder: false,
  );
  final Set<String> inQueue = <String>{
    for (final SpotifyTrack? track in entries.take(queued)) ?track?.uri,
  };
  final List<SpotifyTrack> rest = <SpotifyTrack>[
    for (final SpotifyTrack other
        in at != null
            ? songs.sublist(at + 1)
            : isShuffling ?? true
            ? songs
            : _afterLast(songs, after))
      if (!inQueue.contains(other.uri) &&
          (at != null || other.uri != currentUri))
        other,
  ];
  if (at == null && (isShuffling ?? true)) {
    rest.shuffle(random);
  }
  final List<String> own = _withRest(shown, rest, song);
  return UpNextPlan(
    queued: queued,
    ways: <PlayRequest>[
      if (contextUri != null && (at != null || mayComeLater))
        PlayRequest.inContext(
          contextUri: contextUri,
          trackUri: at == null ? song.uri : songs[at].uri,
          // Without a place, no player can start another song than this one.
          isIndexCertain: false,
          trackName: song.name,
          alternativeContextUri: alternativeContextUri,
          queueUris: own,
        ),
      if (listedAt != null) PlayRequest.trackList(listed, index: listedAt),
      PlayRequest.trackList(own, index: 0),
    ],
  );
}

/// The most songs [upNextPlan] lists.
const int maxUpNextList = 100;

/// How many songs have to follow as shown to tell that a list plays in order,
/// without Spotify saying so.
const int _minFollowing = 3;

/// How many songs in between may be missing for a list to go on as shown,
/// without Spotify saying so: those it passes over. Any more could as well be
/// another order.
const int _maxMissing = 2;

/// Whether a list that starts with [first] can hold [track]: a song, or after
/// an episode, another one. Not a local file.
bool _goesWith(SpotifyTrack track, SpotifyTrack first) =>
    track.uri.startsWith('spotify:track:') ||
    (first.isEpisode && track.isEpisode);

/// Where in [entries] those of [list] begin, after the ones the user queued,
/// or null when they don't go on as the list does. Right after the song that
/// plays ([isCurrent]) is the surest place.
int? _startOf<T>(
  List<T> list,
  List<SpotifyTrack?> entries,
  bool Function(T entry, SpotifyTrack track) isSame,
  bool Function(T entry) isCurrent, {
  required bool isInOrder,
}) {
  int? first;
  for (final (int i, SpotifyTrack? entry) in entries.indexed) {
    final int? place = entry == null
        ? null
        : _placeOf<T>(
            list,
            entry,
            entries.sublist(i + 1),
            isSame,
            isInOrder: isInOrder,
          );
    if (place == null) {
      continue;
    }
    if (place > 0 && isCurrent(list[place - 1])) {
      return i;
    }
    // A few songs can be in order by chance.
    if (first == null && entries.length - i > _minFollowing) {
      // A song that is there twice has no certain place, but this tells it.
      int start = i;
      int before = place - 1;
      while (start > 0 && before >= 0) {
        final SpotifyTrack? track = entries[start - 1];
        if (track == null ||
            isCurrent(list[before]) ||
            !isSame(list[before], track)) {
          break;
        }
        start--;
        before--;
      }
      first = start;
    }
  }
  return first;
}

/// How many of the first [entries] the user must have queued: those Rotor
/// [added], and those that aren't in [songs], if one that is comes after.
int _queuedAtTop(
  List<SpotifyTrack?> entries,
  List<String> added,
  List<SpotifyTrack> songs,
) {
  bool isOneOf(SpotifyTrack? track) =>
      track != null && songs.any((SpotifyTrack other) => _isSame(other, track));
  final bool isTold = entries.any(isOneOf);
  final List<String> left = List<String>.of(added);
  int queued = 0;
  for (final SpotifyTrack? track in entries) {
    if (track == null ||
        !(left.remove(track.uri) || (isTold && !isOneOf(track)))) {
      break;
    }
    queued++;
  }
  return queued;
}

/// [shown], and after it those of [rest] that aren't in it.
List<String> _withRest(
  List<String> shown,
  List<SpotifyTrack> rest,
  SpotifyTrack first,
) {
  final Set<String> uris = shown.toSet();
  return <String>[
    ...shown,
    for (final SpotifyTrack track in rest)
      if (_goesWith(track, first) && uris.add(track.uri)) track.uri,
  ].take(maxUpNextList).toList();
}

/// What comes in [songs] after the last of [shown] that is there once.
List<SpotifyTrack> _afterLast(
  List<SpotifyTrack> songs,
  List<SpotifyTrack?> shown,
) {
  for (final SpotifyTrack? track in shown.reversed) {
    if (track == null) {
      continue;
    }
    bool isIt(SpotifyTrack other) => _isSame(other, track);
    final int at = songs.indexWhere(isIt);
    if (at >= 0 && songs.lastIndexWhere(isIt) == at) {
      return songs.sublist(at + 1);
    }
  }
  return const <SpotifyTrack>[];
}

/// Spotify can list a song under another URI than it plays it.
bool _isSame(SpotifyTrack a, SpotifyTrack b) =>
    a.uri == b.uri ||
    (a.name.isNotEmpty && a.name == b.name && a.artistNames == b.artistNames);

/// Where [song] is in [list], if the list goes on from there with [after], or
/// null. Songs Spotify passes over may be missing in [after]. A song that is
/// there twice has no certain place.
int? _placeOf<T>(
  List<T> list,
  SpotifyTrack song,
  List<SpotifyTrack?> after,
  bool Function(T entry, SpotifyTrack track) isSame, {
  required bool isInOrder,
}) {
  final int at = list.indexWhere((T entry) => isSame(entry, song));
  if (at < 0 || list.lastIndexWhere((T entry) => isSame(entry, song)) != at) {
    return null;
  }
  int next = at + 1;
  int found = 0;
  bool isCutShort = false;
  for (final SpotifyTrack? track in after) {
    if (track == null) {
      continue;
    }
    final int place = list.indexWhere((T entry) => isSame(entry, track), next);
    if (place < 0) {
      // More may follow than the list has so far.
      if (next >= list.length) {
        isCutShort = true;
        break;
      }
      return null;
    }
    if (!isInOrder && place - next > _maxMissing) {
      return null;
    }
    next = place + 1;
    found++;
  }
  final bool isAtEnd = next >= list.length && !isCutShort;
  return isInOrder || found >= _minFollowing || isAtEnd ? at : null;
}
