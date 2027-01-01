import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/playback/connect_playback.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/rotor_playback.dart';
import 'package:rotor/src/playback/web_player.dart';
import 'package:rotor/src/settings/play_in_rotor.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';

/// Whether music plays in Rotor now: the setting is on, and the login has
/// the permissions it needs.
class PlaysInRotor extends ChangeNotifier implements ValueListenable<bool> {
  PlaysInRotor({required this._settings, required this._account}) {
    _settings.addListener(_changed);
    _account.addListener(_changed);
    _changed();
  }

  final RotorSettings _settings;
  final SpotifyAccount _account;
  bool _value = false;
  (bool, int)? _checkedFor;
  Future<void>? _checking;

  @override
  bool get value => _value;

  /// Completes once a check of the permissions that is running has ended,
  /// or null when none is.
  Future<void>? get checking => _checking;

  /// Off while the permissions are read, so a new login, which may be
  /// another account, starts afresh.
  void _changed() {
    final bool isPossible =
        _settings[BoolSetting.playInRotor] && _account.isLoggedIn;
    final (bool, int) now = (isPossible, _account.session);
    if (now == _checkedFor) {
      return;
    }
    _checkedFor = now;
    _set(false);
    if (!isPossible) {
      _checking = null;
      return;
    }
    late final Future<void> check;
    check = _account.hasPermissions(PlayInRotor.scopes).then((bool has) {
      if (identical(_checking, check)) {
        _checking = null;
        _set(has);
      }
    });
    _checking = check;
  }

  void _set(bool value) {
    if (value != _value) {
      _value = value;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _settings.removeListener(_changed);
    _account.removeListener(_changed);
    _checking = null;
    super.dispose();
  }
}

/// The app's [Playback]: passes everything to the one player in charge.
///
/// While [_playsInRotor] is false, that is always the Spotify app
/// ([_spotifyApp]), and nothing else is ever used. While it's true:
///
/// - **Songs** play in Rotor, or on another device that is playing already,
///   such as a speaker, where they stay. A device that takes no commands
///   can't be given a song, so Rotor plays it.
/// - **Episodes** play in the Spotify app, which can change their speed.
/// - **What Rotor can't play,** as it's offline or its player doesn't work,
///   plays in the Spotify app too, which may have it downloaded. The next
///   selection tries Rotor again, unless Spotify still can't be reached.
/// - **The buttons** go to whatever played last.
/// - **Another device** that takes over from Rotor, or plays already when
///   this starts, is followed, and Rotor is in charge again once it plays.
///
/// The web player and what keeps the app running beside the Spotify app
/// exclude each other: [_hold] ends the latter before the player loads, and
/// [_letGo] allows it again after the player is gone.
///
/// The player in charge only changes in [_change], one change after the
/// other, and a selection is handed to its player there too. So a change
/// that comes later, such as a logout, always finds the selection started
/// and ends it, rather than the other way around.
class PlaybackSwitch implements Playback {
  PlaybackSwitch({
    required this._spotifyApp,
    required this._releaseSpotifyApp,
    required this._rotor,
    required this._connect,
    required this._playsInRotor,
    required this._hold,
    required this._letGo,
  }) : _active = _spotifyApp,
       _state = ValueNotifier<PlaybackState>(_spotifyApp.state.value) {
    for (final Playback player in <Playback>[_spotifyApp, _rotor, _connect]) {
      player.state.addListener(() => _stateChanged(player));
      _subscriptions
        ..add(
          player.playerStates.listen((PlayerState state) {
            if (identical(player, _active)) {
              _playerStates.add(state);
            }
          }),
        )
        ..add(
          player.errors.listen((PlaybackError error) {
            if (identical(player, _active)) {
              _errors.add(error);
            }
          }),
        );
    }
    _subscriptions.add(_rotor.takeovers.listen((_) => unawaited(_takenOver())));
    _connect.device.addListener(_deviceChanged);
    _playsInRotor.addListener(_modeChanged);
    _modeChanged();
  }

  /// How long to look for a device that plays before a song starts.
  static const Duration lookTimeout = Duration(seconds: 1);

  /// When to look for the device that took over from Rotor, each after the
  /// one before. Spotify may name it late.
  static const List<Duration> takeoverLooks = <Duration>[
    Duration.zero,
    Duration(seconds: 2),
    Duration(seconds: 4),
  ];

  /// How long to wait for the keepalive and the Live Activity to end. If iOS
  /// doesn't answer by then, music goes first.
  static const Duration holdTimeout = Duration(seconds: 2);

  /// Spotify's device type of a phone. Music on a phone is taken to be in
  /// this phone's Spotify app, which Rotor plays in place of.
  static const String _phone = 'Smartphone';

  final Playback _spotifyApp;
  final void Function() _releaseSpotifyApp;
  final RotorPlayback _rotor;
  final ConnectPlayback _connect;
  final PlaysInRotor _playsInRotor;
  final Future<void> Function() _hold;
  final void Function() _letGo;

  /// The player in charge.
  Playback _active;

