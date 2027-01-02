import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/similar/song_name.dart';

/// Plays music in the Spotify app and reports what it's playing.
///
/// The UI only uses this interface, never platform code. The real one is
/// `SpotifyPlayback`; tests use a fake.
///
/// The commands never throw. A failure is sent to [errors] with a message
/// for the user, and the command just ends.
abstract interface class Playback {
  /// The connection to Spotify and what it's playing now.
  ValueListenable<PlaybackState> get state;

  /// Every player state Spotify reports, such as a new track, a pause or a
  /// seek.
  Stream<PlayerState> get playerStates;

  /// Each failed command's error, as it happens.
  Stream<PlaybackError> get errors;

  /// Starts [request], connecting to Spotify first if needed.
  Future<void> play(PlayRequest request);

  /// Pauses, or resumes when paused or when nothing is known yet.
  Future<void> togglePlayPause();

  /// Skips to the next track.
  Future<void> skipNext();

  /// Goes to the previous track. Spotify restarts the current one instead
  /// once it has played for a few seconds.
  Future<void> skipPrevious();

  /// Moves playback in the current track to [position].
  Future<void> seek(Duration position);

  /// The cover image Spotify identifies as [imageRef] ([PlayerState.imageRef]),
  /// as encoded image bytes, or null when it can't be loaded now, such as
  /// while not connected. Never throws, and reports no errors.
  Future<Uint8List?> fetchImage(String imageRef);
}

/// Whether Rotor is connected to the Spotify app.
enum PlaybackConnection {
  /// Not connected. The next command connects.
  disconnected,

  /// Connecting, possibly through a switch to the Spotify app.
  connecting,

  /// Connected: commands go straight to Spotify.
  connected,
}

/// The connection to Spotify and its player.
@immutable
class PlaybackState {
  const PlaybackState({
    this.connection = PlaybackConnection.disconnected,
    this.player,
  });

  final PlaybackConnection connection;

  /// The last player state Spotify reported, or null before the first one.
  /// It stays after a disconnect, as what was last known.
  final PlayerState? player;

  PlaybackState copyWith({
    PlaybackConnection? connection,
    PlayerState? player,
  }) => PlaybackState(
    connection: connection ?? this.connection,
    player: player ?? this.player,
  );

  @override
  bool operator ==(Object other) =>
      other is PlaybackState &&
      other.connection == connection &&
      other.player == player;

  @override
  int get hashCode => Object.hash(connection, player);
}

/// What Spotify is playing at one moment.
@immutable
class PlayerState {
  const PlayerState({
    required this.trackUri,
    required this.trackName,
    required this.artistName,
    required this.albumName,
    required this.position,
    required this.duration,
    required this.isPaused,
    this.imageRef,
    this.isEpisode = false,
    this.contextUri,
    this.contextTitle,
    this.playbackSpeed = 1,
    this.canSeek = true,
    this.isShuffling,
    this.reportedAt,
  });

  /// Reads the map the Spotify bridge sends, or returns null if it's not
  /// one.
  static PlayerState? tryParse(Object? map) {
    if (map is! Map<Object?, Object?>) {
      return null;
    }
    final Object? uri = map['trackUri'];
    if (uri is! String) {
      return null;
    }
    String text(String key) => map[key] is String ? map[key]! as String : '';
    String? optional(String key) {
      final String value = text(key);
      return value.isEmpty ? null : value;
    }

    int number(String key) => map[key] is num ? (map[key]! as num).toInt() : 0;
    return PlayerState(
      trackUri: uri,
      trackName: text('trackName'),
      artistName: text('artistName'),
      albumName: text('albumName'),
      imageRef: optional('imageId'),
      position: Duration(milliseconds: number('positionMs')),
      duration: Duration(milliseconds: number('durationMs')),
      isPaused: map['isPaused'] == true,
      isEpisode: map['isEpisode'] == true,
      contextUri: optional('contextUri'),
      contextTitle: optional('contextTitle'),
      playbackSpeed: map['playbackSpeed'] is num
          ? (map['playbackSpeed']! as num).toDouble()
          : 1,
      canSeek: map['canSeek'] != false,
      isShuffling: switch (map['isShuffling']) {
        final bool on => on,
        _ => null,
      },
    );
  }

