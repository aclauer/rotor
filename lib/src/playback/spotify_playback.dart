import 'dart:async';
import 'dart:collection';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/now_playing/track_progress.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/spotify_remote.dart';
import 'package:rotor/src/playback/spotify_web_player.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';

/// [Playback] through the Spotify app, on a [SpotifyRemote].
///
/// **Connecting.** Each command connects first if needed:
/// 1. If Spotify isn't installed, it fails with [SpotifyNotInstalled].
/// 2. With Rotor's own access token from the login ([SpotifyAuth]), which
///    has the `app-remote-control` scope, it connects without leaving Rotor.
///    This only works while the Spotify app is running.
/// 3. Otherwise (no login, Spotify not running, the token refused, or no
///    answer within [connectTimeout]), it switches to Spotify, which starts
///    what was asked for and returns to Rotor with a token of its own. If
///    the user comes back to Rotor without Spotify returning, Rotor stops
///    waiting [authorizationGrace] later and fails with
///    [ConnectionCancelled].
///
/// **Commands** run one at a time, in order. A command that finds the
/// connection gone connects again and retries once. While a selection waits
/// to start, a newer one replaces it. When connecting fails, the commands
/// that queued up behind it are dropped, so one failure shows one message
/// and doesn't switch to Spotify again.
///
/// **Playing in a context** ([PlayInContext]) plays the context from the
/// track's index. If Spotify refuses the context, it tries the
/// [PlayInContext.alternativeContextUri], if any. If Spotify starts another
/// track of the context, or doesn't report the track within
/// [startCheckTimeout], the track plays on its own instead.
///
/// It turns shuffle off first, so the selected track plays on in order, as
/// on the hardware. If Spotify refuses that, it plays anyway.
///
/// **Playing a list of tracks** ([PlayTrackList]) goes through the Web API
/// first even while connected, since App Remote can't start a list. While
/// connected, it plays on Spotify's active device, within
/// [SpotifyWebPlayer.activeDeviceTimeout]. If that doesn't play, App Remote
/// plays the selected track on its own.
///
/// **Shuffling** ([PlayShuffled]) turns shuffle on first, then plays the
/// context, so Spotify starts at a random track rather than the first. It
/// plays the context even after a switch to Spotify started it, since that
/// start came before shuffle was on. If Spotify refuses the context, or
/// doesn't report it starting within [startCheckTimeout], it tries
/// [PlayShuffled.alternativeContextUri], then
/// [PlayShuffled.fallbackTrackUri]. If shuffle can't be turned on, nothing
/// plays. A context that played already may play on: that counts as started
/// unless Spotify reports shuffle off.
///
/// **Playing without a connection.** With a [SpotifyWebPlayer], a selection
/// made while not connected first goes through the Web API, which starts
/// the phone's Spotify app without leaving Rotor as long as its process is
/// alive. If that plays, Rotor then connects with its own token, without a
/// switch and without an error if it fails, so the player state and the
/// buttons work. If it doesn't play, whatever the Web API answered, the
/// selection connects as above, and only a failure there shows an error. The
/// selection stays replaceable meanwhile, and a newer one that replaced it
/// plays next. After a selection plays through the connection, the Web
/// API's active device is saved if it is a phone playing that selection, so
/// the next selection can reach the phone directly.
///
/// Each selection logs which way it played, in release builds too.
///
/// **Coming back to the foreground.** iOS drops the connection while Rotor
/// is in the background. When Rotor comes back after being in the
/// background, and it was connected (or Spotify was playing) when it left,
/// Rotor reconnects quietly with its own token, [resumeSettle] after the
/// resume, so playback commands work at once. It never switches
/// to Spotify for this and shows no error if it fails: the next command
/// connects as usual (after a timeout, straight to Spotify). It runs in the
/// command queue, so a command pressed meanwhile waits for it, showing
/// [PlaybackConnection.connecting]. While [staysConnectedInBackground]
/// says the bridge stays connected in the background, the connection isn't
/// marked as dropped there, and nothing reconnects on the return.
///
/// **Resuming an episode** ([PlayRequest.resumeAt]). It isn't documented
/// whether App Remote resumes an episode played by URI, so after the play,
/// Rotor waits for Spotify to report the episode, from a state after the
/// play was sent (up to [startCheckTimeout], then it reads the player state
/// once). If Spotify started it more than [resumeTolerance] before the
/// resume point, Rotor waits [episodeSettle] or for the next state, and
/// seeks there if the latest state is still that far behind; if Spotify
/// resumed it itself, or went further, it leaves it. A seek Spotify refuses
/// is only logged: the episode still plays.
///
/// **Cover images** ([fetchImage]) come from the Spotify app, only while
/// connected, outside the command queue. The last [imageCacheSize] are kept.
///
/// **Podcast speed** ([podcastSpeed]) is sent to Spotify only while
/// connected, outside the command queue, so it never connects or switches
/// to Spotify itself: once a connection is made, whenever a new episode
/// plays, and when it changes. A failure is only logged and tried once more
/// with the episode's next state; otherwise the episode plays at the speed
/// Spotify has. Null leaves Spotify's speed alone: nothing is sent.
class SpotifyPlayback implements GoesOn {
  SpotifyPlayback({
    required this._remote,
    required this._auth,
    required this.clientId,
    required this.redirectUri,
    Stream<AppLifecycleState>? appLifecycle,
    this._webPlayer,
    this.staysConnectedInBackground,
    this.connectTimeout = const Duration(seconds: 5),
    this.authorizationGrace = const Duration(seconds: 3),
    this.startCheckTimeout = const Duration(seconds: 3),
    this.episodeSettle = const Duration(seconds: 1),
    this.resumeSettle = const Duration(milliseconds: 500),
  }) {
    _lifecycleChanges = appLifecycle?.listen(_onLifecycle);
  }

  final SpotifyRemote _remote;
  final SpotifyAuth _auth;
  StreamSubscription<AppLifecycleState>? _lifecycleChanges;
  final SpotifyWebPlayer? _webPlayer;

  /// The Client ID from the Spotify dashboard. Empty when the build has none.
  final String clientId;

  /// Where Spotify returns to Rotor after a switch to the Spotify app.
  final Uri redirectUri;

  /// How long a connection with Rotor's token may take before Rotor
  /// switches to Spotify instead.
  final Duration connectTimeout;

  /// How long after the user comes back to Rotor it still waits for
  /// Spotify's return.
  final Duration authorizationGrace;

