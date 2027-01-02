import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:rotor/src/art/item_art.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/permission_prompt.dart';
import 'package:rotor/src/library/shuffle_list.dart';
import 'package:rotor/src/library/song_artist_row.dart';
import 'package:rotor/src/library/song_links.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_menu.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_retry.dart';

/// The options screen for a song, an album or an artist, opened by holding
/// the center button on its row: [GetInfo], and a row that adds it to the
/// library or removes it. An artist in the library is one the user
/// follows. A song also has rows that lead to its album and artists
/// ([SongLinks]), and one that adds or removes its artist
/// ([SongArtistRow]). An artist or an album also has a row that shuffles it
/// ([ShuffleList]), after [GetInfo]; a playlist has only that row. The art
/// panel shows the item's art, as on its row.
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
/// A song also has [upNextTitle], where there is a queue
/// ([RotorSpotify.queue]). It works at once, without waiting for the check,
/// and confirms with [addedToUpNextTitle] the same way.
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

  /// The row that adds a song to what plays next, and its confirmation.
  static const String upNextTitle = 'Add to Up Next';
  static const String addedToUpNextTitle = 'Added to Up Next';

  /// The add or remove row while Spotify is asked whether the item is
  /// saved. Selecting it does nothing.
  static const String checkingTitle = 'Checking…';

  /// The add or remove row after that failed. Selecting it asks again.
  static const String tryAgainTitle = 'Try Again';

  /// The title of the screen that asks before removing an item.
  static const String confirmRemoveTitle = 'Remove from Library?';

  /// Asks before removing an item from the library, as Log Out asks
  /// ([SpotifyMenus.confirmLogOut]): Cancel first, so a stray press of the
  /// center button changes nothing, then [action], which goes back to
  /// the options and runs [remove]. MENU cancels. A [note] below the rows
  /// says what removing the item does, when that isn't plain from the title.
  static ListSpec confirmRemove(
    VoidCallback remove, {
    String title = confirmRemoveTitle,
    String action = removeTitle,
    String? note,
  }) => ListSpec.source(
    title: title,
    source: (_) => StaticListSource(<ListItem>[
      ListItem(
        title: SpotifyMenus.cancelTitle,
        onSelect: (BuildContext context) => Navigator.of(context).pop(),
      ),
      ListItem(
        title: action,
        onSelect: (BuildContext context) {
          Navigator.of(context).pop();
          remove();
        },
      ),
    ], note: note),
  );

  /// Whether the login may add and remove artists, asking for a new one if
  /// it doesn't ([PermissionPrompt]). False after a new login too: it may be
  /// another account, so what the screen shows has to be checked again.
  static Future<bool> mayChangeArtists(
    BuildContext context,
    RotorSpotify spotify,
  ) async {
    final int session = spotify.account.session;
    return await PermissionPrompt.ensure(
          context,
          account: spotify.account,
          scopes: <String>{SpotifyLibrary.followModifyScope},
          title: artistPermissionTitle,
          reason: artistPermissionReason,
        ) &&
        session == spotify.account.session;
  }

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
  /// [GetInfo] row for [info]. [openedFrom] is the Spotify URI of the album
  /// or artist whose songs that screen lists, if any: a song's options don't
  /// lead back to it. Does nothing without a [SpotifyScope].
  static void open(
    BuildContext context, {
    required String uri,
    required String title,
    ItemArt? art,
    InfoSubject? info,
    String? openedFrom,
  }) {
    final RotorSpotify? spotify = SpotifyScope.maybeOf(context);
    if (spotify == null) {
      return;
    }
    unawaited(
      Navigator.of(context).push(
        ScreenRoute<void>(
          spec(
            spotify,
            uri: uri,
            title: title,
            art: art,
            info: info,
            openedFrom: openedFrom,
          ),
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
    String? openedFrom,
  }) => ListSpec.source(
    title: title,
    source: (_) => LibraryOptionsSource(
      spotify,
      uri,
      info: info,
      art: art,
      openedFrom: openedFrom,
    ),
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
    String? openedFrom,
  }) =>
      (BuildContext context) => open(
        context,
        uri: uri,
        title: title,
        art: art,
        info: info,
        openedFrom: openedFrom,
      );
}

enum _Stage { checking, ready, changing, done, failed, infoOnly }

