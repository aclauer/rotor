import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/screens/screen_route.dart';

/// Asks for a new login when a feature needs a Spotify permission (scope)
/// that the current login lacks, such as one made before Rotor asked for it.
///
/// A feature calls [ensure] when the user starts it, with its own words for
/// why it needs the permission. Nothing asks before that, so a login that
/// lacks a permission keeps working for everything else.
abstract final class PermissionPrompt {
  static const String logInAgainTitle = 'Log In Again';
  static const String notNowTitle = 'Not Now';

  /// Shown when the new login still lacks the permission.
  static const String notGrantedMessage = "Spotify didn't allow it";

  /// Whether [account]'s login has every one of [scopes], asking for a new
  /// login if it doesn't: it opens a screen titled [title] that shows
  /// [reason] below [logInAgainTitle] and [notNowTitle].
  ///
  /// Answers true once a new login has the permissions, and false when the
  /// user chose Not Now or MENU. The current login is kept until a new one
  /// succeeds, so a cancelled or failed one changes nothing, and the screen
  /// stays to try again.
  static Future<bool> ensure(
    BuildContext context, {
    required SpotifyAccount account,
    required Set<String> scopes,
    required String title,
    required String reason,
  }) async {
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    if (await account.hasPermissions(scopes)) {
      return true;
    }
    // The user may have left the screen that asked meanwhile.
    if (!navigator.mounted || !(route?.isCurrent ?? true)) {
      return false;
    }
    return await navigator.push(
          ScreenRoute<bool>(
            ListSpec.source(
              title: title,
              source: (_) => PermissionPromptSource(
                account: account,
                scopes: scopes,
                reason: reason,
              ),
            ),
          ),
        ) ??
        false;
  }
}

/// The rows of the [PermissionPrompt] screen.
class PermissionPromptSource extends ChangeNotifier implements ListSource {
  PermissionPromptSource({
    required this.account,
    required this.scopes,
    required this.reason,
  }) : _session = account.session {
    account.addListener(_accountChanged);
  }

  final SpotifyAccount account;

  /// The permissions the feature needs.
  final Set<String> scopes;

  /// Why the feature needs them, for the user.
  final String reason;

  int _session;
  late ListRows _value = _rows();
  bool _disposed = false;

  // Whether a login was started here: only its error is shown, not one left
  // from an earlier login.
  bool _tried = false;
  bool _notGranted = false;

  // The screen, to close once the permissions are there.
  NavigatorState? _navigator;
  ModalRoute<Object?>? _route;

  @override
  ListRows get value => _value;

  @override
  void request(int count) {}

  void _logIn(BuildContext context) {
    if (account.isBusy) {
      return;
    }
    _navigator = Navigator.of(context);
    _route = ModalRoute.of(context);
    _tried = true;
    _notGranted = false;
    unawaited(account.logIn());
  }

  void _accountChanged() {
    if (account.session != _session) {
      _session = account.session;
      if (account.isLoggedIn) {
        unawaited(_checkNewLogin());
      }
    }
    _update();
  }

  Future<void> _checkNewLogin() async {
    final int session = _session;
    final bool granted = await account.hasPermissions(scopes);
    if (_disposed || session != _session) {
      return;
    }
    if (granted) {
      if (_route?.isCurrent ?? false) {
        _navigator?.pop(true);
      }
      return;
    }
    _notGranted = true;
    _update();
  }

  void _update() {
    if (!_disposed) {
      _value = _rows();
      notifyListeners();
    }
  }

  ListRows _rows() {
    final String? error = !_tried || account.isBusy
        ? null
        : account.error ??
              (_notGranted ? PermissionPrompt.notGrantedMessage : null);
    return ListRows(
      items: <ListItem>[
        ListItem(title: PermissionPrompt.logInAgainTitle, onSelect: _logIn),
        ListItem(
          title: PermissionPrompt.notNowTitle,
          onSelect: (BuildContext context) => Navigator.of(context).pop(false),
        ),
      ],
      isLoading: account.isBusy,
      error: error,
      errorMessage: error,
      note: reason,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    account.removeListener(_accountChanged);
    super.dispose();
  }
}