  /// How long Rotor waits for Spotify to report the track it asked for
  /// when playing in a context.
  final Duration startCheckTimeout;

  /// How long Rotor waits, after Spotify reports an episode it plays
  /// before the resume point, for a later state (Spotify may resume it
  /// itself just after), before it seeks.
  final Duration episodeSettle;

  /// How long after Rotor comes back to the foreground it reconnects
  /// quietly. Going to the background again before then cancels it, so
  /// quick flips don't each connect.
  final Duration resumeSettle;

  /// Whether the bridge stays connected while Rotor is in the background,
  /// read as Rotor goes there. Without it, it never does.
  final bool Function()? staysConnectedInBackground;

  /// How long [showWhatPlays] may take to connect. Short, as a command
  /// pressed meanwhile waits for it.
  static const Duration showTimeout = Duration(milliseconds: 1500);

  /// How many cover images are kept.
  static const int imageCacheSize = 12;

  /// How far before an episode's resume point Spotify may start it without
  /// Rotor seeking: Spotify may resume a few seconds early itself.
  static const Duration resumeTolerance = Duration(seconds: 10);

  /// How far a track must be behind where it would have played on to for it
  /// to have started over.
  static const Duration restartTolerance = Duration(seconds: 2);

  /// How long [release] waits for the Spotify app to pause before it
  /// disconnects.
  static const Duration releaseTimeout = Duration(seconds: 1);

  /// The size, in pixels, cover images are asked for: enough for the
  /// Now Playing art at 3x.
  static const int imageSize = 384;

  // The cover images by image reference, least recently used first.
  final LinkedHashMap<String, Future<Uint8List?>> _images =
      LinkedHashMap<String, Future<Uint8List?>>();

  final ValueNotifier<PlaybackState> _state = ValueNotifier<PlaybackState>(
    const PlaybackState(),
  );

  /// How many player states were sent to [_playerStates].
  int _statesSent = 0;

  final StreamController<PlayerState> _playerStates =
      StreamController<PlayerState>.broadcast();
  final StreamController<PlaybackError> _errors =
      StreamController<PlaybackError>.broadcast(sync: true);

  StreamSubscription<SpotifyRemoteEvent>? _events;
  Future<void> _tail = Future<void>.value();
  bool _canPlayOnDemand = true;
  bool _disposed = false;

  /// How many connections have failed. A command queued before a failure
  /// is dropped.
  int _failedConnections = 0;

  // Counts each [release], so a command that was running then stops.
  int _releases = 0;

  // Whether something else plays since the last [release].
  bool _isReleased = false;

  /// How many commands were queued so far.
  int _queuedCommands = 0;

  /// How many of them wait or run.
  int _runningCommands = 0;

  /// Whether Rotor has been used to control what plays, rather than only
  /// showing it. True from the first command on, and false again once
  /// [showWhatPlays] finds music that was started elsewhere. A
  /// reconnect leaves it as it is.
  ValueListenable<bool> get hasCommands => _hasCommands;
  final ValueNotifier<bool> _hasCommands = ValueNotifier<bool>(false);

  /// The last selection queued, while it can still be replaced: it hasn't
  /// started, and nothing was queued after it.
  _PendingPlay? _replaceablePlay;

  double? _podcastSpeed;

  /// The episode [podcastSpeed] was last sent for on this connection, empty
  /// when sent with no episode playing, or null when it wasn't sent since
  /// it changed or the connection was made.
  String? _speedSentFor;

  /// The episode a failed [podcastSpeed] was already sent again for, so
  /// each episode gets one retry at most.
  String? _speedRetriedFor;

  /// The app's last lifecycle state. Rotor starts in the foreground.
  AppLifecycleState _lifecycle = AppLifecycleState.resumed;

  /// Whether Rotor was connected, or Spotify playing, when Rotor last left
  /// the foreground.
  bool _connectedWhenLeft = false;

  /// Whether Rotor went to the background since it was last resumed.
  bool _wasInBackground = false;

  /// The quiet reconnect waiting for the app to settle after a resume.
  Timer? _resumeReconnect;

  /// Whether a quiet reconnect is queued or running.
  bool _reconnecting = false;

  /// Whether Rotor switched to Spotify and waits for it to return.
  bool _authorizing = false;

  /// Stops waiting for Spotify's return [authorizationGrace] after the user
  /// comes back to Rotor.
  Timer? _authorizationGraceTimer;

  /// Whether the last quiet reconnect timed out, so Spotify is likely
  /// suspended: the next command switches to Spotify without trying the
  /// token first, and doesn't wait for a second timeout. Only until Rotor
  /// leaves the foreground, after which Spotify may be running again.
  bool _quietConnectTimedOut = false;

  @override
  ValueListenable<PlaybackState> get state => _state;

  @override
  Stream<PlayerState> get playerStates => _playerStates.stream;

  @override
  Stream<PlaybackError> get errors => _errors.stream;

  /// The app's lifecycle states, for [SpotifyPlayback]'s `appLifecycle`:
  /// each change, from Flutter's [AppLifecycleListener].
  static Stream<AppLifecycleState> appLifecycleStates() {
    final StreamController<AppLifecycleState> states =
        StreamController<AppLifecycleState>.broadcast();
    // Kept for the app's life, like the playback that listens to it.
    AppLifecycleListener(onStateChange: states.add);
    return states.stream;
  }

  @override
  Future<void> play(PlayRequest request) {
    _webPlayer?.supersede();
    // A newer selection replaces one that hasn't started yet, such as while
    // connecting, as long as nothing was queued after it. Behind a button
    // press, it queues, so the press keeps its place.
    final _PendingPlay? waiting = _replaceablePlay;
    if (waiting != null &&
        !waiting.taken &&
        waiting.queuedAt == _queuedCommands) {
      waiting.request = request;
      return waiting.done;
    }
    final _PendingPlay pending = _PendingPlay(request);
    pending.done = _enqueue(() => _playPending(pending));
    pending.queuedAt = _queuedCommands;
    _replaceablePlay = pending;
    return pending.done;
  }