  /// The last track of a player that just took over for a selection. It isn't
  /// shown, as the selection is what plays next.
  PlayerState? _outdated;

  final ValueNotifier<PlaybackState> _state;
  final StreamController<PlayerState> _playerStates =
      StreamController<PlayerState>.broadcast();
  final StreamController<PlaybackError> _errors =
      StreamController<PlaybackError>.broadcast(sync: true);
  final List<StreamSubscription<void>> _subscriptions =
      <StreamSubscription<void>>[];

  /// The changes of the player in charge, one after the other, and how many
  /// haven't ended.
  Future<void> _changes = Future<void>.value();
  int _changing = 0;

  /// Whether the Spotify app is in charge because Rotor couldn't play.
  bool _stoodIn = false;

  // The newest selection, which older ones that haven't started wait for.
  int _selections = 0;
  Future<void> _newest = Future<void>.value();

  @override
  ValueListenable<PlaybackState> get state => _state;

  @override
  Stream<PlayerState> get playerStates => _playerStates.stream;

  @override
  Stream<PlaybackError> get errors => _errors.stream;

  // The buttons.

  @override
  Future<void> togglePlayPause() =>
      _press((Playback player) => player.togglePlayPause());

  @override
  Future<void> skipNext() => _press((Playback player) => player.skipNext());

  @override
  Future<void> skipPrevious() =>
      _press((Playback player) => player.skipPrevious());

  @override
  Future<void> seek(Duration position) =>
      _press((Playback player) => player.seek(position));

  /// Gives [command] to the player in charge, once it's settled which that
  /// is. If that turns out to be the Spotify app instead, such as after a
  /// logout, the press is dropped: it wasn't meant to open Spotify.
  Future<void> _press(Future<void> Function(Playback player) command) async {
    final bool fromSpotifyApp = identical(_active, _spotifyApp);
    if (_changing == 0) {
      return command(_active);
    }
    while (_changing > 0) {
      await _changes;
    }
    if (fromSpotifyApp || !identical(_active, _spotifyApp)) {
      await command(_active);
    }
  }

  /// The Spotify app names a cover by an ID of its own, and the others by
  /// its web address.
  @override
  Future<Uint8List?> fetchImage(String imageRef) =>
      imageRef.startsWith('https://')
      ? _rotor.fetchImage(imageRef)
      : _spotifyApp.fetchImage(imageRef);

  // Selections.

  @override
  Future<void> play(PlayRequest request) {
    final int selection = ++_selections;
    if (!_playsInRotor.value &&
        _playsInRotor.checking == null &&
        _changing == 0) {
      return _newest = _spotifyApp.play(request);
    }
    return _newest = _play(request, selection);
  }

  Future<void> _play(PlayRequest request, int selection) async {
    await _playsInRotor.checking;
    final bool playedInRotor = _playsInRotor.value;
    Future<void>? played;
    await _change(() async {
      // Logged out or turned off since: that ends the selection, rather than
      // opening Spotify for it.
      bool isWanted() =>
          selection == _selections && playedInRotor == _playsInRotor.value;
      if (!isWanted()) {
        return;
      }
      final Playback player = await _playerFor(request);
      if (isWanted()) {
        played = player.play(request);
      }
    });
    if (played != null) {
      await played;
    }
    if (selection != _selections) {
      // Ends once the newest has started, so it doesn't open Now Playing too
      // early.
      await _newest;
    }
  }

  /// Plays [request] in the Spotify app, as Rotor can't, unless something
  /// newer came meanwhile.
  Future<void> playInstead(PlayRequest request) async {
    final int selection = _selections;
    Future<void>? played;
    await _change(() async {
      if (selection == _selections &&
          _playsInRotor.value &&
          identical(_active, _rotor)) {
        debugPrint("Playback: Rotor can't play it, so the Spotify app does");
        await _useSpotifyApp(forSelection: true);
        _stoodIn = true;
        played = _spotifyApp.play(request);
      }
    });
    await played;
  }

  /// Puts the player for [request] in charge.
  Future<Playback> _playerFor(PlayRequest request) async {
    if (!_playsInRotor.value || PlayInRotor.isEpisode(request)) {
      await _useSpotifyApp(forSelection: true);
      return _spotifyApp;
    }
    if (!identical(_active, _rotor) || !_rotor.hasItem) {
      // Look again even when a device is followed: the music may have moved.
      final (:bool isKnown, :ConnectSnapshot? found) = await _look();
      if (found != null && found.isPlaying && _takesSongs(found.device)) {
        await _useConnect(found);
        return _connect;
      }
      final SpotifyDevice? followed = _connect.device.value;
      if (!isKnown && _stoodIn && identical(_active, _spotifyApp)) {
        // Still out of reach.
        return _spotifyApp;
      }
      if (!isKnown &&
          identical(_active, _connect) &&
          followed != null &&
          _takesSongs(followed) &&
          _connect.state.value.player?.isPaused == false) {
        // Without an answer, the last one still holds.
        return _connect;
      }
    }
    await _useRotor(forSelection: true);
    return _rotor;
  }

