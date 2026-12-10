import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/art/item_art.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';

/// The options screen for a song, an album or an artist, opened by holding
/// the center button on its row: for a song or an album, a row that adds
/// it to the library or removes it, then [GetInfo]; for an artist, only
/// [GetInfo]. The art panel shows the item's art, as on its row.
///
/// For a song or an album, the screen first asks Spotify whether the item
/// is saved, then shows [addTitle] or [removeTitle] and, given an info
/// subject, [GetInfo.title]. The center button makes the change; once
/// Spotify confirms it, the row says [addedTitle] or [removedTitle] for
/// [confirmationDuration], and the screen goes back to the list. MENU goes
/// back at any time without changing anything.
///
/// A login without permission to change the library, such as one made
/// before Rotor asked for it, shows [logInAgainTitle] with the reason below
/// it; logging in again asks for every permission, and the screen checks
/// the item again with the new login.
abstract final class LibraryOptions {
  static const String addTitle = 'Add to Library';
  static const String removeTitle = 'Remove from Library';
  static const String addedTitle = 'Added to Library';
  static const String removedTitle = 'Removed from Library';
  static const String logInAgainTitle = 'Log In Again';

  /// Whether the item with Spotify URI [uri] can be saved to the library:
  /// a Spotify song or album, not a local file or an episode.
  static bool canSave(String uri) =>
      uri.startsWith('spotify:track:') || uri.startsWith('spotify:album:');

  /// How long the confirmation shows before the screen goes back.
  static const Duration confirmationDuration = Duration(seconds: 1);

  /// Opens the options for the item with Spotify URI [uri], titled [title],
  /// with [art] in the art panel, over the screen at [context], and a
  /// [GetInfo] row for [info]. Does nothing without a [SpotifyScope].
  static void open(
    BuildContext context, {
    required String uri,
    required String title,
    ItemArt? art,
    InfoSubject? info,
  }) {
    final RotorSpotify? spotify = SpotifyScope.maybeOf(context);
    if (spotify == null) {
      return;
    }
    unawaited(
      Navigator.of(context).push(
        ScreenRoute<void>(
          spec(spotify, uri: uri, title: title, art: art, info: info),
        ),
      ),
    );
  }

  /// The options screen for the item with Spotify URI [uri].
  static ListSpec spec(
    RotorSpotify spotify, {
    required String uri,
    required String title,
    ItemArt? art,
    InfoSubject? info,
  }) => ListSpec.source(
    title: title,
    source: (_) => LibraryOptionsSource(spotify, uri, info: info, art: art),
    art: art,
  );

  /// What a row's [ListItem.onHold] does for the item with Spotify URI
  /// [uri]: opens its options, with the row's [art] and a [GetInfo] row
  /// for [info].
  static void Function(BuildContext context) onHold({
    required String uri,
    required String title,
    ItemArt? art,
    InfoSubject? info,
  }) =>
      (BuildContext context) =>
          open(context, uri: uri, title: title, art: art, info: info);
}

enum _Stage { checking, ready, changing, done, failed, infoOnly }

/// The rows of the [LibraryOptions] screen for the item with Spotify URI
/// [uri].
///
/// An item that can't be saved, such as an artist, has only the
/// [GetInfo] row, and Spotify isn't asked about it.
class LibraryOptionsSource extends ChangeNotifier implements ListSource {
  LibraryOptionsSource(this.spotify, this.uri, {this.info, this.art}) {
    _session = spotify.account.session;
    spotify.account.addListener(_accountChanged);
    if (!LibraryOptions.canSave(uri)) {
      _stage = _Stage.infoOnly;
    }
    _value = _rows();
    if (_stage == _Stage.checking) {
      unawaited(_check());
    }
  }

  final RotorSpotify spotify;

  /// The Spotify URI of the item.
  final String uri;

  /// What the [GetInfo] row describes, or null for no such row.
  final InfoSubject? info;

  /// The item's art, for the [GetInfo] screen's art panel.
  final ItemArt? art;

  late ListRows _value;
  _Stage _stage = _Stage.checking;
  bool _saved = false;
  Object? _error;