  Future<void> _playPending(_PendingPlay pending) async {
    final int releases = _releases;
    // Every player state from here on. An episode to resume decides only
    // from the states after its play was sent (see [_resume]).
    final List<PlayerState> reported = <PlayerState>[];
    // States reach listeners a little after they're sent, in order, so the
    // index in [reported] of the next state sent is [sent] minus this.
    final int sentBefore = _statesSent;
    int sent() => _statesSent - sentBefore;
    final StreamSubscription<PlayerState> states = _playerStates.stream.listen(
      reported.add,
    );
    try {
      final SpotifyWebPlayer? webPlayer = _webPlayer;
      // The selection stays replaceable while the Web API tries it and Rotor
      // connects after it, and a newer one that replaced it plays next.
      while (webPlayer != null && _triesWebApi(pending.request)) {
        final PlayRequest request = pending.request;
        // While connected, only what App Remote can't start comes here, and
        // it plays wherever
        // Spotify plays now, such as a speaker the phone casts to.
        final WebPlayPath? path = await webPlayer.play(
          request,
          isWanted: () =>
              identical(pending.request, request) && releases == _releases,
          onActiveDevice:
              _state.value.connection == PlaybackConnection.connected,
        );
        if (releases != _releases) {
          throw const _LetGo();
        }
        if (path == null) {
          if (identical(pending.request, request)) {
            break;
          }
          // A newer selection replaced it and ended the attempt: try that
          // one instead.
          if (pending.request is! PlayShuffled) {
            await webPlayer.undoShuffle();
          }
          continue;
        }
        debugPrint(switch (path) {
          WebPlayPath.cachedDevice =>
            'Playback: played through the Web API on the saved device',
          WebPlayPath.lookedUpDevice =>
            'Playback: played through the Web API after a device lookup',
          WebPlayPath.activeDevice =>
            'Playback: played through the Web API on the active device',
          WebPlayPath.givenDevice =>
            'Playback: played through the Web API on the given device',
        });
        if (_state.value.connection != PlaybackConnection.connected) {
          await _connectQuietly();
        }
        if (identical(pending.request, request)) {
          _take(pending);
          return;
        }
      }
      await _withConnection(() => pending.request.startUri, (
        String? started,
      ) async {
        // Taken once connected, so the newest selection plays.
        _take(pending);
        final PlayRequest request = pending.request;
        // Asked before shuffle goes off below, which would hide that Spotify
        // started the context with it on.
        final bool playsInOrder =
            request is PlayContext &&
            started == request.uri &&
            await _playsInOrder(request.uri);
        if (request is! PlayShuffled) {
          // A shuffle that this one replaced may have left it on.
          await webPlayer?.undoShuffle();
        }
        if (releases != _releases) {
          throw const _LetGo();
        }
        if (!_canPlayOnDemand) {
          throw const PremiumRequired();
        }
        // Where the states after the play start. After a switch to Spotify
        // that started the track, that's every state since the switch:
        // none come while disconnected.
        int playedFrom = sent();
        switch (request) {
          case PlayTrack(:final String uri):
            // After a switch, Spotify may have started it already.
            if (started != uri) {
              await _remote.play(uri);
            } else {
              playedFrom = 0;
            }
          case PlayContext(:final String uri):
            // After a switch, Spotify may have started it already, but at a
            // random track if shuffle was on.
            if (!playsInOrder) {
              await _setShuffleOff();
              await _remote.play(uri);
            }
          case PlayTrackList(:final String trackUri) ||
              PlayInContext(:final String trackUri, index: null) ||
              PlayInContext(:final String trackUri, isIndexCertain: false):
            // App Remote can't start a list of tracks, or a context at a
            // track whose place isn't certain: the track plays on its own.
            if (started != trackUri) {
              await _remote.play(trackUri);
            } else {
              playedFrom = 0;
            }
          case PlayInContext():
            await _setShuffleOff();
            playedFrom = sent();
            await _playInContext(request);
          case PlayShuffled():
            await _playShuffled(request);
        }
        debugPrint(
          started == null
              ? 'Playback: played through App Remote'
              : 'Playback: played after switching to Spotify',
        );
        if (webPlayer != null) {
          unawaited(webPlayer.rememberActiveDevice(request));
        }
        final Duration? resumeAt = request.resumeAt;
        final String? episodeUri = switch (request) {
          PlayTrack(:final String uri) => uri,
          PlayInContext(:final String trackUri) ||
          PlayTrackList(:final String trackUri) => trackUri,
          PlayContext() || PlayShuffled() => null,
        };
        if (resumeAt != null && episodeUri != null) {
          await _resume(episodeUri, resumeAt, reported, playedFrom);
        }
      });
    } finally {
      unawaited(states.cancel());
      // Nothing to do unless the Web API turned shuffle on and nothing
      // shuffled played.
      await _webPlayer?.undoShuffle();
    }
  }

  /// Only through the Web API on Spotify's active device, which is what App
  /// Remote reports.
  @override
  Future<bool> goOn(
    PlayTrackList list, {
    required bool Function() isWanted,
  }) async {
    final SpotifyWebPlayer? webPlayer = _webPlayer;
    bool isConnected() =>
        !_disposed && _state.value.connection == PlaybackConnection.connected;
    if (webPlayer == null || _runningCommands > 0 || !isConnected()) {
      return false;
    }
    bool plays = false;
    final int commands = _queuedCommands + 1;
    await _enqueue(() async {
      final WebPlayPath? path = await webPlayer.play(
        list,
        isWanted: () =>
            commands == _queuedCommands && isConnected() && isWanted(),
        onActiveDevice: true,
      );
      plays = path != null;
    });
    return plays;
  }

  /// Whether [request] goes through the Web API first: any selection while
  /// not connected. A list of tracks, and a track whose place in its context
  /// isn't certain, always do, since only the Web API can start those.
  bool _triesWebApi(PlayRequest request) =>
      _state.value.connection != PlaybackConnection.connected ||
      request is PlayTrackList ||
      (request is PlayInContext &&
          (request.index == null || !request.isIndexCertain));

  /// Stops [pending] from being replaced by a newer selection.
  void _take(_PendingPlay pending) {
    pending.taken = true;
    if (identical(_replaceablePlay, pending)) {
      _replaceablePlay = null;
    }
  }