  static bool _takesSongs(SpotifyDevice device) =>
      device.canTransfer && device.type != _phone;

  /// Looks for what another device than Rotor has loaded. [isKnown] is false
  /// when Spotify didn't say in time.
  Future<({bool isKnown, ConnectSnapshot? found})> _look() async {
    try {
      final ConnectSnapshot? found = await _connect.read().timeout(lookTimeout);
      return (
        isKnown: true,
        found: found == null || _isRotor(found.device) ? null : found,
      );
    } on Object catch (error) {
      debugPrint("Playback: couldn't look for a device: ${error.runtimeType}");
      return (isKnown: false, found: null);
    }
  }

  /// Whether [device] is this web player, or an earlier one that Spotify
  /// hasn't noticed is gone.
  bool _isRotor(SpotifyDevice device) =>
      device.id == _rotor.deviceId && device.id != null ||
      (device.name == WebViewWebPlayer.deviceName && device.type != _phone);

  // Who is in charge.

  Future<void> _change(Future<void> Function() change) {
    _changing++;
    final Future<void> done = _changes
        .then((_) => change())
        .whenComplete(() => _changing--);
    // One that fails doesn't stop the next.
    _changes = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  Future<void> _useSpotifyApp({bool forSelection = false}) async {
    if (identical(_active, _spotifyApp)) {
      return;
    }
    // First, so nothing more goes to the players that end.
    _setActive(_spotifyApp, forSelection: forSelection);
    _connect.stop();
    await _rotor.unload();
    // The page is gone, so the app may be kept running beside Spotify again.
    _letGo();
  }

  Future<void> _useRotor({bool forSelection = false}) async {
    if (identical(_active, _rotor)) {
      return;
    }
    final bool fromSpotifyApp = identical(_active, _spotifyApp);
    _setActive(_rotor, forSelection: forSelection);
    _connect.stop();
    if (fromSpotifyApp) {
      await _leaveSpotifyApp();
    }
  }

  Future<void> _useConnect(ConnectSnapshot snapshot) async {
    final bool fromSpotifyApp = identical(_active, _spotifyApp);
    _connect.start(snapshot);
    _setActive(_connect);
    if (fromSpotifyApp) {
      await _leaveSpotifyApp();
    }
  }

  Future<void> _leaveSpotifyApp() async {
    _releaseSpotifyApp();
    await _hold().timeout(holdTimeout, onTimeout: () {});
  }

  void _setActive(Playback player, {bool forSelection = false}) {
    _active = player;
    _stoodIn = false;
    debugPrint(
      identical(player, _rotor)
          ? 'Playback: Rotor is in charge'
          : identical(player, _connect)
          ? 'Playback: another device is in charge'
          : 'Playback: the Spotify app is in charge',
    );
    _outdated = forSelection ? player.state.value.player : null;
    _show();
  }

  void _show() {
    final PlaybackState now = _active.state.value;
    if (_outdated != null && identical(now.player, _outdated)) {
      _state.value = PlaybackState(connection: now.connection);
    } else {
      _outdated = null;
      _state.value = now;
    }
  }

  void _modeChanged() => unawaited(
    _change(() async {
      if (!_playsInRotor.value) {
        await _useSpotifyApp();
        return;
      }
      await _useRotor();
      // Ready before the first song, but nothing waits for it.
      unawaited(_rotor.load());
      await _followAnother();
    }),
  );

  void _stateChanged(Playback player) {
    if (identical(player, _active)) {
      _show();
    } else if (identical(player, _rotor) &&
        identical(_active, _connect) &&
        _rotor.hasItem) {
      // The music moved to Rotor.
      unawaited(_change(_backToRotor));
    }
  }

  void _deviceChanged() {
    if (identical(_active, _connect) && _connect.device.value == null) {
      // Nothing is loaded anywhere, so Rotor plays next.
      unawaited(_change(_backToRotor));
    }
  }

  Future<void> _backToRotor() async {
    if (identical(_active, _connect) &&
        (_rotor.hasItem || _connect.device.value == null)) {
      await _useRotor();
    }
  }

  /// Whether Rotor is in charge with nothing loaded or starting.
  bool get _rotorHasNothing =>
      _playsInRotor.value &&
      identical(_active, _rotor) &&
      !_rotor.hasItem &&
      !_rotor.isStarting;

  Future<void> _takenOver() async {
    for (final Duration wait in takeoverLooks) {
      await Future<void>.delayed(wait);
      if (!_rotorHasNothing) {
        return;
      }
      await _change(() => _followAnother(evenPaused: true));
    }
  }

  /// Puts another device in charge if it plays, or with [evenPaused], has
  /// something loaded, while Rotor has nothing. Then ⏯ is its button, and
  /// doesn't take its music.
  Future<void> _followAnother({bool evenPaused = false}) async {
    if (!_rotorHasNothing) {
      return;
    }
    final ConnectSnapshot? found = (await _look()).found;
    if (found != null && (found.isPlaying || evenPaused) && _rotorHasNothing) {
      await _useConnect(found);
    }
  }
}
