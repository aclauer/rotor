import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/art/item_art.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/permission_prompt.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_library.dart';

/// The options screen for a song, an album or an artist, opened by holding
/// the center button on its row: [GetInfo], and a row that adds it to the
/// library or removes it. An artist in the library is one the user
/// follows. The art panel shows the item's art, as on its row.
///
/// The rows show at once: [GetInfo.title] first, where the highlight
/// starts, then [checkingTitle], which does nothing,
/// while Spotify is asked whether the item is saved, and then [addTitle] or
/// [removeTitle]. The safe row comes first, so a press right after the hold
/// never changes the library. Adding happens at once; removing first asks
/// [confirmRemove], with Cancel first. Once Spotify confirms the change,
/// the row says [addedTitle] or [removedTitle] for [confirmationDuration],
/// and the screen goes back to the list. MENU goes back at any time without
/// changing anything.
///
/// A login without permission to change the library, such as one made
/// before Rotor asked for it, shows [logInAgainTitle] with the reason below
/// it; logging in again asks for every permission, and the screen checks
/// the item again with the new login. Changing an artist needs a permission
/// of its own ([SpotifyLibrary.followModifyScope]), so a login known to lack
/// it is asked for a new one ([PermissionPrompt]) before anything changes.
abstract final class LibraryOptions {
  static const String addTitle = 'Add to Library';
  static const String removeTitle = 'Remove from Library';
  static const String addedTitle = 'Added to Library';
  static const String removedTitle = 'Removed from Library';
  static const String logInAgainTitle = 'Log In Again';

  /// The add or remove row while Spotify is asked whether the item is
  /// saved. Selecting it does nothing.
  static const String checkingTitle = 'Checking…';

  /// The title of the screen that asks before removing an item.
  static const String confirmRemoveTitle = 'Remove from Library?';

  /// Asks before removing an item from the library, as Log Out asks
  /// ([SpotifyMenus.confirmLogOut]): Cancel first, so a stray press of the
  /// center button changes nothing, then [removeTitle], which goes back to
  /// the options and runs [remove]. MENU cancels. A [note] below the rows
  /// says what removing the item does, when that isn't plain from the title.
  static ListSpec confirmRemove(VoidCallback remove, {String? note}) =>
      ListSpec.source(
        title: confirmRemoveTitle,
        source: (_) => StaticListSource(<ListItem>[
          ListItem(
            title: SpotifyMenus.cancelTitle,
            onSelect: (BuildContext context) => Navigator.of(context).pop(),
          ),
          ListItem(
            title: removeTitle,
            onSelect: (BuildContext context) {
              Navigator.of(context).pop();
              remove();
            },
          ),
        ], note: note),
      );

  /// What removing the artist named [name] does in Spotify, for the
  /// question that asks first.
  static String unfollowNote(String name) =>
      "You'll stop following ${name.isEmpty ? 'this artist' : name} "
      'in Spotify.';

  /// Whether the item with Spotify URI [uri] can be saved to the library:
  /// a Spotify song, album or artist, not a local file or an episode.
  static bool canSave(String uri) =>
      uri.startsWith('spotify:track:') ||
      uri.startsWith('spotify:album:') ||
      isArtist(uri);

  /// Whether [uri] is an artist's Spotify URI.
  static bool isArtist(String uri) => uri.startsWith('spotify:artist:');

  /// The title of the [PermissionPrompt] for changing an artist.
  static const String artistPermissionTitle = 'Artists';

  /// Why changing an artist needs a new login, on the [PermissionPrompt].
  static const String artistPermissionReason =
      'Adding and removing artists needs a new Spotify permission. '
      'Log in again to allow it.';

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
/// An item that can't be saved ([LibraryOptions.canSave]) has only the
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

  // Whether the add or remove row can make its change now.
  bool get _canChange =>
      _stage == _Stage.ready || (_stage == _Stage.failed && !_checkFailed);

  /// What selecting the add or remove row does: adds at once, or asks
  /// before removing. For an artist, it first makes sure the login may
  /// change artists.
  Future<void> _select(BuildContext context) async {
    if (!_canChange) {
      return;
    }
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    if (LibraryOptions.isArtist(uri)) {
      final int session = _session;
      final bool allowed = await PermissionPrompt.ensure(
        context,
        account: spotify.account,
        scopes: <String>{SpotifyLibrary.followModifyScope},
        title: LibraryOptions.artistPermissionTitle,
        reason: LibraryOptions.artistPermissionReason,
      );
      // After a new login the item is checked again, as it may be another
      // account: the user chooses again from what that shows.
      if (!allowed ||
          _disposed ||
          session != _session ||
          !_canChange ||
          !(route?.isCurrent ?? true)) {
        return;
      }
    }
    if (!_saved) {
      unawaited(_change(navigator, route, save: true));
      return;
    }
    unawaited(
      navigator.push(
        ScreenRoute<void>(
          LibraryOptions.confirmRemove(
            () => unawaited(_change(navigator, route, save: false)),
            note: LibraryOptions.isArtist(uri)
                ? LibraryOptions.unfollowNote(info?.name ?? '')
                : null,
          ),
        ),
      ),
    );
  }

  /// Adds the item if [save] is true, else removes it, as the user chose.
  /// Does nothing if the item is already that way: its state may have
  /// changed while a confirmation showed, and the change must never be the
  /// opposite of the one confirmed.
  Future<void> _change(
    NavigatorState navigator,
    ModalRoute<Object?>? route, {
    required bool save,
  }) async {
    if (_disposed || !_canChange || _saved == save) {
      return;
    }
    final int session = _session;
    _set(_Stage.changing);
    try {
      await spotify.setInLibrary(uri, saved: save, item: info);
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
    onSelect: (BuildContext context) => unawaited(_select(context)),
  );

  static const ListItem _checking = ListItem(
    title: LibraryOptions.checkingTitle,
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
        return ListRows(items: <ListItem>[..._infoRow, _checking]);
      case _Stage.ready:
        return ListRows(items: <ListItem>[..._infoRow, _action]);
      case _Stage.changing:
        return ListRows(
          items: <ListItem>[..._infoRow, _action],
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
          items: <ListItem>[..._infoRow, if (!_checkFailed) _action],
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