  /// Seeks the episode [uri] to [resumeAt] if Spotify started it more than
  /// [resumeTolerance] before that.
  ///
  /// It decides only from the states in [reported] (which fills as states
  /// arrive) from index [from] on, those after the play was sent: one from
  /// before, such as the episode already loaded at its resume point, says
  /// nothing about where the play started it. It takes the last state of
  /// the episode, or waits for one up to [startCheckTimeout], then reads the
  /// player state once. If that state is behind, it waits [episodeSettle]
  /// or for the next state of the episode, in case Spotify applies its own
  /// resume just after reporting the start, and checks the latest state
  /// again. A lost connection, or another track, leaves playback as it is.
  Future<void> _resume(
    String uri,
    Duration resumeAt,
    List<PlayerState> reported,
    int from,
  ) async {
    int episodeStates() => reported
        .skip(from)
        .where((PlayerState player) => player.trackUri == uri)
        .length;
    PlayerState? episode() {
      for (final PlayerState player in reported.skip(from).toList().reversed) {
        if (player.trackUri == uri) {
          return player;
        }
      }
      return null;
    }

    bool behind(PlayerState player) =>
        player.position + resumeTolerance < resumeAt;

    PlayerState? player = episode();
    // [_statesSent] when Rotor read the episode's state itself, which
    // doesn't go to the player state, or null.
    int? readAt;
    if (player == null) {
      final bool timedOut = await _waitForEpisode(
        uri,
        startCheckTimeout,
        () => episode() != null,
      );
      if (_state.value.connection == PlaybackConnection.disconnected) {
        return;
      }
      player = episode();
      if (player == null && timedOut) {
        try {
          final PlayerState? read = await _remote.playerState();
          player = read?.trackUri == uri ? read : null;
          readAt = _statesSent;
        } on SpotifyRemoteException {
          player = null;
        }
      }
    }
    if (player == null || !player.canSeek || !behind(player)) {
      return;
    }
    // Spotify may report the start at 0:00 just before it applies its own
    // resume: give it a moment, then decide from the latest state.
    final int seen = episodeStates();
    await _waitForEpisode(uri, episodeSettle, () => episodeStates() > seen);
    if (_state.value.connection == PlaybackConnection.disconnected) {
      return;
    }
    player = episode() ?? player;
    if (!player.canSeek || !behind(player)) {
      return;
    }
    // Another track may have started meanwhile, such as from the lock
    // screen or headphones: never seek it to the episode's resume point.
    final bool stillEpisode =
        _state.value.player?.trackUri == uri || readAt == _statesSent;
    if (!stillEpisode) {
      return;
    }
    try {
      await _remote.seekTo(resumeAt.inMilliseconds);
    } on SpotifyRemoteException catch (error) {
      // The episode plays from where Spotify started it.
      if (kDebugMode) {
        debugPrint("Spotify didn't seek to the resume point: ${error.message}");
      }
    }
  }

  /// Waits until [ready] answers true after a state of the episode [uri]
  /// arrives, the connection is lost, or [timeout] passes. Answers whether
  /// it timed out.
  Future<bool> _waitForEpisode(
    String uri,
    Duration timeout,
    bool Function() ready,
  ) async {
    final Completer<void> done = Completer<void>();
    void finish() {
      if (!done.isCompleted) {
        done.complete();
      }
    }

    // Listening after [_playPending]'s own listener, so its list already
    // holds each state.
    final StreamSubscription<PlayerState> waiting = _playerStates.stream.listen(
      (PlayerState player) {
        if (player.trackUri == uri && ready()) {
          finish();
        }
      },
    );
    void connectionChanged() {
      if (_state.value.connection == PlaybackConnection.disconnected) {
        finish();
      }
    }

    _state.addListener(connectionChanged);
    bool timedOut = false;
    try {
      await done.future.timeout(timeout, onTimeout: () => timedOut = true);
    } finally {
      if (!_disposed) {
        _state.removeListener(connectionChanged);
      }
      unawaited(waiting.cancel());
    }
    return timedOut;
  }

  @override
  Future<void> togglePlayPause() => _press((String? started) async {
    if (started != null) {
      // Spotify resumed when it opened.
      return;
    }
    final PlayerState? player = _state.value.player;
    if (player == null || player.isPaused) {
      await _remote.resume();
    } else {
      await _remote.pause();
    }
  });

  @override
  Future<void> skipNext() => _press((String? _) => _remote.skipNext());

  @override
  Future<void> skipPrevious() => _press((String? _) => _remote.skipPrevious());

  /// Runs a button's [command]. One pressed while Rotor is in the background,
  /// such as on a home screen widget, only runs on the connection there is:
  /// connecting could switch to the Spotify app. If it fails, no error is
  /// reported, as Rotor would show it later, out of place.
  Future<void> _press(Future<void> Function(String? started) command) {
    final bool mayConnect = switch (_lifecycle) {
      AppLifecycleState.resumed || AppLifecycleState.inactive => true,
      _ => false,
    };
    return _enqueue(
      // An empty URI: Spotify resumes what it last played.
      () => _withConnection(() => '', command, mayConnect: mayConnect),
      isQuiet: !mayConnect,
    );
  }

  /// Asks Spotify what plays now, and reports it like any player state. Only
  /// while connected: it never connects, and reports no error.
  Future<void> refresh() async {
    if (_disposed || _state.value.connection != PlaybackConnection.connected) {
      return;
    }
    try {
      final PlayerState? player = await _remote.playerState();
      if (player != null &&
          !_disposed &&
          _state.value.connection == PlaybackConnection.connected) {
        _setPlayer(player);
      }
    } on SpotifyRemoteException catch (error) {
      if (error.error == SpotifyRemoteError.notConnected ||
          error.error == SpotifyRemoteError.connectionLost) {
        _setConnection(PlaybackConnection.disconnected);
      }
    }
  }

  @override
  Future<void> seek(Duration position) => _enqueue(
    () => _withConnection(
      () => '',
      (String? _) => _remote.seekTo(
        position.inMilliseconds < 0 ? 0 : position.inMilliseconds,
      ),
    ),
  );

  /// How fast podcast episodes play, where 1 is normal speed, or null (the
  /// default) to leave Spotify's own speed. Songs aren't affected. Setting
  /// it sends it to Spotify at once while connected, and otherwise once
  /// connected.
  double? get podcastSpeed => _podcastSpeed;

  set podcastSpeed(double? speed) {
    if (speed == _podcastSpeed) {
      return;
    }
    _podcastSpeed = speed;
    _speedSentFor = null;
    _speedRetriedFor = null;
    _sendPodcastSpeed();
  }

  /// Sends [podcastSpeed] to Spotify while connected, unless it was already
  /// sent for the episode playing (or, with none, on this connection).
  void _sendPodcastSpeed() {
    final double? speed = _podcastSpeed;
    if (speed == null ||
        _disposed ||
        _state.value.connection != PlaybackConnection.connected) {
      return;
    }
    final PlayerState? player = _state.value.player;
    final String episode = player != null && player.isEpisode
        ? player.trackUri
        : '';
    if (_speedSentFor == episode) {
      return;
    }
    _speedSentFor = episode;
    unawaited(
      _remote.setPodcastPlaybackSpeed(speed).catchError((Object error) {
        debugPrint("Playback: the podcast speed wasn't set: $error");
        // The next state of the same episode tries once more.
        if (_speedSentFor == episode && _speedRetriedFor != episode) {
          _speedRetriedFor = episode;
          _speedSentFor = null;
        }
      }),
    );
  }

