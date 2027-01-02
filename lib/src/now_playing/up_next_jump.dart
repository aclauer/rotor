import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:rotor/src/now_playing/up_next.dart';
import 'package:rotor/src/playback/counted_playback.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// Plays a song of the Up Next list, so that what follows it still does.
///
/// Spotify has no command to jump ahead in its queue, so the song starts
/// anew, with what is shown after it ([requests]): no other song is heard on
/// the way, however slowly songs start. Only the very next one is a skip,
/// which changes nothing else.
///
/// **It checks what plays.** Another song may show for a moment. If one plays
/// for [wrongAfter], or nothing new shows within [startTimeout], the song is
/// started once more, another way. If that fails as well, it tells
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
    required this.requests,
  }) : _commands = playback.commands,
       _playCommands = playback.playCommands;

  final CountedPlayback playback;
  final UpNextSource source;

  /// Whether the user is still where they chose the song.
  final bool Function() mayGoOn;

  /// The ways to play a song and then the ones shown after it, the best one
  /// first. Never empty.
  final List<PlayRequest> Function(SpotifyTrack song, List<SpotifyTrack?> after)
  requests;

  /// How long a command may take.
  static const Duration commandTimeout = Duration(seconds: 30);

  /// How long a song may take to show after that. In Rotor's own player, one
  /// takes about 2 s on a good connection.
  static const Duration startTimeout = Duration(seconds: 6);

  /// How long another song than the one chosen may play before it counts.
  static const Duration wrongAfter = Duration(milliseconds: 1500);

  /// How long the song has to stay.
  static const Duration settle = Duration(milliseconds: 700);

  /// How long a song plays before the same song is started again, so that one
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
    bool failed = false;
    final StreamSubscription<PlaybackError> errors = playback.errors.listen(
      (_) => failed = true,
    );
    try {
      int? id;
      int tries = 0;
      bool hasSkipped = false;
      List<PlayRequest> ways = const <PlayRequest>[];
      while (true) {
        final SpotifyTrack? song = source.startingSong;
        if (failed || !isWanted || song == null) {
          return false;
        }
        if (source.starting != id) {
          // The first, or another one chosen on the way.
          id = source.starting;
          tries = 0;
          hasSkipped = false;
          ways = requests(song, source.afterStarting);
        }
        if (song.uri == playback.state.value.player?.trackUri) {
          await Future<void>.delayed(repeatDelay);
          if (!isWanted) {
            return false;
          }
        }
        final int songs = source.songs;
        final Future<void> command;
        if (tries == 0 && source.isStartingNext) {
          hasSkipped = true;
          command = inner.skipNext();
        } else {
          final int way = hasSkipped ? tries - 1 : tries;
          command = playback.playOn(ways[math.min(way, ways.length - 1)]);
        }
        tries++;
        if (await _plays(id!, songs, command, () => failed)) {
          return true;
        }
        if (source.starting == id && tries == 2) {
          if (!failed && isWanted) {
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
          !failed &&
          _hasArrived &&
          isWanted &&
          !_isInBackground) {
        await inner.togglePlayPause();
      }
      unawaited(errors.cancel());
    }
  }

  /// Waits for the song [id] to play and stay after [command], and returns
  /// whether it does. Ends early when another was chosen or this isn't wanted
  /// any more. [songs] is [UpNextSource.songs] from before the command.
  Future<bool> _plays(
    int id,
    int songs,
    Future<void> command,
    bool Function() hasFailed,
  ) async {
    bool isSent = false;
    unawaited(command.whenComplete(() => isSent = true));
    bool isOver() => hasFailed() || !isWanted || source.starting != id;
    bool hasNews() => _hasArrived || source.songs != songs || isOver();
    // A player may try for a while by itself.
    await _until(() => hasNews() || isSent, commandTimeout);
    await _until(hasNews, startTimeout);
    if (!_hasArrived && !isOver() && source.songs != songs) {
      await _until(() => _hasArrived || isOver(), wrongAfter);
    }
    if (!_hasArrived) {
      return false;
    }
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

/// The ways to play [song] and then what is shown after it in Up Next
/// ([after]), the best one first.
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
///    of [songs]: in order, or when it plays shuffled, mixed by [random].
List<PlayRequest> upNextRequests({
  required SpotifyTrack song,
  required List<SpotifyTrack?> after,
  required String? contextUri,
  required String? currentUri,
  required List<SpotifyTrack> songs,
  required bool hasAllSongs,
  required bool? isShuffling,
  required List<String> listed,
  String? alternativeContextUri,
  math.Random? random,
}) {
  final List<String> shown = <String>[
    song.uri,
    for (final SpotifyTrack? track in after)
      if (track != null && _isSong(track)) track.uri,
  ];
  final int? at = isShuffling ?? false
      ? null
      : _placeOf<SpotifyTrack>(
          songs,
          song,
          after,
          _isSame,
          isInOrder: isShuffling == false,
        );
  final bool mayComeLater =
      isShuffling == false &&
      !hasAllSongs &&
      contextUri != null &&
      !contextUri.contains(':collection') &&
      !songs.any((SpotifyTrack other) => _isSame(other, song));
  final int? listedAt = _placeOf<String>(
    listed,
    song,
    after,
    (String uri, SpotifyTrack track) => uri == track.uri,
    isInOrder: false,
  );
  final List<SpotifyTrack> rest = at != null
      ? songs.sublist(at + 1)
      : isShuffling ?? true
      ? (<SpotifyTrack>[
          for (final SpotifyTrack other in songs)
            if (other.uri != currentUri) other,
        ]..shuffle(random))
      : _afterLast(songs, after);
  return <PlayRequest>[
    if (contextUri != null && (at != null || mayComeLater))
      PlayRequest.inContext(
        contextUri: contextUri,
        trackUri: at == null ? song.uri : songs[at].uri,
        index: at == null ? null : songs[at].position,
        isIndexCertain: false,
        trackName: song.name,
        alternativeContextUri: alternativeContextUri,
        queueUris: _withRest(shown, rest),
      ),
    if (listedAt != null) PlayRequest.trackList(listed, index: listedAt),
    PlayRequest.trackList(_withRest(shown, rest), index: 0),
  ];
}

/// The most songs [upNextRequests] lists.
const int maxUpNextList = 100;

/// How many songs have to follow as shown to tell that a list plays in order,
/// without Spotify saying so.
const int _minFollowing = 3;

/// Not an episode or a local file, which a list can't hold.
bool _isSong(SpotifyTrack track) => track.uri.startsWith('spotify:track:');

/// [shown], and after it those of [rest] that aren't in it.
List<String> _withRest(List<String> shown, List<SpotifyTrack> rest) {
  final Set<String> uris = shown.toSet();
  return <String>[
    ...shown,
    for (final SpotifyTrack track in rest)
      if (_isSong(track) && uris.add(track.uri)) track.uri,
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
    next = place + 1;
    found++;
  }
  final bool isAtEnd = next >= list.length && !isCutShort;
  return isInOrder || found >= _minFollowing || isAtEnd ? at : null;
}