/// The rows of the [LibraryOptions] screen for the item with Spotify URI
/// [uri].
///
/// An item that can't be saved ([LibraryOptions.canSave]), such as a
/// playlist, has no row for that, and Spotify isn't asked about it.
class LibraryOptionsSource extends ChangeNotifier implements ListSource {
  LibraryOptionsSource(
    this.spotify,
    this.uri, {
    this.info,
    this.art,
    this.openedFrom,
  }) {
    _session = spotify.account.session;
    spotify.account.addListener(_accountChanged);
    if (!LibraryOptions.canSave(uri)) {
      _stage = _Stage.infoOnly;
    }
    if (info case SongInfo(:final SpotifyTrack track)) {
      _artist = SongArtistRow(
        spotify,
        track,
        onStart: _artistStarts,
        openedFrom: openedFrom,
      )..addListener(_artistChanged);
    }
    _value = _rows();
    if (_stage == _Stage.checking) {
      unawaited(_check());
    }
  }

  // The row for a song's artist, or null for another item.
  SongArtistRow? _artist;

  // The messages from before don't stay, nor hide a new one.
  void _artistStarts() {
    _linkError = _queueError = null;
    if (_stage == _Stage.failed && !_checkFailed) {
      _stage = _Stage.ready;
      _error = null;
    }
  }

  void _artistChanged() => _set(_stage, error: _error);

  final RotorSpotify spotify;

  /// The Spotify URI of the item.
  final String uri;

  /// What the [GetInfo] row describes, or null for no such row.
  final InfoSubject? info;

  /// The item's art, for the [GetInfo] screen's art panel.
  final ItemArt? art;

  /// The Spotify URI of the album or artist the options were opened from.
  final String? openedFrom;

  // Whether the song's album or artists are being looked up, or why that
  // failed.
  bool _linking = false;
  Object? _linkError;

  // Whether a shuffle of the item is starting.
  bool _shuffling = false;

  late ListRows _value;
  _Stage _stage = _Stage.checking;
  bool _saved = false;
  Object? _error;

