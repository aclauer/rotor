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
  ///
  /// The new login may be another account. After a prompt, load again
  /// anything the feature needs from Spotify: items loaded before it may
  /// belong to the login before.
  static Future<bool> ensure(
    BuildContext context, {
    required SpotifyAccount account,
    required Set<String> scopes,
    required String title,
    required String reason,
  }) async =>
      await ask(
        context,
        account: account,
        scopes: scopes,
        title: title,
        reason: reason,
      ) ??
      false;

  /// The same as [ensure], but answers null when the user went back with
  /// MENU, or left before the question showed, and false only for Not Now.
  static Future<bool?> ask(
    BuildContext context, {
    required SpotifyAccount account,
    required Set<String> scopes,
    required String title,
    required String reason,
  }) async {
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    final int session = account.session;
    if (await account.hasPermissions(scopes)) {
      return true;
    }
    // The user may have left the screen that asked meanwhile.
    if (!navigator.mounted || !(route?.isCurrent ?? true)) {
      return null;
    }
    late final ScreenRoute<bool> prompt;
    prompt = ScreenRoute<bool>(
      ListSpec.source(
        title: title,
        source: (_) => PermissionPromptSource(
          account: account,
          session: session,
          scopes: scopes,
          reason: reason,
          onGranted: () {
            if (prompt.isCurrent) {
              navigator.pop(true);
            }
          },
        ),
      ),
    );
    return navigator.push(prompt);
  }
}

/// The rows of the [PermissionPrompt] screen. Any login that succeeds while
/// it's open counts, whether or not it was started here.
class PermissionPromptSource extends ChangeNotifier implements ListSource {
  PermissionPromptSource({
    required this.account,
    required this._session,
    required this.scopes,
    required this.reason,
    required this.onGranted,
  }) : _sawLogin = account.isBusy {
    account.addListener(_accountChanged);
    _checkSession();
  }

  final SpotifyAccount account;

  /// The permissions the feature needs.
  final Set<String> scopes;

  /// Why the feature needs them, for the user.
  final String reason;

  /// Called once a new login has the permissions.
  final VoidCallback onGranted;

  // The login the permissions were last checked for.
  int _session;
  late ListRows _value = _rows();
  bool _disposed = false;

  // Whether a login ran while the screen was open: only its error is shown,
  // not one left from an earlier login.
  bool _sawLogin;
  bool _notGranted = false;

  @override
  ListRows get value => _value;

  @override
  void request(int count) {}

  void _accountChanged() {
    if (account.isBusy) {
      _sawLogin = true;
      _notGranted = false;
    }
    _checkSession();
    _update();
  }

  void _checkSession() {
    if (account.session != _session) {
      _session = account.session;
      if (account.isLoggedIn) {
        unawaited(_checkNewLogin());
      }
    }
  }

  Future<void> _checkNewLogin() async {
    final int session = _session;
    final bool granted = await account.hasPermissions(scopes);
    if (_disposed || session != _session) {
      return;
    }
    if (granted) {
      onGranted();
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
    final String? error = !_sawLogin || account.isBusy
        ? null
        : account.error ??
              (_notGranted ? PermissionPrompt.notGrantedMessage : null);
    return ListRows(
      items: <ListItem>[
        ListItem(
          title: PermissionPrompt.logInAgainTitle,
          // Does nothing while a login runs.
          onSelect: (_) => unawaited(account.logIn()),
        ),
        ListItem(
          title: PermissionPrompt.notNowTitle,
          onSelect: (BuildContext context) => Navigator.of(context).pop(false),
        ),
      ],
      isLoading: account.isBusy,
      // In the note rather than as the list's error, whose one line would
      // cut a long message off.
      note: error == null ? reason : '$error\n\n$reason',
    );
  }

  @override
  void dispose() {
    _disposed = true;
    account.removeListener(_accountChanged);
    super.dispose();
  }
}
