import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'package:rotor/src/now_playing/track_progress.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/spotify_web_player.dart';
import 'package:rotor/src/playback/web_player.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';

/// [Playback] in Rotor itself: a [WebPlayer] makes the sound, and the Web
/// API ([SpotifyWebPlayer]) chooses what it plays. It never opens the
/// Spotify app.
///
/// The player is loaded from [load] to [unload], or from the first command.
/// When it stops working in between, [_recover] loads it again and, if music
/// was playing, plays on:
///
/// - **The system ended its page.** In the background it loads on the return
///   to the foreground instead, and stays paused.
/// - **Music should be moving and isn't.** Spotify can lose the player's
///   device without saying so.
/// - **It was offline** and nothing plays from the buffer, since Spotify may
///   have dropped the device meanwhile.
/// - **Spotify no longer lists it** when the app comes back to the front
///   after a while, with nothing playing. The page can't tell.
///
/// It does so once. Only after music has played for [provenAfter] may it do
/// so again, so nothing can make it load over and over. A command always
/// loads the player.
///
/// When another device takes over, the last track stays, paused, and
/// [takeovers] tells.
///
/// Only [playChosen] tells that nothing can play here. What Rotor starts by
/// itself, and the buttons, never lead to another player.
class RotorPlayback implements GoesOn {
  RotorPlayback({
    required this._player,
    required this._web,
    required this._devices,
    required this._accessToken,
    required this._loadImage,
    required this._inForeground,
    Future<void> Function()? beforeLoad,
  }) : _beforeLoad = beforeLoad ?? (() async {}) {
    _events = _player.events.listen(_onEvent);
    _foregroundSince = _inForeground.value ? clock.now() : null;
    _inForeground.addListener(_foregroundChanged);
  }

  /// The [SpotifyWebPlayer.timeout] for the one given to this. Nothing else
  /// is tried if it runs out, so it can be patient.
  static const Duration playTimeout = Duration(seconds: 6);

  /// How long a selection may take to show up in the player once Spotify
  /// took it. After that it counts as started anyway.
  static const Duration startTimeout = Duration(seconds: 5);

  /// The same for a whole collection, which isn't sure to play: after it, the
  /// listed tracks do.
  static const Duration collectionTimeout = Duration(seconds: 8);

  /// The same for a selection Spotify didn't answer.
  static const Duration unansweredTimeout = Duration(seconds: 2);

  /// How long another track than the one asked for may show before it counts
  /// as wrong.
  static const Duration wrongAfter = Duration(seconds: 1);

  /// How long to wait before each further try to play on a device Spotify
  /// doesn't know or reach yet, as a new one takes a moment.
  static const List<Duration> deviceRetries = <Duration>[
    Duration(milliseconds: 500),
    Duration(seconds: 1),
    Duration(seconds: 2),
  ];

  /// How long the app has to be away before a player that is silent is
  /// checked on the return, as Spotify drops an idle device after a while.
  static const Duration checksAfter = Duration(seconds: 30);

  /// How long to wait before loading a player that didn't start once more.
  static const Duration reloadDelay = Duration(seconds: 2);

  /// A load that took this long to fail isn't tried again by itself, so a
  /// command doesn't wait for two.
  static const Duration slowLoad = Duration(seconds: 10);

  /// The longest a command waits for the player to load. The player reports
  /// a failure before this.
  static const Duration loadLimit = Duration(minutes: 1);

  /// How long a command waits for the player to be back online, and then for
  /// Spotify to say whether it can be reached.
  static const Duration onlineTimeout = Duration(seconds: 3);

  /// How long music must have played before the player may be loaded again by
  /// itself once more.
  static const Duration provenAfter = Duration(seconds: 30);

  /// How long to wait before asking once more whether the sound is in use.
  static const Duration soundRetry = Duration(seconds: 2);

  /// How long after the music should have moved on it counts as stuck.
  static const Duration stuckAfter = Duration(seconds: 10);

  /// How long after a return to the foreground news still counts as from the
  /// background, as it arrives late.
  static const Duration lateNews = Duration(seconds: 3);

  /// From here on, ⏮ starts the track over instead of going to the one
  /// before.
  static const Duration restartsAfter = Duration(seconds: 3);

  /// How long the player has nothing loaded before that counts as another
  /// device taking over.
  static const Duration takeoverDelay = Duration(seconds: 1);

  /// How long after a command the player's failures are the user's concern.
  static const Duration reportsFailuresFor = Duration(seconds: 10);

  final WebPlayer _player;
  final SpotifyWebPlayer _web;
  final SpotifyDevices _devices;
  final AccessTokenProvider _accessToken;
  final Future<Uint8List?> Function(String url) _loadImage;
  final ValueListenable<bool> _inForeground;

  /// Awaited before the player loads, for what must not run beside it.
  final Future<void> Function() _beforeLoad;

  final ValueNotifier<PlaybackState> _state = ValueNotifier<PlaybackState>(
    const PlaybackState(),
  );
  final StreamController<PlayerState> _playerStates =
      StreamController<PlayerState>.broadcast();
  final StreamController<PlaybackError> _errors =
      StreamController<PlaybackError>.broadcast(sync: true);
  final StreamController<void> _takeovers = StreamController<void>.broadcast();
  late final StreamSubscription<WebPlayerEvent> _events;

  /// Whether the player should be loaded.
  bool _wanted = false;

  /// Changes on every [unload], which drops all that waited before it.
  int _life = 0;

  /// Completes, and is replaced, whenever something [_until] may wait for
  /// changed.
  Completer<void> _change = Completer<void>();

  // Loading.
  bool _isLoading = false;
  int _loads = 0;
  DateTime? _loadedAt;
  Timer? _reloadTimer;
  PlaybackError _loadError = const ConnectionFailed();
  bool _refreshedLogin = false;