  @override
  Future<Uint8List?> fetchImage(String imageRef) {
    final Future<Uint8List?>? cached = _images.remove(imageRef);
    if (cached != null) {
      // Now the most recently used.
      _images[imageRef] = cached;
      return cached;
    }
    if (_disposed || _state.value.connection != PlaybackConnection.connected) {
      return Future<Uint8List?>.value();
    }
    late final Future<Uint8List?> image;
    image = _remote
        .fetchImage(imageRef, imageSize)
        .then<Uint8List?>(
          (Uint8List bytes) => bytes,
          onError: (Object _) {
            // Not kept, so a later call tries again.
            if (identical(_images[imageRef], image)) {
              _images.remove(imageRef);
            }
            return null;
          },
        );
    _images[imageRef] = image;
    while (_images.length > imageCacheSize) {
      _images.remove(_images.keys.first);
    }
    return image;
  }

  /// Stops listening to Spotify, stops waiting for it, and disconnects. The
  /// playback isn't used again.
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _resumeReconnect?.cancel();
    _authorizationGraceTimer?.cancel();
    unawaited(_lifecycleChanges?.cancel());
    unawaited(_events?.cancel());
    unawaited(_remote.cancelAuthorization().catchError((Object _) {}));
    unawaited(_remote.disconnect().catchError((Object _) {}));
    _state.dispose();
    unawaited(_playerStates.close());
    unawaited(_errors.close());
  }

  /// Lets go of the Spotify app, as something else plays from now on. With
  /// [pauses], its music is paused first if Rotor is connected to it, which
  /// nothing waits for and never opens it. Commands and selections that wait or run are dropped
  /// without an error, so none of them opens Spotify or plays later, and the
  /// connection, if any, ends. The next command connects as usual.
  void release({bool pauses = false}) {
    _releases++;
    _isReleased = true;
    // Drops the commands that wait, as after a failed connection.
    _failedConnections++;
    _replaceablePlay = null;
    _webPlayer?.supersede();
    _connectedWhenLeft = false;
    _resumeReconnect?.cancel();
    _resumeReconnect = null;
    if (_authorizing) {
      unawaited(_remote.cancelAuthorization().catchError((Object _) {}));
    }
    final PlayerState? player = _state.value.player;
    final Future<void>? paused =
        pauses &&
            _state.value.connection == PlaybackConnection.connected &&
            !(player?.isPaused ?? true)
        ? _remote.pause().timeout(releaseTimeout).catchError((Object _) {})
        : null;
    if (player != null && !player.isPaused) {
      // What it plays is no longer known.
      _setPlayer(player.pausedAt(player.position));
    }
    final int releases = _releases;
    unawaited(
      _enqueue(() async {
        if (_releases == releases &&
            _state.value.connection != PlaybackConnection.disconnected) {
          await paused;
          await _remote.disconnect().catchError((Object _) {});
          _setConnection(PlaybackConnection.disconnected);
        }
      }, isUse: false),
    );
  }

  /// Runs [command] after the ones before it. Never fails: a
  /// [PlaybackError] goes to [errors], and anything else shows as
  /// [PlayRefused], unless it [isQuiet]. A command queued before a connection
  /// failed is dropped. With [isUse] false, it doesn't count as Rotor
  /// controlling the Spotify app.
  Future<void> _enqueue(
    Future<void> Function() command, {
    bool isUse = true,
    bool isQuiet = false,
  }) {
    final int failedConnections = _failedConnections;
    _queuedCommands++;
    _runningCommands++;
    if (isUse) {
      _hasCommands.value = true;
      _isReleased = false;
    }
    if (_reconnecting &&
        _state.value.connection == PlaybackConnection.disconnected) {
      // Someone waits for the quiet reconnect now: it isn't quiet anymore.
      _setConnection(PlaybackConnection.connecting);
    }
    final Future<void> done = _tail.then((_) async {
      if (_disposed || _failedConnections != failedConnections) {
        return;
      }
      final int releases = _releases;
      try {
        await command();
      } on _LetGo {
        // Something else plays.
      } on PlaybackError catch (error) {
        if (releases == _releases && isQuiet) {
          debugPrint(
            'Playback: a button in the background failed: ${error.runtimeType}',
          );
        } else if (releases == _releases) {
          _report(error);
        }
      } on Object catch (error, stack) {
        debugPrint('Playback command failed: $error\n$stack');
        if (releases == _releases && !isQuiet) {
          _report(const PlayRefused());
        }
      }
    });
    // [done] never fails, but keep the queue going whatever happens.
    _tail = done
        .catchError((Object _) {})
        .whenComplete(() => _runningCommands--);
    return _tail;
  }

  void _report(PlaybackError error) {
    if (!_disposed) {
      _errors.add(error);
    }
  }

  /// Connects if needed, then runs [command] with what Spotify started if
  /// connecting switched to the Spotify app, or null. If the connection
  /// turns out to be gone, connects again and runs it once more. [startUri]
  /// is what Spotify should start if Rotor switches to it. Without
  /// [mayConnect], it fails instead of connecting.
  Future<void> _withConnection(
    String Function() startUri,
    Future<void> Function(String? started) command, {
    bool mayConnect = true,
  }) async {
    final int releases = _releases;
    for (int attempt = 0; ; attempt++) {
      if (releases != _releases) {
        throw const _LetGo();
      }
      if (!mayConnect &&
          _state.value.connection != PlaybackConnection.connected) {
        throw const ConnectionLost();
      }
      final String? started = await _ensureConnected(startUri, releases);
      if (releases != _releases) {
        throw const _LetGo();
      }
      try {
        await command(started);
        return;
      } on SpotifyRemoteException catch (error) {
        switch (error.error) {
          case SpotifyRemoteError.notConnected ||
              SpotifyRemoteError.connectionLost:
            _setConnection(PlaybackConnection.disconnected);
            if (attempt > 0) {
              throw const ConnectionLost();
            }
          case SpotifyRemoteError.unavailable:
            throw const PlaybackUnavailable();
          case _:
            throw const PlayRefused();
        }
      }
    }
  }

  /// Connects unless connected. If it switched to the Spotify app, returns
  /// the URI Spotify started (empty for what it last played); otherwise
  /// null. Throws [_LetGo] once [release] was called since [releases] was
  /// read.
  Future<String?> _ensureConnected(
    String Function() startUri,
    int releases,
  ) async {
    if (releases != _releases) {
      throw const _LetGo();
    }
    if (_state.value.connection == PlaybackConnection.connected) {
      return null;
    }
    _setConnection(PlaybackConnection.connecting);
    try {
      final String? started = await _connect(startUri, releases);
      if (releases != _releases) {
        // The connection isn't wanted any more.
        await _remote.disconnect().catchError((Object _) {});
        throw const _LetGo();
      }
      await _connected();
      return started;
    } on Object {
      if (releases == _releases) {
        _failedConnections++;
        // The commands queued behind it are dropped, so a newer selection
        // mustn't join one of them. After a release, those queued since are
        // new and stay.
        _replaceablePlay = null;
      }
      _setConnection(PlaybackConnection.disconnected);
      rethrow;
    }
  }

  /// Marks the connection as made, and reads what Spotify allows and plays.
  Future<void> _connected() async {
    final int releases = _releases;
    _quietConnectTimedOut = false;
    _setConnection(PlaybackConnection.connected);
    try {
      _canPlayOnDemand = await _remote.canPlayOnDemand();
    } on SpotifyRemoteException {
      // Assume it can; a refused command says so anyway.
      _canPlayOnDemand = true;
    }
    try {
      final PlayerState? player = await _remote.playerState();
      if (player != null && releases == _releases) {
        _setPlayer(player);
      }
    } on SpotifyRemoteException {
      // The subscription reports it soon.
    }
    // Sent on each connection, whether or not an episode is playing.
    _sendPodcastSpeed();
  }

  void _onLifecycle(AppLifecycleState state) {
    if (_disposed) {
      return;
    }
    final AppLifecycleState previous = _lifecycle;
    _lifecycle = state;
    switch (state) {
      case AppLifecycleState.resumed:
        if (_authorizing) {
          // Back without Spotify returning, perhaps: stop waiting soon.
          _authorizationGraceTimer?.cancel();
          _authorizationGraceTimer = Timer(authorizationGrace, () {
            unawaited(_remote.cancelAuthorization().catchError((Object _) {}));
          });
        }
        final bool cameBack = _wasInBackground;
        final bool reconnect = cameBack && _connectedWhenLeft;
        _wasInBackground = false;
        if (reconnect || (cameBack && !_authorizing)) {
          _resumeReconnect?.cancel();
          _resumeReconnect = Timer(
            resumeSettle,
            // Music may have started in Spotify meanwhile.
            reconnect ? _reconnectQuietly : () => unawaited(showWhatPlays()),
          );
        }
      case AppLifecycleState.inactive:
        // Leaving the foreground: inactive comes first, while the bridge is
        // still connected. Control Center and notifications stop here.
        if (previous == AppLifecycleState.resumed) {
          _quietConnectTimedOut = false;
          final PlayerState? player = _state.value.player;
          _connectedWhenLeft =
              _state.value.connection == PlaybackConnection.connected ||
              (player != null &&
                  player.trackUri.isNotEmpty &&
                  !player.isPaused);
        }
      case AppLifecycleState.hidden ||
          AppLifecycleState.paused ||
          AppLifecycleState.detached:
        _wasInBackground = true;
        _resumeReconnect?.cancel();
        _resumeReconnect = null;
        if (_authorizing) {
          // Rotor switched to Spotify: what happens on its return decides,
          // also when the user declines there.
          _connectedWhenLeft = false;
        }
        // The bridge disconnects in the background unless it waits for
        // Spotify's return or stays connected there. Following it here
        // doesn't depend on when its disconnect event arrives.
        if (!_authorizing &&
            !(staysConnectedInBackground?.call() ?? false) &&
            _state.value.connection == PlaybackConnection.connected) {
          _setConnection(PlaybackConnection.disconnected);
        }
    }
  }

  /// Shows what the Spotify app plays already, for when Rotor opens. It also
  /// runs once after each return to the foreground that doesn't reconnect.
  /// If the Web API says that music plays on this phone, it connects: with
  /// Rotor's token, without a switch to Spotify, without starting anything
  /// and without an error. Otherwise, or after a [release], it does nothing.
  ///
  /// The question isn't in the command queue, so no command waits for it,
  /// and one that comes meanwhile connects itself. The connection is, so it
  /// gets only [showTimeout].
  Future<void> showWhatPlays() async {
    final int commands = _queuedCommands;
    bool isIdle() =>
        !_isReleased &&
        _canReconnectQuietly &&
        !_wasInBackground &&
        _queuedCommands == commands;
    final SpotifyWebPlayer? webPlayer = _webPlayer;
    if (webPlayer == null || !isIdle()) {
      return;
    }
    if (await webPlayer.phoneIsPlaying() && isIdle()) {
      // This music wasn't started from Rotor, whatever Rotor was used for
      // before. Now rather than once connected: a connection that takes longer
      // than [showTimeout] can still be made, and report what plays.
      _hasCommands.value = false;
      _reconnectQuietly(limit: showTimeout);
    }
  }

  /// Reconnects with Rotor's token, in the command queue, unless connected,
  /// connecting, waiting for Spotify's return or already reconnecting.
  /// Never switches to Spotify and never reports an error. [limit] is how
  /// long the connection may take, by default [connectTimeout].
  void _reconnectQuietly({Duration? limit}) {
    _resumeReconnect = null;
    if (!_canReconnectQuietly || _reconnecting) {
      return;
    }
    _reconnecting = true;
    // Not counted as a queued command: a selection still waiting can be
    // replaced as before, and a failure drops nothing queued behind it.
    final Future<void> done = _tail.then((_) async {
      try {
        if (_canReconnectQuietly) {
          await _connectQuietly(limit: limit);
        }
      } on Object catch (error) {
        if (kDebugMode) {
          debugPrint('Quiet reconnect to Spotify failed: $error');
        }
      } finally {
        _reconnecting = false;
      }
    });
    _tail = done.catchError((Object _) {});
  }

  bool get _canReconnectQuietly =>
      !_disposed &&
      !_authorizing &&
      clientId.isNotEmpty &&
      _state.value.connection == PlaybackConnection.disconnected;

  /// The token connect only: no app switch, no error. Stays disconnected
  /// if it fails, and the next command connects as usual. Not while Rotor
  /// is in the background: the bridge disconnects there, as the SDK asks.
  ///
  /// With a [limit] shorter than usual, running out of it says nothing about
  /// Spotify, so the next command still tries the token first.
  Future<void> _connectQuietly({Duration? limit}) async {
    if (_disposed || clientId.isEmpty) {
      return;
    }
    final int releases = _releases;
    _events ??= _remote.events.listen(_onEvent);
    if (!await _remote.isSpotifyInstalled()) {
      return;
    }
    final String? token = await _token();
    if (token == null || _disposed || releases != _releases) {
      return;
    }
    final Stopwatch watch = clock.stopwatch()..start();
    final Future<void> connected = _remote.connect(
      clientId: clientId,
      redirectUri: redirectUri,
      accessToken: token,
    );
    try {
      await connected.timeout(limit ?? connectTimeout);
      debugPrint(
        'Playback: connected quietly in ${watch.elapsedMilliseconds} ms',
      );
    } on TimeoutException {
      unawaited(
        connected.then(
          (_) => debugPrint(
            'Playback: connected quietly in ${watch.elapsedMilliseconds} ms, '
            'after Rotor stopped waiting',
          ),
          onError: (Object _) {},
        ),
      );
      if (limit != null) {
        return;
      }
      // Spotify may be suspended. The attempt isn't ended here: a late
      // answer to a disconnect could fail the next command's connect in
      // the bridge. Instead the next command switches to Spotify straight
      // away, which ends it. A late success only connects the bridge,
      // whose next connect then answers at once.
      _quietConnectTimedOut = true;
      return;
    } on Object catch (error) {
      // Another failure: the next command connects as usual.
      debugPrint("Playback: couldn't connect quietly: $error");
      return;
    }
    if (_disposed) {
      return;
    }
    if (releases != _releases) {
      // Something else plays by now.
      await _remote.disconnect().catchError((Object _) {});
      return;
    }
    if (_wasInBackground) {
      // Rotor went to the background again while connecting, and hasn't
      // come back yet. (Control Center or notifications don't count: the
      // connection stays.) The next return reconnects.
      _connectedWhenLeft = true;
      await _remote.disconnect().catchError((Object _) {});
      return;
    }
    await _connected();
  }

  Future<String?> _connect(String Function() startUri, int releases) async {
    if (_disposed) {
      throw const ConnectionFailed();
    }
    if (clientId.isEmpty) {
      throw PlaybackNotSetUp(const SpotifyConfigMissing().message);
    }
    _events ??= _remote.events.listen(_onEvent);
    final bool installed;
    try {
      installed = await _remote.isSpotifyInstalled();
    } on SpotifyRemoteException catch (error) {
      throw _connectionError(error);
    }
    if (!installed) {
      throw const SpotifyNotInstalled();
    }
    // Right after a quiet reconnect timed out, the token would time out
    // again: switch to Spotify at once.
    final bool skipToken = _quietConnectTimedOut;
    _quietConnectTimedOut = false;
    final String? token = skipToken ? null : await _token();
    if (token != null) {
      try {
        await _remote
            .connect(
              clientId: clientId,
              redirectUri: redirectUri,
              accessToken: token,
            )
            .timeout(connectTimeout);
        return null;
      } on SpotifyRemoteException catch (error) {
        if (error.error == SpotifyRemoteError.unavailable) {
          throw const PlaybackUnavailable();
        }
        // Spotify isn't running, or refused the token: switch to it.
      } on TimeoutException {
        // Spotify may be suspended: switch to it instead. The bridge drops
        // the attempt still running.
      }
    }
    if (_disposed) {
      throw const ConnectionFailed();
    }
    if (releases != _releases) {
      throw const _LetGo();
    }
    final String uri = startUri();
    final bool switched = await _authorize(uri);
    return switched ? uri : null;
  }

  Future<String?> _token() async {
    try {
      return await _auth.accessToken();
    } on SpotifyAuthException {
      // Not logged in: Spotify gives a token of its own.
      return null;
    }
  }

  Future<bool> _authorize(String playUri) async {
    // The grace timer starts in [_onLifecycle] when the user comes back.
    _authorizing = true;
    try {
      return await _remote.authorize(
        clientId: clientId,
        redirectUri: redirectUri,
        playUri: playUri,
      );
    } on SpotifyRemoteException catch (error) {
      throw _connectionError(error);
    } finally {
      _authorizing = false;
      _authorizationGraceTimer?.cancel();
      _authorizationGraceTimer = null;
    }
  }

  static PlaybackError _connectionError(SpotifyRemoteException error) =>
      switch (error.error) {
        SpotifyRemoteError.notInstalled => const SpotifyNotInstalled(),
        SpotifyRemoteError.unavailable => const PlaybackUnavailable(),
        SpotifyRemoteError.cancelled => const ConnectionCancelled(),
        _ => const ConnectionFailed(),
      };

  Future<void> _playInContext(PlayInContext request) async {
    for (final String contextUri in <String>[
      request.contextUri,
      ?request.alternativeContextUri,
    ]) {
      try {
        await _playContextChecked(request, contextUri);
        return;
      } on SpotifyRemoteException catch (error) {
        if (error.error != SpotifyRemoteError.contextFailed &&
            error.error != SpotifyRemoteError.requestFailed) {
          rethrow;
        }
        if (kDebugMode) {
          debugPrint(
            'Spotify refused the context $contextUri: ${error.message}',
          );
        }
      }
    }
    await _remote.play(request.trackUri);
  }

  /// Turns shuffle off, as Shuffle Songs leaves it on. A refusal is only
  /// logged: the selection plays anyway.
  Future<void> _setShuffleOff() async {
    try {
      await _remote.setShuffle(false);
    } on SpotifyRemoteException catch (error) {
      if (error.error != SpotifyRemoteError.requestFailed) {
        rethrow;
      }
      if (kDebugMode) {
        debugPrint("Spotify didn't turn shuffle off: ${error.message}");
      }
    }
  }

  Future<void> _playShuffled(PlayShuffled request) async {
    await _remote.setShuffle(true);
    _webPlayer?.keepShuffle();
    for (final String uri in <String>[
      request.contextUri,
      ?request.alternativeContextUri,
    ]) {
      try {
        if (await _playShuffledContext(uri)) {
          return;
        }
        if (kDebugMode) {
          debugPrint("Spotify didn't start $uri");
        }
      } on SpotifyRemoteException catch (error) {
        if (error.error != SpotifyRemoteError.contextFailed &&
            error.error != SpotifyRemoteError.requestFailed) {
          rethrow;
        }
        if (kDebugMode) {
          debugPrint('Spotify refused $uri: ${error.message}');
        }
      }
    }
    final String? fallback = request.fallbackTrackUri;
    if (fallback == null) {
      throw const PlayRefused();
    }
    await _remote.play(fallback);
  }

  /// Whether Spotify surely plays the context [uri] with shuffle off.
  Future<bool> _playsInOrder(String uri) async {
    try {
      final PlayerState? player = await _remote.playerState();
      return player != null &&
          player.contextUri == uri &&
          !player.isPaused &&
          player.isShuffling == false;
    } on SpotifyRemoteException catch (error) {
      if (error.error != SpotifyRemoteError.requestFailed) {
        rethrow;
      }
      return false;
    }
  }

  /// Plays [contextUri] and answers whether Spotify started it. Throws the
  /// [SpotifyRemoteException] of a refused context.
  ///
  /// Another track than before, the context when another one played before,
  /// a track that started over, or a paused player that plays now says so at
  /// once. Spotify may also shuffle a context that plays already and let its
  /// track play on. So without any of those, what plays after
  /// [startCheckTimeout] decides: that context, unless shuffle is off.
  Future<bool> _playShuffledContext(String contextUri) {
    final PlayerState? before = _state.value.player;
    bool started(PlayerState player) =>
        player.trackUri != before?.trackUri ||
        (_isSameContext(player.contextUri, contextUri) &&
            !_isSameContext(before?.contextUri, contextUri)) ||
        (before!.isPaused && !player.isPaused) ||
        _startedOver(player, before);
    return _checkStart(
      () => _remote.play(contextUri),
      decide: (PlayerState player) => started(player) ? true : null,
      onTimeout: (PlayerState? player) =>
          player != null &&
          (started(player) ||
              (_isSameContext(player.contextUri, contextUri) &&
                  !player.isPaused &&
                  player.isShuffling != false)),
    );
  }

  /// Whether [a] and [b] name the same context. The liked songs go by more
  /// than one URI.
  static bool _isSameContext(String? a, String b) =>
      a == b ||
      (a != null &&
          SpotifyWebPlayer.isQueueOnly(a) &&
          SpotifyWebPlayer.isQueueOnly(b));

  /// Whether the track of [player] started over since [before], a state of the
  /// same track: it's behind where it would have played on to.
  static bool _startedOver(PlayerState player, PlayerState before) {
    final DateTime now = clock.now();
    return TrackProgress.positionAt(player, now) + restartTolerance <=
        TrackProgress.positionAt(before, now);
  }

  /// Runs [command], watching the player states Spotify reports from before
  /// it, until [decide] answers true (started) or false (not started); null
  /// waits on. If nothing decides within [startCheckTimeout], it reads the
  /// player state once and answers [onTimeout] of it. If it can't tell, or
  /// the connection is lost, it counts as started.
  Future<bool> _checkStart(
    Future<void> Function() command, {
    required bool? Function(PlayerState player) decide,
    required bool Function(PlayerState? player) onTimeout,
  }) async {
    final Completer<bool> started = Completer<bool>();
    void answer(bool value) {
      if (!started.isCompleted) {
        started.complete(value);
      }
    }

    // Listening from before the command, so a state Spotify reports right
    // away isn't missed.
    final StreamSubscription<PlayerState> states = _playerStates.stream.listen((
      PlayerState player,
    ) {
      final bool? decided = decide(player);
      if (decided != null) {
        answer(decided);
      }
    });
    // A lost connection ends the check; playback stays as it is.
    void connectionChanged() {
      if (_state.value.connection == PlaybackConnection.disconnected) {
        answer(true);
      }
    }

    _state.addListener(connectionChanged);
    try {
      await command();
      return await started.future.timeout(
        startCheckTimeout,
        onTimeout: () async {
          try {
            return onTimeout(await _remote.playerState());
          } on SpotifyRemoteException {
            // Can't tell: leave it playing.
            return true;
          }
        },
      );
    } finally {
      if (!_disposed) {
        _state.removeListener(connectionChanged);
      }
      await states.cancel();
    }
  }

  /// Plays [contextUri] from [request]'s index, and checks that Spotify
  /// starts [request]'s track. If it starts another track of the context,
  /// or reports none within [startCheckTimeout], plays the track on its
  /// own. Throws the [SpotifyRemoteException] of a refused context.
  Future<void> _playContextChecked(
    PlayInContext request,
    String contextUri,
  ) async {
    bool matches(PlayerState player) =>
        player.trackUri == request.trackUri ||
        (request.trackName != null && player.trackName == request.trackName);
    // What played before, so a late report of it isn't taken as the start.
    final String? before = _state.value.player?.trackUri;
    final bool ok = await _checkStart(
      () => _remote.playInContext(contextUri, request.index!),
      decide: (PlayerState player) {
        if (matches(player)) {
          return true;
        }
        // Another track of the context: Spotify's index differs.
        if (player.contextUri == contextUri && player.trackUri != before) {
          return false;
        }
        return null;
      },
      onTimeout: (PlayerState? player) => player == null || matches(player),
    );
    if (!ok) {
      await _remote.play(request.trackUri);
    }
  }

  void _onEvent(SpotifyRemoteEvent event) {
    if (_disposed) {
      return;
    }
    switch (event) {
      case SpotifyPlayerStateEvent(:final PlayerState state):
        _setPlayer(state);
      case SpotifyDisconnectedEvent():
        _setConnection(PlaybackConnection.disconnected);
    }
  }

  void _setPlayer(PlayerState player) {
    if (_disposed) {
      return;
    }
    final PlayerState received = player.receivedAt(clock.now());
    _state.value = _state.value.copyWith(player: received);
    _statesSent++;
    _playerStates.add(received);
    if (received.isEpisode) {
      _sendPodcastSpeed();
    }
  }

  void _setConnection(PlaybackConnection connection) {
    if (_disposed) {
      return;
    }
    if (connection != PlaybackConnection.connected) {
      _speedSentFor = null;
    }
    _state.value = _state.value.copyWith(connection: connection);
  }
}

/// A selection in the queue. Its [request] can still change until it is
/// [taken].
class _PendingPlay {
  _PendingPlay(this.request);

  PlayRequest request;
  bool taken = false;

  /// [SpotifyPlayback._queuedCommands] right after it was queued.
  int queuedAt = 0;

  late final Future<void> done;
}

/// Ends a command that was running when [SpotifyPlayback.release] was called.
class _LetGo implements Exception {
  const _LetGo();
}
