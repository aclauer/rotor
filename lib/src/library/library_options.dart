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
/// For a song or an album, the rows show at once: [GetInfo.title] first,
/// where the highlight starts, then [checkingTitle], which does nothing,
/// while Spotify is asked whether the item is saved, and then [addTitle] or
/// [removeTitle]. The safe row comes first, so a press right after the hold
/// never changes the library. Adding happens at once; removing first asks
/// [confirmRemove], with Cancel first. Once Spotify confirms the change,
/// the row says [addedTitle] or [removedTitle] for [confirmationDuration],
/// and the screen goes back to the list. MENU goes back at any time without
/// changing anything.
///
/// A song also has [upNextTitle], where there is a queue
/// ([RotorSpotify.queue]). It works at once, without waiting for the check,
/// and confirms with [addedToUpNextTitle] the same way.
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

  /// The row that adds a song to what plays next, and its confirmation.
  static const String upNextTitle = 'Add to Up Next';
  static const String addedToUpNextTitle = 'Added to Up Next';

  /// The add or remove row while Spotify is asked whether the item is
  /// saved. Selecting it does nothing.
  static const String checkingTitle = 'Checking…';

  /// The title of the screen that asks before removing an item.
  static const String confirmRemoveTitle = 'Remove from Library?';

  /// Asks before removing an item from the library, as Log Out asks
  /// ([SpotifyMenus.confirmLogOut]): Cancel first, so a stray press of the
  /// center button changes nothing, then [removeTitle], which goes back to
  /// the options and runs [remove]. MENU cancels.
  static ListSpec confirmRemove(VoidCallback remove) => ListSpec(
    title: confirmRemoveTitle,
    items: <ListItem>[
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
    ],
  );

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

  // Whether the song is being added to Up Next or was, or why that failed.
  bool _queueing = false;
  bool _queued = false;
  Object? _queueError;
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
      !_queueing &&
      !_queued &&
      (_stage == _Stage.ready || (_stage == _Stage.failed && !_checkFailed));

  bool get _canQueue =>
      spotify.queue != null && uri.startsWith('spotify:track:');

  /// Adds the song to Up Next. A press while that runs, or once it's done,
  /// does nothing, so the song is added once.
  Future<void> _queue(BuildContext context) async {
    if (_queueing || _queued || _stage == _Stage.changing) {
      return;
    }
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    final int session = spotify.account.session;
    _queueing = true;
    _queueError = null;
    _set(_stage, error: _error);
    Object? failure;
    try {
      await spotify.addToUpNext(uri);
    } on Exception catch (error) {
      failure = error;
    }
    if (session != spotify.account.session) {
      return;
    }
    _queueing = false;
    _queued = failure == null;
    _queueError = failure;
    _set(_stage, error: _error);
    if (_queued) {
      _goBack(navigator, route);
    }
  }

  /// Goes back to where the options were opened, once the confirmation has
  /// shown.
  void _goBack(NavigatorState navigator, ModalRoute<Object?>? route) {
    if (_disposed) {
      return;
    }
    _confirmation = Timer(LibraryOptions.confirmationDuration, () {
      if (!_disposed && (route?.isCurrent ?? false)) {
        navigator.pop();
      }
    });
  }

  /// What selecting the add or remove row does: adds at once, or asks
  /// before removing.
  void _select(BuildContext context) {
    if (!_canChange) {
      return;
    }
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    if (!_saved) {
      unawaited(_change(navigator, route, save: true));
      return;
    }
    unawaited(
      navigator.push(
        ScreenRoute<void>(
          LibraryOptions.confirmRemove(
            () => unawaited(_change(navigator, route, save: false)),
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
    _goBack(navigator, route);
  }

  void _accountChanged() {
    final SpotifyAccount account = spotify.account;
    if (account.session != _session) {
      _queueing = _queued = false;
      _queueError = null;
    }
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
    onSelect: _select,
  );

  static const ListItem _checking = ListItem(
    title: LibraryOptions.checkingTitle,
  );

  /// The [GetInfo] row, if there is one.
  List<ListItem> get _infoRow => <ListItem>[
    if (info case final InfoSubject info) GetInfo.row(info, art: art),
  ];

  /// The rows that don't depend on the check, above the one that does, so
  /// they never move.
  List<ListItem> get _firstRows => <ListItem>[
    ..._infoRow,
    if (_canQueue)
      ListItem(
        title: LibraryOptions.upNextTitle,
        onSelect: (BuildContext context) => unawaited(_queue(context)),
      ),
  ];

  /// [items], with what became of adding the song to Up Next below them.
  ListRows _withQueue(
    List<ListItem> items, {
    bool isLoading = false,
    Object? error,
  }) {
    final bool loads = isLoading || _queueing;
    final Object? shown = loads ? null : _queueError ?? error;
    return ListRows(
      items: items,
      isLoading: loads,
      error: shown,
      errorMessage: shown == null ? null : libraryErrorMessage(shown),
    );
  }

  ListRows _rows() {
    final SpotifyAccount account = spotify.account;
    if (_queued) {
      return const ListRows(
        items: <ListItem>[ListItem(title: LibraryOptions.addedToUpNextTitle)],
      );
    }
    switch (_stage) {
      case _Stage.infoOnly:
        return ListRows(items: _infoRow);
      case _Stage.checking:
        return _withQueue(<ListItem>[..._firstRows, _checking]);
      case _Stage.ready:
        return _withQueue(<ListItem>[..._firstRows, _action]);
      case _Stage.changing:
        return _withQueue(<ListItem>[..._firstRows, _action], isLoading: true);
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
        return _withQueue(
          // A failed change keeps its row, so selecting it tries again.
          // The other rows don't depend on the check, so they stay.
          <ListItem>[..._firstRows, if (!_checkFailed) _action],
          error: error,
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