  /// Whether the player may be loaded again by itself.
  bool _hasSpare = true;
  Timer? _provenTimer;

  // The loaded page.
  bool _isOffline = false;

  /// Whether Spotify has known the page's device, so if it doesn't any more,
  /// waiting doesn't help.
  bool _wasKnown = false;

  /// Whether Spotify may have dropped the device while it was offline.
  bool _mayBeLost = false;

  /// The track that was loaded when it came back online. Another one after it
  /// can only have come from Spotify.
  String? _trackWhenBack;

  /// Whether the page is taken for lost, so the next command loads another.
  bool _isLost = false;
  int _ends = 0;

  /// What the player last had loaded, and whether it still has.
  WebPlayerState? _last;
  bool _hasItem = false;
  Timer? _takeoverTimer;
  Timer? _stuckTimer;
  DateTime? _stuckAt;
  DateTime? _foregroundSince;
  DateTime? _awaySince;

  /// The check whether Spotify still lists the player, while it runs.
  Future<void>? _checking;

  /// What was last selected, to play on after a new load.
  PlayRequest? _request;

  // The selection to start, with null for what the account last played, the
  // run that starts it, and what it waits to see.
  ({PlayRequest? request, int? presses})? _next;
  int _selection = 0;
  Future<void>? _starting;

  /// A [goOn] whose list hasn't shown yet.
  _GoingOn? _goingOn;
  _Watch? _watch;

  /// The selections sent in this run that a newer one replaced, whose tracks
  /// may still show.
  final List<PlayRequest> _replaced = <PlayRequest>[];

  /// The last selection of [playChosen] that couldn't play here, and why.
  ({int selection, CannotPlay reason})? _gaveUp;

  /// How often the load that runs has failed, and whether the player didn't
  /// get ready the last time even after another try: a second one at once, or
  /// after a slow one, the next load.
  int _failedLoads = 0;
  bool _doesNotLoad = false;

  /// How many loads in a row took too long, and none got ready between.
  int _slowLoads = 0;

  /// Counts what the user pressed.
  int _presses = 0;
  DateTime? _pressedAt;

  /// Whether the last ⏯ paused, until the player reports.
  bool? _pausing;
  bool _disposed = false;

  @override
  ValueListenable<PlaybackState> get state => _state;

  @override
  Stream<PlayerState> get playerStates => _playerStates.stream;

  @override
  Stream<PlaybackError> get errors => _errors.stream;

  /// Tells each time the player loses what it had loaded, such as when
  /// another device takes over.
  Stream<void> get takeovers => _takeovers.stream;

  /// Whether the player has something loaded, playing or paused.
  bool get hasItem => _hasItem;

  /// Whether a selection is starting.
  bool get isStarting => _starting != null;

  /// The device ID Spotify knows the player by now, if any.
  String? get deviceId => _isLost || _isLoading ? null : _player.deviceId;

  /// Loads the player ahead of the first command. Fails silently: the next
  /// command tries again.
  Future<void> load() async {
    _wanted = true;
    final int life = _life;
    _startLoad();
    await _loaded(() => life != _life);
  }

  /// Stops the music, removes the player and forgets what it played. What
  /// was pressed before and still waits does nothing any more.
  Future<void> unload() async {
    _life++;
    _wanted = false;
    _next = null;
    _selection++;
    _forgetPage();
    _isLoading = false;
    _loads++;
    _reloadTimer?.cancel();
    _provenTimer?.cancel();
    _provenTimer = null;
    _hasSpare = true;
    _refreshedLogin = false;
    _last = null;
    _request = null;
    _pausing = null;
    _endGoingOn();
    _state.value = const PlaybackState();
    _changed();
    await _player.unload();
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _inForeground.removeListener(_foregroundChanged);
    await unload();
    await _events.cancel();
    await _playerStates.close();
    await _errors.close();
    await _takeovers.close();
    _state.dispose();
  }

  void _changed() {
    final Completer<void> change = _change;
    _change = Completer<void>();
    change.complete();
  }

  /// Waits until [isDone], checked whenever something changes, for at most
  /// [limit].
  Future<void> _until(bool Function() isDone, Duration limit) async {
    final DateTime end = clock.now().add(limit);
    while (!isDone()) {
      final Duration left = end.difference(clock.now());
      if (left <= Duration.zero) {
        return;
      }
      await _change.future.timeout(left, onTimeout: () {});
    }
  }

  // The commands.

  @override
  Future<void> play(PlayRequest request) {
    _presses++;
    _request = request;
    return _start(request);
  }

  /// Like [play], for what the user chose, but when nothing can play here it
  /// reports no error and answers why, so another player can take it. Null if
  /// it plays, was replaced, or failed in another way. A button pressed since,
  /// such as a pause, makes it a failure like any other.
  Future<CannotPlay?> playChosen(PlayRequest request) async {
    _presses++;
    _request = request;
    final Future<void> started = _start(request, presses: _presses);
    final int selection = _selection;
    await started;
    final ({int selection, CannotPlay reason})? gaveUp = _gaveUp;
    return gaveUp?.selection == selection ? gaveUp!.reason : null;
  }

  /// Reports anew that music plays, where it is by now. The player says when
  /// it stops, so without news it goes on, unless it's offline or Spotify has
  /// lost it.
  void refresh() {
    final PlayerState? player = _state.value.player;
    if (_hasItem &&
        !_isLost &&
        !_isOffline &&
        player != null &&
        !player.isPaused) {
      _state.value = _state.value.copyWith(
        player: player
            .at(_positionOf(player), isPaused: false)
            .receivedAt(clock.now()),
      );
    }
  }