  /// This state as received at [time].
  PlayerState receivedAt(DateTime time) => PlayerState(
    trackUri: trackUri,
    trackName: trackName,
    artistName: artistName,
    albumName: albumName,
    imageRef: imageRef,
    position: position,
    duration: duration,
    isPaused: isPaused,
    isEpisode: isEpisode,
    contextUri: contextUri,
    contextTitle: contextTitle,
    playbackSpeed: playbackSpeed,
    canSeek: canSeek,
    isShuffling: isShuffling,
    reportedAt: time,
  );

  /// This state, paused at [position].
  PlayerState pausedAt(Duration position) => at(position, isPaused: true);

  /// This state at [position], playing or paused.
  PlayerState at(Duration position, {required bool isPaused}) => PlayerState(
    trackUri: trackUri,
    trackName: trackName,
    artistName: artistName,
    albumName: albumName,
    imageRef: imageRef,
    position: position,
    duration: duration,
    isPaused: isPaused,
    isEpisode: isEpisode,
    contextUri: contextUri,
    contextTitle: contextTitle,
    isShuffling: isShuffling,
    playbackSpeed: playbackSpeed,
    canSeek: canSeek,
    reportedAt: reportedAt,
  );

  /// The Spotify URI of the track or episode.
  final String trackUri;
  final String trackName;

  /// The artist, or for an episode, the show.
  final String artistName;
  final String albumName;

  /// Spotify's identifier for the cover image, to load it from the Spotify
  /// app. Null when Spotify gave none.
  final String? imageRef;

  /// How far into the track playback was when Spotify reported this state.
  final Duration position;
  final Duration duration;
  final bool isPaused;
  final bool isEpisode;

  /// What Spotify plays from, such as a playlist or album, if anything.
  final String? contextUri;
  final String? contextTitle;

  /// How fast playback moves, such as 1.5 for a podcast at 1.5x. Spotify
  /// may report 0 while paused.
  final double playbackSpeed;

  /// Whether Spotify allows seeking in this track.
  final bool canSeek;

  /// Whether shuffle is on, or null when that isn't known.
  final bool? isShuffling;

  /// When Rotor received this state, so the position can move on from
  /// [position] until the next one. Null for a state not received yet.
  final DateTime? reportedAt;

  /// Whether a track or episode is loaded. Spotify reports an empty URI
  /// when there is none.
  bool get hasTrack => trackUri.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      other is PlayerState &&
      other.trackUri == trackUri &&
      other.trackName == trackName &&
      other.artistName == artistName &&
      other.albumName == albumName &&
      other.imageRef == imageRef &&
      other.position == position &&
      other.duration == duration &&
      other.isPaused == isPaused &&
      other.isEpisode == isEpisode &&
      other.contextUri == contextUri &&
      other.contextTitle == contextTitle &&
      other.playbackSpeed == playbackSpeed &&
      other.canSeek == canSeek &&
      other.isShuffling == isShuffling &&
      other.reportedAt == reportedAt;

  @override
  int get hashCode => Object.hash(
    trackUri,
    trackName,
    artistName,
    albumName,
    imageRef,
    position,
    duration,
    isPaused,
    isEpisode,
    contextUri,
    contextTitle,
    playbackSpeed,
    canSeek,
    isShuffling,
    reportedAt,
  );
}

/// A [Playback] that can go on with other music by itself, when the user
/// asked for nothing.
abstract interface class GoesOn implements Playback {
  /// Plays [list] in place of what would play on, where the music plays now,
  /// and answers whether Spotify took it.
  ///
  /// Unlike [play], it isn't a selection: it connects to nothing, opens
  /// nothing, moves the music to no other device, and tries nothing else when
  /// it fails. A failure is no error for the user, and what plays goes on.
  ///
  /// It does nothing while a command waits or runs, and [isWanted] is asked
  /// before each request. A command given meanwhile runs after it.
  Future<bool> goOn(PlayTrackList list, {required bool Function() isWanted});
}

