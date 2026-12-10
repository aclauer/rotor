import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/library/spotify_menus.dart';

/// Loads the first page of Playlists, Liked Songs, Albums and Artists in
/// the background once logged in, so they open at once. Artists are sorted,
/// so they show once every page is in; most people follow fewer artists
/// than fit on one page, so the warmed list is usually whole.
///
/// - It starts [startDelay] after the login, or after startup when the
///   login was stored, so the requests the user makes come first.
/// - It loads one list at a time, only the first page of each, with
///   [CachedList.warm]: a list already opened is skipped, and a failure
///   leaves the list as if it was never asked for.
/// - It only runs while [foreground] is true: going to the background stops
///   it before the next request, and coming back carries on.
/// - It stops for good for this login after a failure, such as a rate
///   limit or no network, so it never adds to the trouble. Logging out
///   stops it, and the cache cancels the page on its way.
class LibraryWarmer {
  LibraryWarmer({
    required this.spotify,
    required this.foreground,
    this.startDelay = defaultStartDelay,
  });

  /// How long after the login it waits, by default.
  static const Duration defaultStartDelay = Duration(seconds: 2);

  /// The lists it loads, in order.
  static final List<CachedList<Object?> Function(RotorSpotify spotify)> lists =
      <CachedList<Object?> Function(RotorSpotify spotify)>[
        (RotorSpotify spotify) => spotify.playlists,
        (RotorSpotify spotify) => spotify.savedTracks,
        (RotorSpotify spotify) => spotify.savedAlbums,
        (RotorSpotify spotify) => spotify.followedArtists,
      ];

  final RotorSpotify spotify;

  /// Whether the app is in the foreground. See [AppForeground].
  final ValueListenable<bool> foreground;

  /// How long after the login it waits before the first request.
  final Duration startDelay;

  SpotifyAccount get _account => spotify.account;

  Timer? _timer;
  bool _running = false;
  int? _doneSession;
  bool _started = false;
  bool _disposed = false;

  /// Starts following the login and [foreground]. Call once.
  void start() {
    assert(!_started, 'LibraryWarmer.start was called twice');
    _started = true;
    _account.addListener(_update);
    foreground.addListener(_update);
    _update();
  }

  bool get _canRun => !_disposed && _account.isLoggedIn && foreground.value;

  void _update() {
    if (!_canRun) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_running || _timer != null || _doneSession == _account.session) {
      return;
    }
    _timer = Timer(startDelay, () {
      _timer = null;
      unawaited(_run());
    });
  }

  Future<void> _run() async {
    final int session = _account.session;
    if (!_canRun || _doneSession == session) {
      return;
    }
    _running = true;
    try {
      for (final CachedList<Object?> Function(RotorSpotify) list in lists) {
        if (!_canRun || _account.session != session) {
          // In the background, or the login changed: [_update] starts
          // again when it can.
          return;
        }
        if (!await list(spotify).warm()) {
          _doneSession = session;
          return;
        }
      }
      _doneSession = session;
    } finally {
      _running = false;
      _update();
    }
  }

  /// Stops for good.
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    if (_started) {
      _account.removeListener(_update);
      foreground.removeListener(_update);
    }
  }
}

/// Whether the app is in the foreground ([AppLifecycleState.resumed]), from
/// Flutter's [AppLifecycleListener]. False until Flutter reports a state.
class AppForeground extends ValueNotifier<bool> {
  AppForeground()
    : super(_isForeground(WidgetsBinding.instance.lifecycleState)) {
    _listener = AppLifecycleListener(
      onStateChange: (AppLifecycleState state) => value = _isForeground(state),
    );
  }

  late final AppLifecycleListener _listener;

  static bool _isForeground(AppLifecycleState? state) =>
      state == AppLifecycleState.resumed;

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }
}