  /// One try, on the player as it is: it's neither loaded nor loaded again,
  /// and nothing is reported.
  ///
  /// Nothing waits for it. When Spotify takes the list after all once the user
  /// has pressed something, it's undone: see [_settleGoingOn].
  @override
  Future<bool> goOn(
    PlayTrackList list, {
    required bool Function() isWanted,
  }) async {
    final String? device = deviceId;
    final int life = _life;
    final int selection = _selection;
    final int presses = _presses;
    bool isStill() =>
        !_disposed &&
        life == _life &&
        selection == _selection &&
        presses == _presses &&
        deviceId == device &&
        isWanted();
    if (device == null ||
        !_hasItem ||
        _starting != null ||
        _checking != null ||
        _goingOn != null ||
        !isStill()) {
      return false;
    }
    final _GoingOn goingOn = _goingOn = _GoingOn(list, _state.value.player);
    WebPlayFailure? failure;
    final bool plays =
        await _web.play(
          list,
          deviceId: device,
          isWanted: isStill,
          onFailure: (WebPlayFailure value) => failure = value,
        ) !=
        null;
    if (plays && life == _life && !goingOn.isReplaced) {
      // What the buttons and a new load go by.
      _request = list;
    }
    if (identical(_goingOn, goingOn)) {
      // It may still show, also when Spotify didn't answer.
      final Duration? left = plays
          ? startTimeout
          : switch (failure) {
              WebPlayFailure.timedOut ||
              WebPlayFailure.unreachable ||
              WebPlayFailure.serverError => unansweredTimeout,
              _ => null,
            };
      if (left == null) {
        _endGoingOn();
      } else {
        goingOn.end = Timer(left, _endGoingOn);
      }
    }
    return plays;
  }

  void _endGoingOn() {
    _goingOn?.end?.cancel();
    _goingOn = null;
  }

  /// Ends a [goOn] once its list shows. What the user pressed since decides:
  /// after a pause, the music pauses again, and after anything else, what
  /// played before the list plays on.
  void _settleGoingOn() {
    final _GoingOn? goingOn = _goingOn;
    final WebPlayerState? state = _last;
    if (goingOn == null || state == null || !_hasItem) {
      return;
    }
    final String uri = goingOn.list.trackUri;
    if (state.uri != uri && state.originalUri != uri) {
      if (_starting == null || (_watch?.shows ?? false)) {
        goingOn.before = _state.value.player;
      }
      return;
    }
    if (state.isPaused || _starting != null) {
      return;
    }
    if (goingOn.isPaused) {
      if (!state.isLoading) {
        _endGoingOn();
      }
      unawaited(_send(_player.pause));
    } else if (goingOn.isReplaced) {
      _endGoingOn();
      final PlayerState? before = goingOn.before;
      unawaited(
        _start(
          before == null ? _request : _requestFrom(before, _positionOf(before)),
        ),
      );
    } else if (!state.isLoading) {
      _endGoingOn();
    }
  }

  /// Whether the phone has no network at all.
  Future<bool> isOffline() => _player.isOffline();

  @override
  Future<void> togglePlayPause() {
    // Decided when it's pressed, from what was pressed last and what the user
    // sees. A selection that is starting counts as playing.
    final bool isPaused =
        _pausing ??
        _goingOn?.isPaused ??
        (_starting == null && (_state.value.player?.isPaused ?? true));
    final bool pauses = !isPaused;
    _pausing = pauses;
    _goingOn?.isPaused = pauses;
    return _press(() async {
      if (pauses) {
        // With nothing loaded any more, it's silent already.
        await _send(_player.pause);
      } else if (!_hasItem || !await _send(_player.resume)) {
        await _playOn();
        _pausing = null;
      }
    }, moves: false);
  }

  @override
  Future<void> skipNext() => _press(() async {
    if (!_hasItem || !await _send(_player.next)) {
      await _playNeighbour(_last?.nextUri);
    }
  });

  @override
  Future<void> skipPrevious() => _press(() async {
    final PlayerState? player = _state.value.player;
    final bool restarts =
        !(_last?.canSkipPrevious ?? true) ||
        (player != null && _positionOf(player) >= restartsAfter);
    if (restarts) {
      await _seekTo(Duration.zero);
    } else if (!_hasItem || !await _send(_player.previous)) {
      await _playNeighbour(_last?.previousUri);
    }
  });

  @override
  Future<void> seek(Duration position) => _press(() => _seekTo(position));

  Future<void> _seekTo(Duration position) async {
    if (_hasItem && await _send(() => _player.seek(position))) {
      return;
    }
    // Nothing is loaded, so nothing plays: ⏯ goes on from there.
    final PlayerState? player = _state.value.player;
    if (player != null && player.hasTrack) {
      _publish(player.pausedAt(TrackProgress.clamp(position, player.duration)));
    }
  }

  @override
  Future<Uint8List?> fetchImage(String imageRef) => _loadImage(imageRef);

  /// Runs [command] after a selection that is still starting, unless the
  /// player was unloaded meanwhile. With [moves], a list that [goOn] sent
  /// isn't wanted any more.
  Future<void> _press(
    Future<void> Function() command, {
    bool moves = true,
  }) async {
    _presses++;
    if (moves) {
      _goingOn?.isReplaced = true;
    }
    final int life = _life;
    await _checking;
    await _starting;
    if (life == _life && !_disposed) {
      _pressedAt = clock.now();
      await command();
    }
  }

  /// Sends [command] to the player, and answers false if it had nothing to
  /// control.
  Future<bool> _send(Future<WebPlayerCommandResult> Function() command) async {
    final int life = _life;
    final WebPlayerCommandResult result = await command();
    if (life != _life) {
      return true;
    }
    if (result == WebPlayerCommandResult.failed) {
      _pausing = null;
      _report(const PlayRefused());
    }
    return result == WebPlayerCommandResult.sent ||
        result == WebPlayerCommandResult.failed;
  }