/// A [Playback] that plans to play something else after a song, which a
/// selection through [play] ends.
abstract interface class PlansAhead implements Playback {
  /// Ends it for a selection that doesn't go through [play].
  void forgetPlan();
}

/// What to play.
@immutable
sealed class PlayRequest {
  const PlayRequest();

  /// One track or episode on its own. Spotify goes on with what it picks
  /// next. For an episode, [resumeAt] is where the user left off, if they
  /// did: see [resumeAt]. See also [similarTo].
  const factory PlayRequest.track(
    String uri, {
    Duration? resumeAt,
    SongName? similarTo,
  }) = PlayTrack;

  /// A playlist, album or collection ([contextUri]) from the track at
  /// [index], its place in Spotify's list. Null when the place isn't known:
  /// a player that needs it plays the track on its own. With
  /// [isIndexCertain] false, only a player that checks what it started may
  /// go by [index]. If Spotify refuses the context,
  /// [alternativeContextUri] is tried, if given, and then the track plays
  /// without it. [trackName] helps recognize the track when Spotify plays it
  /// under another URI (a relinked track). [queueUris] lists the track
  /// among the ones around it, at [queueIndex], for a player that can't
  /// start the context by its URI, or not at all.
  const factory PlayRequest.inContext({
    required String contextUri,
    required String trackUri,
    int? index,
    bool isIndexCertain,
    String? trackName,
    String? alternativeContextUri,
    Duration? resumeAt,
    bool trackRepeats,
    List<String> queueUris,
    int queueIndex,
    SongName? similarTo,
  }) = PlayInContext;

  /// The tracks [uris], in order, from the one at [index], for a list
  /// Spotify has no URI for. A player that can't start a list of tracks
  /// plays the track at [index] on its own.
  const factory PlayRequest.trackList(
    List<String> uris, {
    required int index,
    Duration? resumeAt,
  }) = PlayTrackList;

  /// A whole playlist or album from the start.
  const factory PlayRequest.context(String uri) = PlayContext;

  /// A whole playlist or collection ([contextUri]) with shuffle on, so it
  /// starts at a random track. If Spotify refuses the context,
  /// [alternativeContextUri] is tried, if given, and then
  /// [fallbackTrackUri] plays, if given, with shuffle still on. A player
  /// that can't shuffle the context plays the random tracks of [queue]
  /// instead.
  const factory PlayRequest.shuffle(
    String contextUri, {
    String? alternativeContextUri,
    String? fallbackTrackUri,
    ShuffleQueue? queue,
  }) = PlayShuffled;

  /// What Spotify should start when Rotor has to switch to it to connect.
  String get startUri;

  /// Where in the episode Spotify should start: the user's resume point.
  /// If Spotify starts the episode before it, Rotor seeks there. Null
  /// starts where Spotify starts, as for a song or an episode played to
  /// the end.
  Duration? get resumeAt => null;

  /// The song to go on from with similar music, when what this plays after
  /// it is only a stand-in, or null to leave what follows as it is.
  SongName? get similarTo => null;
}

final class PlayTrack extends PlayRequest {
  const PlayTrack(this.uri, {this.resumeAt, this.similarTo});

  final String uri;

  @override
  final Duration? resumeAt;

  @override
  final SongName? similarTo;

  @override
  String get startUri => uri;

  @override
  bool operator ==(Object other) =>
      other is PlayTrack &&
      other.uri == uri &&
      other.resumeAt == resumeAt &&
      other.similarTo == similarTo;

  @override
  int get hashCode => Object.hash(uri, resumeAt, similarTo);

  @override
  String toString() => resumeAt == null
      ? 'PlayRequest.track($uri)'
      : 'PlayRequest.track($uri, resumeAt: $resumeAt)';
}