  // What the row says once a change is done.
  String _doneTitle = '';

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
    // Only a turn past the last row asks after an error: try again. Without
    // one showing, such as during a change, the screen asks by itself.
    if (_value.error != null) {
      _retry();
    }
  }

  // When the song's check failed.
  DateTime? _failedAt;

  // Shows "Loading…" after a press that has to wait, so it doesn't seem lost.
  Timer? _brief;

  /// Whether Spotify asked Rotor to wait and the wait isn't over. It's about
  /// every request, so either check's failure holds both back.
  bool get _mustWait {
    bool waits(Object? error, DateTime? failedAt) =>
        error != null &&
        failedAt != null &&
        asksToWait(error) &&
        spotify.clock().difference(failedAt) < CachedList.waitAfter(error);
    return (_checkFailed && waits(_error, _failedAt)) ||
        waits(_artist?.findError, _artist?.failedAt);
  }

  /// Checks again whatever couldn't be checked, unless Spotify asked to wait
  /// first.
  void _retry() {
    if (_mustWait) {
      _brief?.cancel();
      _brief = Timer(RetryOffer.briefly, () {
        _brief = null;
        _set(_stage, error: _error);
      });
      _set(_stage, error: _error);
      return;
    }
    if (_stage == _Stage.failed && _checkFailed) {
      unawaited(_check());
    }
    _artist?.retry();
  }

  Future<void> _check() async {
    final int session = _session;
    _linkError = _queueError = null;
    _set(_Stage.checking);
    try {
      final bool saved = await spotify.isInLibrary(uri);
      if (session == _session && _stage == _Stage.checking) {
        _saved = saved;
        _set(_Stage.ready);
      }
    } on Exception catch (error) {
      if (session == _session && _stage == _Stage.checking) {
        _checkFailed = true;
        _failedAt = spotify.clock();
        _set(_Stage.failed, error: error);
      }
    }
  }

  // Whether the add or remove row can make its change now.
  bool get _canChange =>
      !_shuffling &&
      !_queueing &&
      !_queued &&
      !(_artist?.isChanging ?? false) &&
      (_stage == _Stage.ready || (_stage == _Stage.failed && !_checkFailed));

  bool get _canShuffle =>
      ShuffleList.canShuffle(uri) &&
      spotify.account.isLoggedIn &&
      switch (info) {
        AlbumInfo(album: SpotifyAlbum(:final int totalTracks)) =>
          totalTracks > 1,
        _ => true,
      };

  /// Shuffles the item, with Now Playing in place of the options, so MENU
  /// goes back to where they were opened. It does nothing while the library
  /// changes, so that shows how it ends, and no change starts meanwhile.
  Future<void> _shuffle(BuildContext context) async {
    if (_shuffling || !_canLeave) {
      return;
    }
    _shuffling = true;
    try {
      await playAndOpenNowPlaying(
        context,
        PlayRequest.shuffle(uri),
        closesScreen: true,
      );
    } finally {
      _shuffling = false;
    }
  }

  bool get _canQueue =>
      spotify.queue != null && uri.startsWith('spotify:track:');

  /// Adds the song to Up Next. A press while that runs, or once it's done,
  /// does nothing, so the song is added once.
  Future<void> _queue(BuildContext context) async {
    if (!_canLeave) {
      return;
    }
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    final int session = spotify.account.session;
    _queueing = true;
    _queueError = _linkError = null;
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
  /// before removing. For an artist, it first makes sure the login may
  /// change artists.
  Future<void> _select(BuildContext context) async {
    if (!_canChange) {
      return;
    }
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    if (LibraryOptions.isArtist(uri)) {
      // After a new login the item is checked again: the user chooses again
      // from what that shows.
      if (!await LibraryOptions.mayChangeArtists(context, spotify) ||
          _disposed ||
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
    _linkError = _queueError = null;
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
    _showDone(
      navigator,
      route,
      save ? LibraryOptions.addedTitle : LibraryOptions.removedTitle,
    );
  }

  /// Says [title] for a moment, then goes back.
  void _showDone(
    NavigatorState navigator,
    ModalRoute<Object?>? route,
    String title,
  ) {
    _doneTitle = title;
    _set(_Stage.done);
    _goBack(navigator, route);
  }

  void _accountChanged() {
    final SpotifyAccount account = spotify.account;
    if (account.session != _session) {
      _queueing = _queued = false;
      _queueError = null;
      _linking = false;
      _linkError = null;
      if (account.isLoggedIn) {
        _artist?.restart();
      }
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
    onSelect: (BuildContext context) => unawaited(_select(context)),
  );

  static const ListItem _checking = ListItem(
    title: LibraryOptions.checkingTitle,
  );

  ListItem get _tryAgain => ListItem(
    title: LibraryOptions.tryAgainTitle,
    // For the song's artist too, whose row then only keeps its place.
    onSelect: (_) => _retry(),
  );

  /// The rows that change nothing: [GetInfo], if there is one, and
  /// [ShuffleList] for an artist, a playlist, or an album not known to have
  /// fewer than two songs.
  List<ListItem> get _topRows => <ListItem>[
    if (info case final InfoSubject info) GetInfo.row(info, art: art),
    if (_canShuffle)
      ShuffleList.row(
        uri,
        onSelect: (BuildContext context) => unawaited(_shuffle(context)),
      ),
  ];

  /// The rows that lead to the song's album and artists, or none for
  /// anything but a song. They are there from the start, also for a song
  /// that only has their names, so no row moves once they're known.
  List<ListItem> get _linkRows {
    final InfoSubject? info = this.info;
    if (info is! SongInfo) {
      return const <ListItem>[];
    }
    final SpotifyTrack song = info.track;
    final SpotifyAlbum? album = song.album;
    final List<SpotifyArtist> artists = _otherArtists(song.artists);
    // Every song is on an album, also when this copy doesn't say which.
    final bool fromAlbum =
        (openedFrom?.startsWith('spotify:album:') ?? false) &&
        (album == null || album.uri == openedFrom);
    return <ListItem>[
      if (!fromAlbum)
        ListItem(
          title: SongLinks.albumTitle,
          detail: (album?.name.isEmpty ?? true) ? null : album!.name,
          dropsDetail: true,
          speaksDetail: true,
          onSelect: (BuildContext context) => unawaited(
            _follow(context, song, (SpotifyTrack song) {
              final SpotifyAlbum? album = SongLinks.albumOf(song);
              return album == null ? null : SongLinks.album(spotify, album);
            }),
          ),
          showsChevron: true,
        ),
      if (artists.isNotEmpty)
        ListItem(
          title: SongLinks.artistTitle,
          detail: artists.map((SpotifyArtist artist) => artist.name).join(', '),
          dropsDetail: true,
          speaksDetail: true,
          onSelect: (BuildContext context) => unawaited(
            _follow(context, song, (SpotifyTrack song) {
              final List<SpotifyArtist> artists = _otherArtists(
                SongLinks.artistsOf(song),
              );
              return artists.isEmpty
                  ? null
                  : SongLinks.artists(spotify, artists);
            }),
          ),
          showsChevron: true,
        ),
    ];
  }

  List<SpotifyArtist> _otherArtists(List<SpotifyArtist> artists) =>
      <SpotifyArtist>[
        for (final SpotifyArtist artist in artists)
          if (artist.uri.isEmpty || artist.uri != openedFrom) artist,
      ];

  // Whether nothing runs that the user should see the end of.
  bool get _canLeave =>
      !_shuffling &&
      !_queueing &&
      !_queued &&
      !_linking &&
      _stage != _Stage.changing &&
      !(_artist?.isChanging ?? false);

  /// The [SongArtistRow], last and away from the song's own row.
  ListItem? get _artistRow => _artist?.row(
    retriedElsewhere: _stage == _Stage.failed && _checkFailed,
    onRetry: _retry,
    enabled: () => _canLeave && _stage != _Stage.done,
    onPick: (BuildContext context, ListSpec list) => unawaited(
      Navigator.of(context).pushReplacement(ScreenRoute<void>(list)),
    ),
    onChanged: _showDone,
  );

  /// Opens what [screen] answers for [song] in place of the options, so MENU
  /// goes back to where they were opened. When it answers null, as [song]
  /// lacks the IDs, it looks the song up first; meanwhile "Loading…" shows,
  /// and a failure shows its message, to be tried again by selecting the row.
  Future<void> _follow(
    BuildContext context,
    SpotifyTrack song,
    ScreenSpec? Function(SpotifyTrack song) screen,
  ) async {
    if (!_canLeave) {
      return;
    }
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    final int session = spotify.account.session;
    ScreenSpec? spec = screen(song);
    if (spec == null) {
      _linking = true;
      _linkError = _queueError = null;
      _set(_stage, error: _error);
      Object? failure;
      try {
        spec = screen(await _artist!.fullSong());
        failure = spec == null ? const SpotifyApiNotFound() : null;
      } on Exception catch (error) {
        failure = error;
      }
      if (_disposed || session != spotify.account.session) {
        return;
      }
      _linking = false;
      _linkError = failure;
      _set(_stage, error: _error);
    }
    // A change to the library that started meanwhile shows how it ends.
    if (spec != null &&
        _stage != _Stage.changing &&
        (route?.isCurrent ?? false)) {
      unawaited(navigator.pushReplacement(ScreenRoute<void>(spec)));
    }
  }

  /// The row that adds the song to Up Next, or none. Never next to Get Info,
  /// where the highlight starts: Spotify can't take a song off again.
  List<ListItem> get _upNextRow => <ListItem>[
    if (_canQueue)
      ListItem(
        title: LibraryOptions.upNextTitle,
        onSelect: (BuildContext context) => unawaited(_queue(context)),
      ),
  ];

  /// [items] followed by [_upNextRow], [_linkRows] and [_artistRow], with
  /// [error], or that
  /// of one of those, below them.
  ListRows _withLinks(
    List<ListItem> items, {
    bool isLoading = false,
    Object? error,
  }) {
    final bool loads =
        isLoading ||
        _brief != null ||
        _linking ||
        _queueing ||
        (_artist?.isChanging ?? false);
    final Object? shown = loads
        ? null
        : _queueError ?? _linkError ?? error ?? _artist?.error;
    return ListRows(
      items: <ListItem>[...items, ..._upNextRow, ..._linkRows, ?_artistRow],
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
        final List<ListItem> rows = _topRows;
        // A logout may leave no row.
        const Object error = SpotifyNotLoggedIn();
        return rows.isEmpty
            ? ListRows(error: error, errorMessage: libraryErrorMessage(error))
            : ListRows(items: rows);
      case _Stage.checking:
        return _withLinks(<ListItem>[..._topRows, _checking]);
      case _Stage.ready:
        return _withLinks(<ListItem>[..._topRows, _action]);
      case _Stage.changing:
        return _withLinks(<ListItem>[..._topRows, _action], isLoading: true);
      case _Stage.done:
        return ListRows(items: <ListItem>[ListItem(title: _doneTitle)]);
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
        return _withLinks(
          // A failed change keeps its row, so selecting it tries again.
          // After a failed check, a row that checks again takes its place, so
          // no other row moves under the highlight.
          <ListItem>[..._topRows, if (_checkFailed) _tryAgain else _action],
          error: error,
        );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _confirmation?.cancel();
    _brief?.cancel();
    spotify.account.removeListener(_accountChanged);
    _artist?.dispose();
    super.dispose();
  }
}