  /// Plays on from where the music was, or with nothing known, what the
  /// account last played.
  Future<void> _playOn() {
    final PlayerState? player = _state.value.player;
    return _start(
      player == null || !player.hasTrack
          ? null
          : _requestFrom(player, _positionOf(player)),
    );
  }

  /// Plays the track before or after the last one, in the same place.
  Future<void> _playNeighbour(String? uri) async {
    final PlayerState? player = _state.value.player;
    if (uri == null || player == null) {
      _report(const PlayRefused());
      return;
    }
    await _start(_requestFor(uri, player.contextUri));
  }

  // What to send to play on.

  /// The contexts Spotify can start at a track named by its URI.
  static final RegExp _startsAtTrack = RegExp(
    r'^spotify:(album:|playlist:|collection:|user:.*:collection$)',
  );

  /// Plays [player]'s track from [position], or the next one if it had
  /// ended.
  PlayRequest _requestFrom(PlayerState player, Duration position) {
    final String? next = _last?.nextUri;
    final bool hasEnded =
        player.duration > Duration.zero && position >= player.duration;
    return hasEnded && next != null
        ? _requestFor(next, player.contextUri)
        : _requestFor(
            player.trackUri,
            player.contextUri,
            name: player.trackName,
            resumeAt: hasEnded ? Duration.zero : position,
          );
  }

  /// Plays [track], and after it what followed it in what was last selected.
  PlayRequest _requestFor(
    String track,
    String? context, {
    String? name,
    Duration? resumeAt,
  }) {
    final List<String> listed = switch (_request) {
      PlayTrackList(:final List<String> uris) => uris,
      PlayInContext(:final List<String> queueUris) => queueUris,
      PlayShuffled(:final ShuffleQueue? queue) =>
        queue?.uris ?? const <String>[],
      _ => const <String>[],
    };
    final int index = listed.indexOf(track);
    if (context != null && _startsAtTrack.hasMatch(context)) {
      return PlayRequest.inContext(
        contextUri: context,
        trackUri: track,
        // Where the track is in the context isn't known. A place that can't
        // be makes Spotify play the track on its own if it refuses the URI,
        // rather than another track.
        index: -1,
        trackName: name,
        resumeAt: resumeAt,
        queueUris: index < 0 ? const <String>[] : listed,
        queueIndex: index < 0 ? 0 : index,
      );
    }
    return index < 0
        ? PlayRequest.track(track, resumeAt: resumeAt)
        : PlayRequest.trackList(listed, index: index, resumeAt: resumeAt);
  }

  // Starting a selection.

  /// Starts [request], or without one, what the account last played. A newer
  /// selection replaces one that is still starting, and both end once the
  /// newest has started. [presses] is [_presses] when the user chose it, and
  /// null for anything else.
  Future<void> _start(PlayRequest? request, {int? presses}) {
    _next = (request: request, presses: presses);
    _selection++;
    if (request?.startUri == _goingOn?.list.trackUri) {
      _endGoingOn();
    } else {
      _goingOn
        ?..isReplaced = true
        ..isPaused = false
        ..before = null;
    }
    _wanted = true;
    _changed();
    return _starting ??= _startNewest();
  }

  Future<void> _startNewest() async {
    _Tries tries = _Tries();
    PlayRequest? before;
    try {
      while (_next != null) {
        final (:PlayRequest? request, :int? presses) = _next!;
        // Pressing the same again goes on with its tries, so that doesn't make
        // a device that isn't found take longer.
        if (request != before) {
          tries = _Tries();
        }
        before = request;
        final int selection = _selection;
        _pressedAt = clock.now();
        final _Failure? failure = await _tryStart(
          request,
          () => _selection == selection,
          tries,
        );
        if (request is PlayShuffled && failure != null) {
          await _web.undoShuffle();
        }
        if (_selection == selection) {
          _next = null;
          final CannotPlay? reason = failure?.reason;
          if (reason != null && presses == _presses) {
            _gaveUp = (selection: selection, reason: reason);
          } else if (failure != null) {
            _report(failure.error);
          }
        } else if (request != null) {
          _replaced.add(request);
        }
      }
    } finally {
      _replaced.clear();
      _watch = null;
      _starting = null;
      _settleGoingOn();
    }
  }