final class PlayInContext extends PlayRequest {
  const PlayInContext({
    required this.contextUri,
    required this.trackUri,
    this.index,
    this.isIndexCertain = true,
    this.trackName,
    this.alternativeContextUri,
    this.resumeAt,
    this.trackRepeats = false,
    this.queueUris = const <String>[],
    this.queueIndex = 0,
    this.similarTo,
  });

  final String contextUri;
  final String trackUri;

  /// The track's place in the context, or null when it isn't known.
  final int? index;

  /// Whether [index] comes from the context's own list, rather than from
  /// what the track says about itself.
  final bool isIndexCertain;

  final String? trackName;

  @override
  final Duration? resumeAt;

  /// Another URI for the same context, tried if Spotify refuses
  /// [contextUri].
  final String? alternativeContextUri;

  /// Whether the track is in the context more than once, so only [index]
  /// tells which one starts.
  final bool trackRepeats;

  /// Part of the context around the track, in order, for a player that
  /// can't start the context by its URI. May be empty.
  final List<String> queueUris;

  /// Where the track is in [queueUris].
  final int queueIndex;

  @override
  final SongName? similarTo;

  @override
  String get startUri => trackUri;

  @override
  bool operator ==(Object other) =>
      other is PlayInContext &&
      other.contextUri == contextUri &&
      other.trackUri == trackUri &&
      other.index == index &&
      other.isIndexCertain == isIndexCertain &&
      other.trackName == trackName &&
      other.alternativeContextUri == alternativeContextUri &&
      other.resumeAt == resumeAt &&
      other.trackRepeats == trackRepeats &&
      listEquals(other.queueUris, queueUris) &&
      other.queueIndex == queueIndex &&
      other.similarTo == similarTo;

  @override
  int get hashCode => Object.hash(
    contextUri,
    trackUri,
    index,
    isIndexCertain,
    trackName,
    alternativeContextUri,
    resumeAt,
    trackRepeats,
    Object.hashAll(queueUris),
    queueIndex,
    similarTo,
  );

  @override
  String toString() =>
      'PlayRequest.inContext($contextUri, $trackUri, index: $index)';
}

final class PlayTrackList extends PlayRequest {
  const PlayTrackList(this.uris, {required this.index, this.resumeAt});

  /// The tracks, in the order they play. Never empty.
  final List<String> uris;

  /// Where the selected track is in [uris].
  final int index;

  @override
  final Duration? resumeAt;

  /// The selected track.
  String get trackUri => uris[index];

  @override
  String get startUri => trackUri;

  @override
  bool operator ==(Object other) =>
      other is PlayTrackList &&
      listEquals(other.uris, uris) &&
      other.index == index &&
      other.resumeAt == resumeAt;

  @override
  int get hashCode => Object.hash(Object.hashAll(uris), index, resumeAt);

  @override
  String toString() =>
      'PlayRequest.trackList($trackUri, index: $index of ${uris.length})';
}

final class PlayContext extends PlayRequest {
  const PlayContext(this.uri);

  final String uri;

  @override
  String get startUri => uri;

  @override
  bool operator ==(Object other) => other is PlayContext && other.uri == uri;

  @override
  int get hashCode => uri.hashCode;

  @override
  String toString() => 'PlayRequest.context($uri)';
}

/// Random tracks of a playlist or collection. See [PlayShuffled.queue].
abstract interface class ShuffleQueue {
  /// The tracks last drawn, or empty before [draw] answered.
  List<String> get uris;

  /// Draws tracks from all of the collection, in a random order. Once
  /// [isWanted] answers false, it asks for nothing more.
  Future<List<String>> draw({required bool Function() isWanted});
}

final class PlayShuffled extends PlayRequest {
  const PlayShuffled(
    this.contextUri, {
    this.alternativeContextUri,
    this.fallbackTrackUri,
    this.queue,
  });

  final String contextUri;

