import 'package:flutter/foundation.dart';

import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';

/// Whether the app is logged in to Spotify.
enum SpotifyLoginState {
  /// Reading the stored login at startup.
  checking,

  /// No stored login.
  loggedOut,

  /// Logged in. The profile may still be loading, or have failed to load.
  loggedIn,
}

/// The app's Spotify login, for the menus: whether it's logged in, who is,
/// and what went wrong with the last login.
///
/// Call [start] once at startup. Listeners hear about every change.
class SpotifyAccount extends ChangeNotifier {
  SpotifyAccount({required this._auth, required this._loadProfile});

  final SpotifyAuth _auth;
  final Future<SpotifyProfile> Function() _loadProfile;

  SpotifyLoginState _state = SpotifyLoginState.checking;
  SpotifyProfile? _profile;
  bool _busy = false;
  String? _error;
  int _session = 0;
  bool _loadingProfile = false;
  bool _disposed = false;

  /// Whether the app is logged in.
  SpotifyLoginState get state => _state;

  /// Whether [state] is [SpotifyLoginState.loggedIn].
  bool get isLoggedIn => _state == SpotifyLoginState.loggedIn;

  /// The logged-in user, once loaded. Null while logged out, while loading,
  /// or when loading it failed.
  SpotifyProfile? get profile => _profile;

  /// Whether a login or logout is running.
  bool get isBusy => _busy;

  /// Why the last login or logout failed, for the user, or null.
  String? get error => _error;

  /// Changes whenever the login changes: on login, logout, and when a
  /// stored login turns out to have ended. Data loaded for an older session
  /// belongs to another login and must not be shown.
  int get session => _session;

  /// Reads the stored login and, if there is one, loads the profile.
  Future<void> start() async {
    final bool loggedIn = await _auth.isLoggedIn();
    if (_state != SpotifyLoginState.checking) {
      // A login or logout already finished.
      return;
    }
    _set(loggedIn ? SpotifyLoginState.loggedIn : SpotifyLoginState.loggedOut);
    if (loggedIn) {
      await loadProfile();
    }
  }

  /// Signs in through the system browser session. A failure, such as a
  /// cancelled sign-in, sets [error] instead of throwing.
  Future<void> logIn() async {
    if (_busy) {
      return;
    }
    _busy = true;
    _error = null;
    _notify();
    try {
      await _auth.logIn();
      _profile = null;
      _set(SpotifyLoginState.loggedIn, newSession: true);
      _busy = false;
      _notify();
      await loadProfile();
      return;
    } on SpotifyAuthException catch (error) {
      _error = error.message;
    }
    _busy = false;
    await recheck();
    _notify();
  }

  /// Forgets the login.
  Future<void> logOut() async {
    if (_busy) {
      return;
    }
    _busy = true;
    _error = null;
    _notify();
    await _auth.logOut();
    _busy = false;
    _profile = null;
    _set(SpotifyLoginState.loggedOut, newSession: true);
    _notify();
  }

  /// Loads [profile] if it's missing, for example after it failed to load
  /// at startup. Failing leaves it null; the login itself still counts.
  Future<void> loadProfile() async {
    if (!isLoggedIn || _profile != null || _loadingProfile) {
      return;
    }
    final int session = _session;
    _loadingProfile = true;
    try {
      final SpotifyProfile profile = await _loadProfile();
      if (session == _session) {
        _profile = profile;
        _notify();
      }
    } on SpotifyAuthException {
      // Shown as the account without a name; recheck sees a lost login.
      await recheck();
    } on Exception {
      // Leave the profile out; the next [loadProfile] tries again.
    } finally {
      _loadingProfile = false;
    }
  }

  /// Checks the stored login again, after a Spotify request said it isn't
  /// logged in, such as when Spotify ended the session.
  Future<void> recheck() async {
    final bool loggedIn = await _auth.isLoggedIn();
    if (_busy) {
      return;
    }
    if (!loggedIn && _state != SpotifyLoginState.loggedOut) {
      _profile = null;
      _set(SpotifyLoginState.loggedOut, newSession: true);
      _notify();
    }
  }

  void _set(SpotifyLoginState state, {bool newSession = false}) {
    if (newSession) {
      _session++;
    }
    if (state != _state || newSession) {
      _state = state;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
