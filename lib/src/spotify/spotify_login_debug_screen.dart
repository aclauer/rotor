import 'package:flutter/widgets.dart';

import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_library_debug_view.dart';
import 'package:rotor/src/spotify/spotify_profile.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// A bare screen for trying the Spotify login on a phone: Log in, Log out,
/// the user's name and any error. With a [library], it also shows what the
/// library loads once logged in ([SpotifyLibraryDebugView]).
class SpotifyLoginDebugScreen extends StatefulWidget {
  const SpotifyLoginDebugScreen({
    required this.auth,
    required this.loadProfile,
    this.library,
    super.key,
  });

  final SpotifyAuth auth;

  /// Loads the logged-in user, for example with
  /// [SpotifyProfileClient.fetchMe].
  final Future<SpotifyProfile> Function() loadProfile;

  /// Loads the library shown below the login once logged in, if set.
  final SpotifyLibrary? library;

  @override
  State<SpotifyLoginDebugScreen> createState() =>
      _SpotifyLoginDebugScreenState();
}

class _SpotifyLoginDebugScreenState extends State<SpotifyLoginDebugScreen> {
  bool _busy = true;
  bool _loggedIn = false;
  String? _name;
  String? _userId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run(() async {
      if (await widget.auth.isLoggedIn()) {
        await _loadProfile();
      }
    });
  }

  Future<void> _loadProfile() async {
    final SpotifyProfile profile = await widget.loadProfile();
    _loggedIn = true;
    _name = profile.name;
    _userId = profile.id;
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on SpotifyAuthException catch (error) {
      _error = error.message;
    } on Exception catch (error) {
      _error = 'Unexpected error: $error';
    }
    // Reflect what is stored, whatever happened above.
    final bool loggedIn = await widget.auth.isLoggedIn();
    if (!mounted) {
      return;
    }
    setState(() {
      _busy = false;
      _loggedIn = loggedIn;
      if (!loggedIn) {
        _name = null;
        _userId = null;
      }
    });
  }

  void _logIn() => _run(() async {
    await widget.auth.logIn();
    await _loadProfile();
  });

  void _logOut() => _run(widget.auth.logOut);

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final String status;
    if (_busy) {
      status = 'Working...';
    } else if (_loggedIn) {
      status = 'Logged in as ${_name ?? '(unknown)'}';
    } else {
      status = 'Not logged in';
    }
    final SpotifyLibrary? library = widget.library;
    return ColoredBox(
      color: theme.screenBackground,
      child: DefaultTextStyle(
        style: theme.listTextStyle,
        textAlign: TextAlign.center,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: <Widget>[
                Text('Spotify login', style: theme.nowPlayingTitleStyle),
                const SizedBox(height: 16),
                Text(status, key: const Key('spotify-login-status')),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    key: const Key('spotify-login-error'),
                    style: theme.listTextStyle.copyWith(
                      color: const Color(0xFFC62828),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                _DebugButton(
                  label: _loggedIn ? 'Log out' : 'Log in',
                  enabled: !_busy,
                  onTap: _loggedIn ? _logOut : _logIn,
                ),
                if (library != null && _loggedIn && !_busy) ...<Widget>[
                  const SizedBox(height: 24),
                  SpotifyLibraryDebugView(
                    // A new login starts a fresh view.
                    key: ValueKey<String?>(_userId),
                    library: library,
                    userId: _userId,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DebugButton extends StatelessWidget {
  const _DebugButton({
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    return Semantics(
      button: true,
      enabled: enabled,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.5,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: theme.selectionGradient,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 10),
              child: Text(label, style: theme.listSelectedTextStyle),
            ),
          ),
        ),
      ),
    );
  }
}