  /// Starts [request], and answers why it couldn't, or null when it did or
  /// was replaced.
  Future<_Failure?> _tryStart(
    PlayRequest? request,
    bool Function() isWanted,
    _Tries tries,
  ) async {
    final _Watch watch = _watch = _Watch(
      request,
      before: _hasItem ? _last?.uri : null,
      replaced: List<PlayRequest>.of(_replaced),
      onLater: _changed,
    );
    bool wasSent = false;
    while (true) {
      final String? device = await _readyDevice(isWanted);
      if (!isWanted()) {
        return null;
      }
      if (device == null) {
        return _failure(_loadError, isBroken: _doesNotLoad);
      }
      final int ends = _ends;
      bool hasNews() => !isWanted() || _ends != ends || watch.shows;
      watch.sent();
      final WebPlayFailure? failure = await _sendSelection(
        request,
        device,
        // An earlier try may start it while this one is on its way, which
        // would put it back to its beginning. Before the first, a track of the
        // same list only says that the music from before goes on.
        () => isWanted() && !(wasSent && watch.shows),
        watch,
      );
      wasSent = true;
      final bool isDropped =
          failure == WebPlayFailure.deviceNotFound &&
          _wasKnown &&
          !tries.loadedAgain;
      switch (failure) {
        case null:
          _wasKnown = true;
          watch.taken();
          await _until(
            () => hasNews() || watch.isWrong,
            watch.isCollection ? collectionTimeout : startTimeout,
          );
        case WebPlayFailure.unreachable || WebPlayFailure.timedOut:
          // It may have worked all the same.
          await _until(hasNews, unansweredTimeout);
        case WebPlayFailure.deviceNotFound || WebPlayFailure.serverError
            when !isDropped && tries.count < deviceRetries.length:
          await _until(hasNews, tries.wait(deviceRetries[tries.count]));
        case _:
          break;
      }
      if (!isWanted()) {
        return null;
      }
      if (watch.shows) {
        // Spotify knows the device.
        _mayBeLost = false;
        if (watch.isCollection) {
          _web.collectionPlayed(true);
        }
        return null;
      }
      if (_ends != ends) {
        tries.ends++;
        if (!_takeSpare() && tries.ends > 1) {
          return _failure(const ConnectionFailed(), isBroken: true);
        }
        tries.waitEnds = null;
        continue;
      }
      switch (failure) {
        case null when watch.isCollection:
          // Another song plays, or none.
          _web.collectionPlayed(false);
          watch.listedOnly = true;
        case null:
          return null;
        case WebPlayFailure.deviceNotFound || WebPlayFailure.serverError
            when !isDropped && tries.count < deviceRetries.length:
          tries
            ..count += 1
            ..waitEnds = null;
        case WebPlayFailure.deviceNotFound when !tries.loadedAgain:
          // The player says it's ready, but Spotify doesn't know it. The
          // new one may take a moment too.
          debugPrint("Playback: Spotify doesn't know the web player any more");
          tries
            ..loadedAgain = true
            ..count = 0
            ..waitEnds = null;
          _isLost = true;
        case WebPlayFailure.unreachable || WebPlayFailure.timedOut
            when !tries.sentAgain && !await _player.isOffline():
          tries.sentAgain = true;
        case _:
          return _failure(
            SpotifyWebPlayer.errorOf(failure),
            // A new player that Spotify never knows.
            isBroken: failure == WebPlayFailure.deviceNotFound,
          );
      }
    }
  }

  /// The failure for [error]. It means that nothing can play here only when
  /// the phone is offline or the player [isBroken], not when Spotify refuses,
  /// or the network is slow.
  Future<_Failure> _failure(
    PlaybackError error, {
    required bool isBroken,
  }) async => _Failure(
    error,
    error is! ConnectionFailed && error is! PlaybackUnavailable
        ? null
        : await _player.isOffline()
        ? CannotPlay.offline
        : isBroken
        ? CannotPlay.broken
        : null,
  );

  /// Sends [request] to Spotify, and answers why Spotify didn't take it, or
  /// null if it did.
  Future<WebPlayFailure?> _sendSelection(
    PlayRequest? request,
    String device,
    bool Function() isWanted,
    _Watch watch,
  ) async {
    if (request == null) {
      try {
        await _devices.transfer(device, play: true);
        return null;
      } on SpotifyApiNotFound {
        return WebPlayFailure.deviceNotFound;
      } on SpotifyApiFailed catch (error) {
        return error.statusCode >= 500
            ? WebPlayFailure.serverError
            : WebPlayFailure.refused;
      } on Object catch (error) {
        return SpotifyWebPlayer.failureOf(error);
      }
    }
    WebPlayFailure? failure;
    await _web.play(
      request,
      deviceId: device,
      isWanted: isWanted,
      listedOnly: watch.listedOnly,
      onCollection: () => watch.isCollection = true,
      onFailure: (WebPlayFailure value) => failure = value,
    );
    return failure;
  }

  // Loading the player.

  /// The ready player's device ID, loading the player if needed, or null if
  /// it doesn't get ready, for the reason in [_loadError].
  Future<String?> _readyDevice(bool Function() isWanted) async {
    if (deviceId case final String device) {
      return device;
    }
    _setConnection(PlaybackConnection.connecting);
    if (_isOffline) {
      await _until(
        () => !isWanted() || deviceId != null || !_isOffline,
        onlineTimeout,
      );
      if (!isWanted()) {
        return null;
      }
      if (_isOffline) {
        final bool isOnline = await _isOnline();
        if (!isWanted()) {
          return null;
        }
        if (_isOffline && !isOnline) {
          _setConnection(PlaybackConnection.connected);
          _loadError = const ConnectionFailed();
          return null;
        }
        if (_isOffline) {
          // The page missed coming back online, and would wait forever.
          _isOffline = false;
          _isLost = true;
        }
      }
    }
    _startLoad();
    await _loaded(() => !isWanted());
    return deviceId;
  }

  /// Whether Spotify can be reached, whatever it answers.
  Future<bool> _isOnline() async {
    try {
      await _devices.devices().timeout(onlineTimeout);
      return true;
    } on TimeoutException {
      return false;
    } on SpotifyApiUnreachable {
      return false;
    } on SpotifyAuthFailed {
      return false;
    } on Object {
      return true;
    }
  }

  /// Waits until a load that is running has ended, or [isDone]. One that
  /// takes longer than [loadLimit] counts as failed.
  Future<void> _loaded(bool Function() isDone) async {
    await _until(() => !_isLoading || isDone(), loadLimit);
    if (_isLoading && !isDone()) {
      _loads++;
      _reloadTimer?.cancel();
      _loadFailed(const ConnectionFailed(), canRetry: false);
    }
  }

  /// Loads the player unless it's loaded and working, or loading.
  void _startLoad() {
    if (_wanted && deviceId == null && !_isLoading && !_isOffline) {
      _isLoading = true;
      _failedLoads = 0;
      unawaited(_loadPage());
    }
  }

