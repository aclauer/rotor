import 'package:flutter/widgets.dart';

import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';

/// Whether the app is logged in to Spotify, for menus that need a login,
/// and the login they start.
///
/// Call [start] once at startup. Listeners hear about every change.
class SpotifyLoginGate extends ChangeNotifier {
  SpotifyLoginGate(this._auth);

  final SpotifyAuth _auth;

  bool? _loggedIn;
  bool _busy = false;
  String? _error;
  bool _disposed = false;

  /// Whether the app is logged in, or null while the stored login is being
  /// read at startup.
  bool? get isLoggedIn => _loggedIn;

  /// Whether a login is running.
  bool get isBusy => _busy;

  /// Why the last login failed, for the user, or null.
  String? get error => _error;

  /// Reads the stored login.
  Future<void> start() async {
    final bool loggedIn = await _auth.isLoggedIn();
    // A login that finished first wins.
    if (_loggedIn == null) {
      _loggedIn = loggedIn;
      _notify();
    }
  }

  /// Signs in through the system browser session. A failure, such as a
  /// cancelled sign-in, sets [error] instead of throwing. Does nothing while
  /// a login is running.
  Future<void> logIn() async {
    if (_busy) {
      return;
    }
    _busy = true;
    _error = null;
    _notify();
    try {
      await _auth.logIn();
      _loggedIn = true;
    } on SpotifyAuthException catch (error) {
      _error = error.message;
      _loggedIn = await _auth.isLoggedIn();
    }
    _busy = false;
    _notify();
  }

  /// Checks the stored login again, after a Spotify request said it isn't
  /// logged in, such as when Spotify ended the session.
  Future<void> recheck() async {
    final bool loggedIn = await _auth.isLoggedIn();
    if (!_busy && loggedIn != _loggedIn) {
      _loggedIn = loggedIn;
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

/// Provides a [SpotifyLoginGate] to the screens below it.
class SpotifyLoginGateScope extends InheritedWidget {
  const SpotifyLoginGateScope({
    required this.gate,
    required super.child,
    super.key,
  });

  final SpotifyLoginGate gate;

  /// The nearest gate above [context], or null. List sources read it once,
  /// when they're made, and then listen to it themselves, so this doesn't
  /// rebuild [context] when the login changes.
  static SpotifyLoginGate? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SpotifyLoginGateScope>()?.gate;

  @override
  bool updateShouldNotify(SpotifyLoginGateScope oldWidget) =>
      gate != oldWidget.gate;
}

/// A list that needs a Spotify login.
///
/// While logged out, it shows one row, [logInTitle], which starts the
/// login; a failed login shows its message below the row. Once logged in,
/// it shows the rows of the source [whenLoggedIn] makes, and disposes that
/// source if the login ends. With no gate (an app without Spotify), it shows
/// the row, which does nothing.
class LoginGatedListSource extends ChangeNotifier implements ListSource {
  LoginGatedListSource({required this._gate, required this._whenLoggedIn}) {
    _gate?.addListener(_update);
    _update();
  }

  /// The row shown while logged out.
  static const String logInTitle = 'Log in to Spotify';

  final SpotifyLoginGate? _gate;
  final ListSource Function() _whenLoggedIn;

  ListSource? _inner;
  int _requested = 0;
  late ListRows _value;

  @override
  ListRows get value => _value;

  void _update() {
    final SpotifyLoginGate? gate = _gate;
    final bool? loggedIn = gate == null ? false : gate.isLoggedIn;
    if (loggedIn ?? false) {
      if (_inner == null) {
        final ListSource inner = _whenLoggedIn()..addListener(_innerChanged);
        _inner = inner;
        _value = inner.value;
        notifyListeners();
        // Ask the new source for what the screen asked for while logged out.
        if (_requested > 0) {
          inner.request(_requested);
        }
      }
      return;
    }
    _disposeInner();
    if (loggedIn == null) {
      _value = ListRows.loading;
    } else {
      final String? error = gate?.error;
      _value = ListRows(
        items: <ListItem>[
          ListItem(
            title: logInTitle,
            onSelect: gate == null ? null : (_) => gate.logIn(),
          ),
        ],
        error: error,
        errorMessage: error,
      );
    }
    notifyListeners();
  }

  void _innerChanged() {
    _value = _inner!.value;
    notifyListeners();
  }

  void _disposeInner() {
    _inner
      ?..removeListener(_innerChanged)
      ..dispose();
    _inner = null;
  }

  /// Passed on to the logged-in source. While logged out, there's nothing
  /// to load, and a failed login isn't retried by turning past it: only the
  /// center button logs in.
  @override
  void request(int count) {
    _requested = count;
    _inner?.request(count);
  }

  @override
  void dispose() {
    _gate?.removeListener(_update);
    _disposeInner();
    super.dispose();
  }
}
