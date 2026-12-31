import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/playback/connect_playback.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/playback/rotor_playback.dart';
import 'package:rotor/src/playback/web_player.dart';
import 'package:rotor/src/settings/play_in_rotor.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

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
        PlayInRotor.isOnIn(_settings) && _account.isLoggedIn;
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
/// - **The buttons** go to whatever played last.
/// - **Another device that takes over** from Rotor is followed, and Rotor is
///   in charge again once it plays.
///
/// The web player and what keeps the app running beside the Spotify app
/// exclude each other: [_hold] ends the latter before the player loads, and
/// [_letGo] allows it again after the player is gone.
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
    _subscriptions.add(_rotor.takeovers.listen((_) => _takenOver()));
    _connect.device.addListener(_deviceChanged);
    _playsInRotor.addListener(_modeChanged);
    _modeChanged();
  }

  /// How long to look for a device that plays before a song starts.
  static const Duration lookTimeout = Duration(seconds: 1);

  /// Spotify's device type of a phone. Music on a phone is taken to be in
  /// this phone's Spotify app, which Rotor plays in place of.
  static const String _phone = 'Smartphone';

  final Playback _spotifyApp;
  final Future<void> Function() _releaseSpotifyApp;
  final RotorPlayback _rotor;
  final ConnectPlayback _connect;
  final PlaysInRotor _playsInRotor;
  final Future<void> Function() _hold;
  final void Function() _letGo;

  /// The player in charge.
  Playback _active;

  final ValueNotifier<PlaybackState> _state;
  final StreamController<PlayerState> _playerStates =
      StreamController<PlayerState>.broadcast();
  final StreamController<PlaybackError> _errors =
      StreamController<PlaybackError>.broadcast(sync: true);
  final List<StreamSubscription<void>> _subscriptions =
      <StreamSubscription<void>>[];

  /// The changes of the player in charge, one after the other.
  Future<void> _changes = Future<void>.value();

  // The newest selection, which older ones that haven't started wait for.
  int _selections = 0;
  Future<void> _newest = Future<void>.value();

  @override
  ValueListenable<PlaybackState> get state => _state;

  @override
  Stream<PlayerState> get playerStates => _playerStates.stream;

  @override
  Stream<PlaybackError> get errors => _errors.stream;

  @override
  Future<void> togglePlayPause() => _active.togglePlayPause();

  @override
  Future<void> skipNext() => _active.skipNext();

  @override
  Future<void> skipPrevious() => _active.skipPrevious();

  @override
  Future<void> seek(Duration position) => _active.seek(position);

  /// The Spotify app names a cover by an ID of its own, and the others by
  /// its web address.
  @override
  Future<Uint8List?> fetchImage(String imageRef) =>
      imageRef.startsWith('https://')
      ? _rotor.fetchImage(imageRef)
      : _spotifyApp.fetchImage(imageRef);

  @override
  Future<void> play(PlayRequest request) {
    final int selection = ++_selections;
    if (!_playsInRotor.value && _playsInRotor.checking == null) {
      return _newest = _spotifyApp.play(request);
    }
    return _newest = _play(request, selection);
  }

  Future<void> _play(PlayRequest request, int selection) async {
    await _playsInRotor.checking;
    Playback? player;
    await _change(() async {
      if (selection == _selections) {
        player = await _playerFor(request);
      }
    });
    // Both end once the newest has started, so an older one doesn't open
    // Now Playing too early.
    await (selection == _selections ? player!.play(request) : _newest);
  }

  /// Puts the player for [request] in charge.
  Future<Playback> _playerFor(PlayRequest request) async {
    if (!_playsInRotor.value || PlayInRotor.isEpisode(request)) {
      await _useSpotifyApp();
      return _spotifyApp;
    }
    if (!identical(_active, _rotor) || !_rotor.hasItem) {
      // Read again even when a device is followed: the music may have moved.
      final ConnectSnapshot? elsewhere = await _look();
      if (elsewhere != null &&
          elsewhere.isPlaying &&
          elsewhere.device.canTransfer &&
          elsewhere.device.type != _phone) {
        await _useConnect(elsewhere);
        return _connect;
      }
    }
    await _useRotor();
    return _rotor;
  }

  /// What another device than Rotor has loaded, if any and known in time.
  Future<ConnectSnapshot?> _look() async {
    try {
      final ConnectSnapshot? found = await _connect.read().timeout(lookTimeout);
      return found == null || _isRotor(found) ? null : found;
    } on Object catch (error) {
      debugPrint("Playback: couldn't look for a device: ${error.runtimeType}");
      return null;
    }
  }

  /// Whether [found] is this web player, or an earlier one that Spotify
  /// hasn't noticed is gone.
  bool _isRotor(ConnectSnapshot found) =>
      found.device.id == _rotor.deviceId ||
      (found.device.name == WebViewWebPlayer.deviceName &&
          found.device.type != _phone);

  // Who is in charge.

  Future<void> _change(Future<void> Function() change) {
    final Future<void> done = _changes.then((_) => change());
    // One that fails doesn't stop the next.
    _changes = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  Future<void> _useSpotifyApp() async {
    if (identical(_active, _spotifyApp)) {
      return;
    }
    _connect.stop();
    // The page goes, so the app may be kept running beside Spotify again.
    await _rotor.unload();
    _setActive(_spotifyApp);
    _letGo();
  }

  Future<void> _useRotor() async {
    if (identical(_active, _rotor)) {
      return;
    }
    final bool fromSpotifyApp = identical(_active, _spotifyApp);
    _connect.stop();
    _setActive(_rotor);
    if (fromSpotifyApp) {
      await _hold();
      await _releaseSpotifyApp();
    }
  }

  Future<void> _useConnect(ConnectSnapshot snapshot) async {
    final bool fromSpotifyApp = identical(_active, _spotifyApp);
    _connect.start(snapshot);
    _setActive(_connect);
    if (fromSpotifyApp) {
      await _hold();
      await _releaseSpotifyApp();
    }
  }

  void _setActive(Playback player) {
    _active = player;
    _state.value = player.state.value;
  }

  void _modeChanged() => unawaited(
    _change(() async {
      if (_playsInRotor.value) {
        await _useRotor();
        // Ready before the first song, but nothing waits for it.
        unawaited(_rotor.load());
      } else if (!identical(_active, _spotifyApp)) {
        await _useSpotifyApp();
      }
    }),
  );

  void _stateChanged(Playback player) {
    if (identical(player, _active)) {
      _state.value = player.state.value;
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

  void _takenOver() => unawaited(
    _change(() async {
      if (!identical(_active, _rotor) || _rotor.hasItem) {
        return;
      }
      final ConnectSnapshot? elsewhere = await _look();
      if (elsewhere != null && identical(_active, _rotor) && !_rotor.hasItem) {
        await _useConnect(elsewhere);
      }
    }),
  );
}