  /// Loads a page in place of the one before. [_isLoading] is true until it's
  /// ready, or has failed for good.
  Future<void> _loadPage() async {
    final int load = ++_loads;
    _reloadTimer?.cancel();
    _publishStopped();
    _forgetPage();
    _loadedAt = clock.now();
    await _beforeLoad();
    if (load != _loads) {
      return;
    }
    // The page before may have reported until now.
    _forgetPage();
    if (!await _player.load(_accessToken) && load == _loads) {
      _loadFailed(const PlaybackUnavailable());
    }
  }

  void _loadFailed(PlaybackError error, {bool canRetry = true}) {
    if (!_isLoading) {
      return;
    }
    _failedLoads++;
    final bool wasQuick =
        canRetry && clock.now().difference(_loadedAt!) < slowLoad;
    // A selection gets its second try even without a spare.
    if (wasQuick &&
        (_takeSpare() || (_starting != null && _failedLoads == 1))) {
      _reloadTimer = Timer(reloadDelay, () => unawaited(_loadPage()));
      return;
    }
    if (!wasQuick && error is ConnectionFailed) {
      _slowLoads++;
    }
    _doesNotLoad = wasQuick ? _failedLoads > 1 : _slowLoads > 1;
    _reloadTimer?.cancel();
    _loadError = error;
    _isLoading = false;
    _setConnection(PlaybackConnection.disconnected);
    _changed();
  }

  Future<void> _loadWithNewToken() async {
    final int load = _loads;
    try {
      await _accessToken(forceRefresh: true);
    } on SpotifyAuthException {
      // Loading again finds out what is wrong.
    }
    if (load == _loads && _isLoading) {
      await _loadPage();
    }
  }

  /// Forgets what belongs to the page: a new one has nothing loaded.
  void _forgetPage() {
    _hasItem = false;
    _isOffline = false;
    _wasKnown = false;
    _mayBeLost = false;
    _isLost = false;
    _takeoverTimer?.cancel();
    _stuckTimer?.cancel();
    _provenTimer?.cancel();
    _provenTimer = null;
  }

  // Recovering.

  bool _takeSpare() {
    final bool had = _hasSpare;
    _hasSpare = false;
    return had;
  }

  /// Loads the player again, as it no longer works. With [playsOn], it then
  /// goes on from where the music was, unless the user pressed anything or
  /// the player was unloaded meanwhile.
  Future<void> _recover({required bool playsOn}) async {
    final PlayerState? player = _state.value.player;
    // A pause that the player didn't get to answer still counts, and a list
    // that is over isn't started again.
    final PlayRequest? request =
        playsOn &&
            _pausing != true &&
            player != null &&
            player.hasTrack &&
            !(_hasEnded(player) && _last?.nextUri == null)
        ? _requestFrom(player, _positionOf(player))
        : null;
    final int presses = _presses;
    final int life = _life;
    _publishStopped();
    _hasItem = false;
    _isLost = true;
    if (!_takeSpare()) {
      debugPrint('Playback: the web player stopped again; it waits');
      _setConnection(PlaybackConnection.disconnected);
      return;
    }
    debugPrint('Playback: loading the web player again');
    _startLoad();
    await _loaded(() => life != _life);
    bool mayPlay() =>
        life == _life &&
        presses == _presses &&
        _starting == null &&
        deviceId != null;
    // Nobody pressed anything, so a call or another app comes first.
    if (request == null || !mayPlay()) {
      return;
    }
    if (await _player.isSoundInUse()) {
      // It may still be the page before, which iOS counts as another app.
      await _until(() => !mayPlay(), soundRetry);
      if (!mayPlay() || await _player.isSoundInUse()) {
        return;
      }
    }
    if (mayPlay()) {
      await _start(request);
    }
  }

  static bool _hasEnded(PlayerState player) =>
      player.duration > Duration.zero && _positionOf(player) >= player.duration;

  /// Expects news from the player by when the track should have ended, or
  /// soon while it loads one. Without any, it's stuck: what was buffered is
  /// over, or never came.
  void _watchForNews() {
    _stuckTimer?.cancel();
    final WebPlayerState? last = _last;
    if (last == null || !_hasItem || last.isPaused || _isOffline) {
      return;
    }
    final Duration wait;
    if (last.isLoading) {
      wait = stuckAfter;
    } else if (last.duration > Duration.zero) {
      final PlayerState player = _state.value.player!;
      wait = player.duration - _positionOf(player) + stuckAfter;
    } else {
      return;
    }
    _stuckAt = clock.now().add(wait);
    _stuckTimer = Timer(wait, _stuck);
  }

  /// No news came in time. If this runs late, the app was suspended: news may
  /// still come, and without any, the music stopped long ago and stays paused.
  void _stuck({bool wasLate = false}) {
    if (_starting != null) {
      return;
    }
    final bool isLate =
        _cameBackJustNow || clock.now().difference(_stuckAt!) >= lateNews;
    if (isLate && !wasLate) {
      _stuckTimer = Timer(lateNews, () => _stuck(wasLate: true));
      return;
    }
    unawaited(_recover(playsOn: !wasLate));
  }

  bool get _cameBackJustNow {
    final DateTime? since = _foregroundSince;
    return since != null && clock.now().difference(since) < lateNews;
  }

  void _foregroundChanged() {
    final bool isFront = _inForeground.value;
    final DateTime now = clock.now();
    final DateTime? awaySince = _awaySince;
    _foregroundSince = isFront ? now : null;
    _awaySince = isFront ? null : now;
    if (isFront && _wanted) {
      _startLoad();
      if (awaySince != null && now.difference(awaySince) >= checksAfter) {
        _checking ??= _checkDevice().whenComplete(() => _checking = null);
      }
    }
  }