  // Whether the error came from checking, so trying again checks again.
  bool _checkFailed = false;
  late int _session;
  Timer? _confirmation;
  bool _disposed = false;

  @override
  ListRows get value => _value;

  @override
  void request(int count) {
    // Only a turn past the last row asks after an error: try again.
    if (_stage == _Stage.failed && _checkFailed) {
      unawaited(_check());
    }
  }

  Future<void> _check() async {
    final int session = _session;
    _set(_Stage.checking);
    try {
      final bool saved = await spotify.isInLibrary(uri);
      if (session == _session) {
        _saved = saved;
        _set(_Stage.ready);
      }
    } on Exception catch (error) {
      if (session == _session) {
        _checkFailed = true;
        _set(_Stage.failed, error: error);
      }
    }
  }

  Future<void> _change(BuildContext context) async {
    if (_stage != _Stage.ready && !(_stage == _Stage.failed && !_checkFailed)) {
      return;
    }
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    final int session = _session;
    final bool save = !_saved;
    _set(_Stage.changing);
    try {
      await spotify.setInLibrary(uri, saved: save);
    } on Exception catch (error) {
      if (session == _session) {
        _checkFailed = false;
        _set(_Stage.failed, error: error);
      }
      return;
    }
    if (session != _session) {
      return;
    }
    _saved = save;
    _set(_Stage.done);
    _confirmation = Timer(LibraryOptions.confirmationDuration, () {
      if (!_disposed && (route?.isCurrent ?? false)) {
        navigator.pop();
      }
    });
  }

  void _accountChanged() {
    final SpotifyAccount account = spotify.account;
    if (account.session != _session && _stage != _Stage.infoOnly) {
      _session = account.session;
      _confirmation?.cancel();
      if (account.isLoggedIn) {
        // A new login, such as after Log In Again: check with it.
        unawaited(_check());
        return;
      }
      _checkFailed = true;
      _set(_Stage.failed, error: const SpotifyNotLoggedIn());
      return;
    }
    _set(_stage, error: _error);
  }

  void _set(_Stage stage, {Object? error}) {
    if (_disposed) {
      return;
    }
    _stage = stage;
    _error = error;
    _value = _rows();
    notifyListeners();
  }

  ListItem get _action => ListItem(
    title: _saved ? LibraryOptions.removeTitle : LibraryOptions.addTitle,
    onSelect: (BuildContext context) => unawaited(_change(context)),
  );

  /// The [GetInfo] row, if there is one.
  List<ListItem> get _infoRow => <ListItem>[
    if (info case final InfoSubject info) GetInfo.row(info, art: art),
  ];

  ListRows _rows() {
    final SpotifyAccount account = spotify.account;
    switch (_stage) {
      case _Stage.infoOnly:
        return ListRows(items: _infoRow);
      case _Stage.checking:
        return ListRows.loading;
      case _Stage.ready:
        return ListRows(items: <ListItem>[_action, ..._infoRow]);
      case _Stage.changing:
        return ListRows(
          items: <ListItem>[_action, ..._infoRow],
          isLoading: true,
        );
      case _Stage.done:
        return ListRows(
          items: <ListItem>[
            ListItem(
              title: _saved
                  ? LibraryOptions.addedTitle
                  : LibraryOptions.removedTitle,
            ),
          ],
        );
      case _Stage.failed:
        final Object error = _error!;
        if (error is SpotifyPermissionMissing) {
          final String? loginError = account.isBusy ? null : account.error;
          return ListRows(
            items: <ListItem>[
              ListItem(
                title: LibraryOptions.logInAgainTitle,
                onSelect: (_) => unawaited(account.logIn()),
              ),
            ],
            isLoading: account.isBusy,
            error: account.isBusy ? null : error,
            errorMessage: account.isBusy
                ? null
                : loginError ?? libraryErrorMessage(error),
          );
        }
        return ListRows(
          // A failed change keeps its row, so selecting it tries again.
          // Get Info doesn't depend on the check, so it stays.
          items: <ListItem>[if (!_checkFailed) _action, ..._infoRow],
          error: error,
          errorMessage: libraryErrorMessage(error),
        );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _confirmation?.cancel();
    spotify.account.removeListener(_accountChanged);
    super.dispose();
  }
}