  /// Another URI for the same context, tried if Spotify refuses
  /// [contextUri].
  final String? alternativeContextUri;

  /// A track to play if Spotify refuses every context URI.
  final String? fallbackTrackUri;

  /// Draws random tracks of the context, for a player that can't start the
  /// context by its URI or can't turn shuffle on, or null for none. Two
  /// requests are equal whatever their queues: it's how the same selection
  /// may be played.
  final ShuffleQueue? queue;

  @override
  String get startUri => contextUri;

  @override
  bool operator ==(Object other) =>
      other is PlayShuffled &&
      other.contextUri == contextUri &&
      other.alternativeContextUri == alternativeContextUri &&
      other.fallbackTrackUri == fallbackTrackUri;

  @override
  int get hashCode =>
      Object.hash(contextUri, alternativeContextUri, fallbackTrackUri);

  @override
  String toString() => 'PlayRequest.shuffle($contextUri)';
}

/// Why a playback command failed, with a short [message] for the user.
sealed class PlaybackError implements Exception {
  const PlaybackError(this.message);

  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// The Spotify app isn't installed.
final class SpotifyNotInstalled extends PlaybackError {
  const SpotifyNotInstalled() : super("Spotify isn't installed.");
}

/// This build can't control Spotify, such as on a platform without the
/// Spotify bridge.
final class PlaybackUnavailable extends PlaybackError {
  const PlaybackUnavailable()
    : super("Spotify isn't available on this device.");
}

/// The account can't choose what to play: it needs Premium.
final class PremiumRequired extends PlaybackError {
  const PremiumRequired() : super('Playing needs Spotify Premium.');
}

/// Connecting to the Spotify app failed.
final class ConnectionFailed extends PlaybackError {
  const ConnectionFailed() : super("Couldn't connect to Spotify.");
}

/// The connection dropped and connecting again failed.
final class ConnectionLost extends PlaybackError {
  const ConnectionLost() : super('Lost the connection to Spotify.');
}

/// The user declined in Spotify, or came back to Rotor without approving.
final class ConnectionCancelled extends PlaybackError {
  const ConnectionCancelled() : super("Spotify didn't connect.");
}

/// Spotify refused the command.
final class PlayRefused extends PlaybackError {
  const PlayRefused() : super("Spotify couldn't play that.");
}

/// Spotify took the command, but didn't play the song chosen.
final class SongNotStarted extends PlaybackError {
  const SongNotStarted() : super("Spotify didn't start that song.");
}

/// The song chosen plays, but not what should follow it.
final class SongsNotKept extends PlaybackError {
  const SongsNotKept() : super("Spotify didn't keep the songs after this one.");
}

/// Spotify is limiting how often Rotor may ask it for something.
final class SpotifyBusy extends PlaybackError {
  const SpotifyBusy() : super('Spotify is busy. Try again in a moment.');
}

/// The login ended or lacks a permission that playing needs.
final class LoginNeeded extends PlaybackError {
  const LoginNeeded() : super('Log in to Spotify again in Settings.');
}

/// The device that plays refused a pause, a skip or a seek.
final class CommandRefused extends PlaybackError {
  const CommandRefused() : super("The device didn't accept that.");
}

/// The device that played can't be reached any more.
final class DeviceUnavailable extends PlaybackError {
  const DeviceUnavailable() : super("The device isn't available any more.");
}

/// The build isn't set up to connect, such as without a Client ID.
final class PlaybackNotSetUp extends PlaybackError {
  const PlaybackNotSetUp(super.message);
}

/// Provides a [Playback] to the widgets below it.
class PlaybackScope extends InheritedWidget {
  const PlaybackScope({
    required this.playback,
    required super.child,
    super.key,
  });

  final Playback playback;

  /// The closest [Playback] above [context], or null.
  static Playback? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PlaybackScope>()?.playback;

  @override
  bool updateShouldNotify(PlaybackScope oldWidget) =>
      playback != oldWidget.playback;
}