  /// Replaces a silent player that Spotify no longer lists, so the next
  /// command doesn't have to find out. It starts no music and moves none from
  /// another device. Without an answer, the player stays.
  Future<void> _checkDevice() async {
    final String? device = deviceId;
    bool isIdle() =>
        device != null &&
        device == deviceId &&
        _starting == null &&
        !(_hasItem && !(_last?.isPaused ?? true));
    if (!isIdle()) {
      return;
    }
    final List<SpotifyDevice> listed;
    try {
      listed = await _devices.devices().timeout(onlineTimeout);
    } on Object {
      return;
    }
    if (isIdle() && !listed.any((SpotifyDevice other) => other.id == device)) {
      debugPrint('Playback: Spotify no longer lists the web player');
      _mayBeLost = true;
      _replaceIfPaused();
    }
  }

  // What the player reports.

  void _onEvent(WebPlayerEvent event) {
    if (!_wanted) {
      return;
    }
    switch (event) {
      case WebPlayerReady():
        _ready();
      case WebPlayerNotReady():
        _isOffline = true;
        _stuckTimer?.cancel();
      case WebPlayerStateChanged(:final WebPlayerState? state):
        _stateChanged(state);
      case WebPlayerFailed(:final WebPlayerError error):
        _failed(error);
      case WebPlayerEnded():
        _ended();
    }
    _changed();
  }

  void _ready() {
    if (_reloadTimer?.isActive ?? false) {
      // It got ready after all.
      _reloadTimer!.cancel();
      _hasSpare = true;
    }
    _refreshedLogin = false;
    _isLoading = false;
    _doesNotLoad = false;
    _slowLoads = 0;
    _setConnection(PlaybackConnection.connected);
    if (_isOffline) {
      _isOffline = false;
      _mayBeLost = true;
      _trackWhenBack = _last?.uri;
      if (!_replaceIfPaused()) {
        _watchForNews();
      }
    }
  }

  /// Replaces a page whose device Spotify may have dropped, while no music
  /// would be cut off, and answers whether it did. In the background, the
  /// return to the foreground loads it.
  bool _replaceIfPaused() {
    if (!_mayBeLost ||
        _isOffline ||
        _starting != null ||
        (_hasItem && !(_last?.isPaused ?? true))) {
      return false;
    }
    if (_inForeground.value) {
      unawaited(_recover(playsOn: false));
    } else {
      _hasItem = false;
      _isLost = true;
    }
    return true;
  }

  void _stateChanged(WebPlayerState? state) {
    _pausing = null;
    if (state == null) {
      if (_hasItem) {
        _hasItem = false;
        _stuckTimer?.cancel();
        _publishStopped();
        _takeoverTimer = Timer(takeoverDelay, _tellTakeover);
      }
      return;
    }
    _takeoverTimer?.cancel();
    _hasItem = true;
    _wasKnown = true;
    _last = state;
    if (!state.isPaused && !state.isLoading) {
      // It works after all, such as when resumed from the lock screen.
      if (_isLost && !_isLoading) {
        _setConnection(PlaybackConnection.connected);
      }
      _isLost = false;
    }
    if (!_isOffline && !state.isLoading && state.uri != _trackWhenBack) {
      _mayBeLost = false;
    }
    _publish(
      PlayerState(
        // The row the user chose has the track asked for, not the version
        // Spotify plays in its place.
        trackUri: state.originalUri ?? state.uri,
        trackName: state.name,
        artistName: state.artists.join(', '),
        albumName: state.albumName,
        imageRef: state.coverUrl?.toString(),
        position: state.position,
        duration: state.duration,
        // The position doesn't move while loading.
        isPaused: state.isPaused || state.isLoading,
        isEpisode: state.type == WebPlayerItemType.episode,
        contextUri: state.contextUri,
        isShuffling: state.isShuffling,
        canSeek: state.canSeek,
      ),
    );
    _watch?.see(state);
    _settleGoingOn();
    if (state.isPaused || state.isLoading) {
      _provenTimer?.cancel();
      _provenTimer = null;
    } else {
      _provenTimer ??= Timer(provenAfter, () => _hasSpare = true);
    }
    if (!_replaceIfPaused()) {
      _watchForNews();
    }
  }

  /// Tells of a takeover, but not while a selection or a [goOn] starts, as it
  /// may be what comes next.
  void _tellTakeover() {
    if (_starting != null || _goingOn != null) {
      _takeoverTimer = Timer(takeoverDelay, _tellTakeover);
    } else {
      _takeovers.add(null);
    }
  }

  void _failed(WebPlayerError error) {
    debugPrint('Playback: the web player failed: ${error.name}');
    switch (error) {
      case WebPlayerError.login:
        // Spotify may have refused a token that only seemed good.
        if (!_refreshedLogin && _isLoading) {
          _refreshedLogin = true;
          unawaited(_loadWithNewToken());
        } else {
          _loadFailed(const LoginNeeded(), canRetry: false);
        }
      case WebPlayerError.account:
        _loadFailed(const PremiumRequired(), canRetry: false);
      case WebPlayerError.start:
        _loadFailed(const ConnectionFailed());
      case WebPlayerError.playback:
        final DateTime? pressedAt = _pressedAt;
        if (pressedAt != null &&
            clock.now().difference(pressedAt) < reportsFailuresFor) {
          _pressedAt = null;
          _report(const PlayRefused());
        }
    }
  }

  void _ended() {
    _ends++;
    final bool wasPlaying = _hasItem && !(_last?.isPaused ?? true);
    final bool endedInFront = _inForeground.value && !_cameBackJustNow;
    _forgetPage();
    if (_isLoading) {
      _loadFailed(const ConnectionFailed());
      return;
    }
    _publishStopped();
    _setConnection(PlaybackConnection.disconnected);
    // A selection that is starting goes on by itself.
    if (_starting == null && _inForeground.value) {
      if (endedInFront) {
        unawaited(_recover(playsOn: wasPlaying));
      } else {
        _startLoad();
      }
    }
  }

  // What the app sees.

  static Duration _positionOf(PlayerState player) =>
      TrackProgress.positionAt(player, clock.now());

  /// Shows the last track paused where it got to.
  void _publishStopped() {
    final PlayerState? player = _state.value.player;
    if (player != null && !player.isPaused) {
      _publish(player.pausedAt(_positionOf(player)));
    }
  }

  void _publish(PlayerState player) {
    final PlayerState received = player.receivedAt(clock.now());
    _state.value = _state.value.copyWith(player: received);
    _playerStates.add(received);
  }

  void _setConnection(PlaybackConnection connection) =>
      _state.value = _state.value.copyWith(connection: connection);

  void _report(PlaybackError error) {
    if (!_errors.isClosed) {
      _errors.add(error);
    }
  }
}

/// Why nothing can play in Rotor now.
enum CannotPlay {
  /// The phone has no network.
  offline,

  /// The player doesn't work, even after it was loaded again.
  broken,
}

/// Why a selection didn't start, and whether anything can.
class _Failure {
  const _Failure(this.error, this.reason);

  final PlaybackError error;

  /// Null when another selection, or the same one later, may play.
  final CannotPlay? reason;
}

/// What was tried to start a selection.
class _Tries {
  /// How many of [RotorPlayback.deviceRetries] were waited for.
  int count = 0;

  /// When the wait that runs, or that a newer selection cut short, ends.
  DateTime? waitEnds;

  /// Whether the player was loaded again for it.
  bool loadedAgain = false;

  /// How often the system ended the page meanwhile.
  int ends = 0;

  /// Whether it was sent once more, as Spotify didn't answer.
  bool sentAgain = false;

  /// What is left of a wait of [time] that starts now, unless it had started.
  Duration wait(Duration time) {
    final DateTime now = clock.now();
    return (waitEnds ??= now.add(time)).difference(now);
  }
}

/// Watches the player's states for a selection that starts.
class _Watch {
  _Watch(
    this.request, {
    required this.before,
    required this.replaced,
    required this.onLater,
  });

  final PlayRequest? request;

  /// The track loaded until now, which may still report.
  final String? before;

  /// Selections sent just before, whose tracks may show for a moment.
  final List<PlayRequest> replaced;

  /// Called when time alone changed [isWrong].
  final void Function() onLater;

  /// Whether what was asked for shows.
  bool shows = false;

  /// Whether Spotify took it as a whole collection.
  bool isCollection = false;

  /// Whether to play only the tracks listed for a collection.
  bool listedOnly = false;

  bool _isTaken = false;

  /// Whether the track asked for reported before Spotify took it, although
  /// it was loaded already: it then starts over.
  bool _reported = false;
  DateTime? _wrongSince;

  /// Whether another track of the collection plays instead, and has for a
  /// while.
  bool get isWrong =>
      _wrongSince != null &&
      clock.now().difference(_wrongSince!) >= RotorPlayback.wrongAfter;

  /// Notes that it's sent, again or for the first time.
  void sent() {
    _isTaken = false;
    isCollection = false;
    _reported = false;
    _wrongSince = null;
  }

  /// Notes that Spotify took it.
  void taken() {
    _isTaken = true;
    shows = shows || _reported;
  }

  void see(WebPlayerState state) {
    // Before Spotify took it, the track loaded until now says nothing.
    if (_asksFor(request, state)) {
      if (_isTaken || state.uri != before) {
        shows = true;
      } else {
        // Of a whole list, any track is what was asked for, so the last one
        // says nothing even then.
        _reported = request is! PlayContext && request is! PlayShuffled;
      }
    }
    final bool looksWrong =
        _isTaken &&
        isCollection &&
        !shows &&
        !state.isLoading &&
        !state.isPaused &&
        state.uri != before &&
        !replaced.any((PlayRequest other) => _asksFor(other, state));
    if (!looksWrong) {
      _wrongSince = null;
    } else if (_wrongSince == null) {
      _wrongSince = clock.now();
      Timer(RotorPlayback.wrongAfter, onLater);
    }
  }

  /// Whether [state] is what [request] asks for.
  static bool _asksFor(PlayRequest? request, WebPlayerState state) {
    bool isTrack(String uri) => state.uri == uri || state.originalUri == uri;
    bool isContext(String uri, [String? other]) =>
        state.contextUri != null &&
        (state.contextUri == uri || state.contextUri == other);
    return switch (request) {
      null => true,
      PlayTrack(:final String uri) => isTrack(uri),
      PlayTrackList(:final String trackUri) => isTrack(trackUri),
      PlayContext(:final String uri) => isContext(uri),
      PlayInContext() =>
        isTrack(request.trackUri) || state.name == request.trackName,
      PlayShuffled() =>
        isContext(request.contextUri, request.alternativeContextUri) ||
            (request.queue?.uris ?? const <String>[]).any(isTrack),
    };
  }
}

/// A [RotorPlayback.goOn], from its start until its list shows.
class _GoingOn {
  _GoingOn(this.list, this.before);

  final PlayTrackList list;

  /// What the user's last ⏯ since asked for. Without one, it counts as
  /// playing.
  bool isPaused = false;

  /// Whether the user has chosen something else or moved since.
  bool isReplaced = false;

  /// What played last before the list, or null until the song chosen since
  /// shows.
  PlayerState? before;

  /// Ends the wait for the list.
  Timer? end;
}
