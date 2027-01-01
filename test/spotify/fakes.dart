import 'dart:async';

import 'package:rotor/src/spotify/auth_browser.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_tokens.dart';
import 'package:rotor/src/spotify/token_store.dart';

/// A [TokenStore] in memory.
class InMemoryTokenStore implements TokenStore {
  InMemoryTokenStore([this.tokens]);

  SpotifyTokens? tokens;
  int writes = 0;

  /// Thrown by [write], if set.
  Exception? writeError;

  @override
  Future<SpotifyTokens?> read() async => tokens;

  @override
  Future<void> write(SpotifyTokens tokens) async {
    writes++;
    final Exception? error = writeError;
    if (error != null) {
      throw error;
    }
    this.tokens = tokens;
  }

  @override
  Future<void> clear() async => tokens = null;
}

/// An [AuthBrowser] that answers with a callback built from the request.
class FakeAuthBrowser implements AuthBrowser {
  FakeAuthBrowser(this.respond);

  /// Builds the callback URL from the authorize URL, or throws.
  Uri Function(Uri authorizeUrl) respond;

  Uri? lastUrl;
  String? lastCallbackScheme;

  /// A browser where the user approves and Spotify sends [code] to
  /// [redirect].
  factory FakeAuthBrowser.approving({
    String code = 'auth-code',
    String redirect = 'rotor://callback',
  }) => FakeAuthBrowser(
    (Uri url) => Uri.parse(redirect).replace(
      queryParameters: <String, String>{
        'code': code,
        'state': url.queryParameters['state']!,
      },
    ),
  );

  /// A browser the user closes.
  factory FakeAuthBrowser.cancelled() =>
      FakeAuthBrowser((_) => throw const SpotifyLoginCancelled());

  @override
  Future<Uri> authenticate(Uri url, {required String callbackScheme}) async {
    lastUrl = url;
    lastCallbackScheme = callbackScheme;
    return respond(url);
  }
}

/// A [SpotifyAuth] for widget tests, with no network or platform code.
class FakeSpotifyAuth implements SpotifyAuth {
  FakeSpotifyAuth({this.loggedIn = false});

  bool loggedIn;

  /// Thrown by the next [logIn], if set.
  SpotifyAuthException? logInError;

  /// Thrown by [accessToken], if set.
  SpotifyAuthException? accessTokenError;

  int logInCalls = 0;
  int logOutCalls = 0;

  /// How many [accessToken] calls asked for a refresh.
  int forceRefreshCalls = 0;

  /// What [grantedScopes] answers.
  Set<String>? scopes;

  /// What [grantedScopes] answers after the next successful [logIn], if set.
  Set<String>? newScopes;

  @override
  Future<bool> isLoggedIn() async => loggedIn;

  @override
  Future<Set<String>?> grantedScopes() async => scopes;

  @override
  Future<void> logIn() async {
    logInCalls++;
    await logInGate?.future;
    final SpotifyAuthException? error = logInError;
    if (error != null) {
      logInError = null;
      throw error;
    }
    loggedIn = true;
    scopes = newScopes ?? scopes;
  }

  @override
  Future<String> accessToken({bool forceRefresh = false}) async {
    if (forceRefresh) {
      forceRefreshCalls++;
    }
    final SpotifyAuthException? error = accessTokenError;
    if (error != null) {
      throw error;
    }
    if (!loggedIn) {
      throw const SpotifyNotLoggedIn();
    }
    return forceRefreshCalls == 0
        ? 'fake-access-token'
        : 'fake-access-token-$forceRefreshCalls';
  }

  /// Holds [logIn] back until completed, if set.
  Completer<void>? logInGate;

  /// Holds [logOut] back until completed, if set.
  Completer<void>? logOutGate;

  @override
  Future<void> logOut() async {
    logOutCalls++;
    await logOutGate?.future;
    loggedIn = false;
  }
}

/// A [SpotifyLibrary] in memory. Each list is split into pages of
/// [pageSize] items.
class FakeSpotifyLibrary implements SpotifyLibrary {
  FakeSpotifyLibrary({
    this.playlistList = const <SpotifyPlaylist>[],
    this.playlistItems = const <String, List<SpotifyTrack>>{},
    List<SpotifyTrack> savedTrackList = const <SpotifyTrack>[],
    List<SpotifyAlbum> savedAlbumList = const <SpotifyAlbum>[],
    this.albumTrackLists = const <String, List<SpotifyTrack>>{},
    List<SpotifyArtist> artistList = const <SpotifyArtist>[],
    this.otherArtists = const <SpotifyArtist>[],
    this.showList = const <SpotifyShow>[],
    this.artistAlbumLists = const <String, List<SpotifyAlbum>>{},
    this.artistSingleLists = const <String, List<SpotifyAlbum>>{},
    this.artistAppearsOnLists = const <String, List<SpotifyAlbum>>{},
    this.showEpisodeLists = const <String, List<SpotifyTrack>>{},
    this.pageSize = 50,
  }) : savedTrackList = List<SpotifyTrack>.of(savedTrackList),
       savedAlbumList = List<SpotifyAlbum>.of(savedAlbumList),
       artistList = List<SpotifyArtist>.of(artistList);

  final List<SpotifyPlaylist> playlistList;
  final Map<String, List<SpotifyTrack>> playlistItems;

  /// The liked songs, most recently saved first. [addToLibrary] and
  /// [removeFromLibrary] change it.
  final List<SpotifyTrack> savedTrackList;

  /// The saved albums, most recently saved first. [addToLibrary] and
  /// [removeFromLibrary] change it.
  final List<SpotifyAlbum> savedAlbumList;
  final Map<String, List<SpotifyTrack>> albumTrackLists;

  /// The followed artists. [addToLibrary] and [removeFromLibrary] change
  /// it.
  final List<SpotifyArtist> artistList;

  /// Artists that aren't followed, which [addToLibrary] can follow.
  final List<SpotifyArtist> otherArtists;
  final List<SpotifyShow> showList;

  /// An artist's albums, singles and EPs, and the releases they appear
  /// on, by artist ID, newest first.
  final Map<String, List<SpotifyAlbum>> artistAlbumLists;
  final Map<String, List<SpotifyAlbum>> artistSingleLists;
  final Map<String, List<SpotifyAlbum>> artistAppearsOnLists;
  final Map<String, List<SpotifyTrack>> showEpisodeLists;
  final int pageSize;

  /// Errors thrown by the method of the same name, such as `savedShows`.
  final Map<String, Exception> errors = <String, Exception>{};

  /// Skips reported on every page.
  Map<SpotifySkipReason, int> skipsPerPage = const <SpotifySkipReason, int>{};

  /// When set, every load waits for it to complete.
  Completer<void>? gate;

  /// How many pages were asked for, including failed ones, by method name.
  final Map<String, int> calls = <String, int>{};

  /// How many pages were loaded, by method name.
  final Map<String, int> pagesLoaded = <String, int>{};

  Future<SpotifyPage<T>> _page<T>(
    String method,
    List<T> all, [
    int from = 0,
  ]) async {
    await gate?.future;
    calls[method] = (calls[method] ?? 0) + 1;
    final Exception? error = errors[method];
    if (error != null) {
      throw error;
    }
    pagesLoaded[method] = (pagesLoaded[method] ?? 0) + 1;
    final int end = from + pageSize < all.length ? from + pageSize : all.length;
    return SpotifyPage<T>(
      // Tracks know their place in the list, as from the Web API.
      items: <T>[
        for (int i = from; i < end; i++)
          switch (all[i]) {
            final SpotifyTrack track => track.atPosition(i) as T,
            final T item => item,
          },
      ],
      total: all.length,
      skippedByReason: skipsPerPage,
      next: end < all.length ? () => _page(method, all, end) : null,
    );
  }

  @override
  Future<SpotifyPage<SpotifyPlaylist>> playlists() =>
      _page('playlists', playlistList);

  @override
  Future<SpotifyPage<SpotifyTrack>> playlistTracks(String playlistId) =>
      _page('playlistTracks', playlistItems[playlistId] ?? <SpotifyTrack>[]);

  @override
  Future<SpotifyPage<SpotifyTrack>> savedTracks() =>
      _page('savedTracks', savedTrackList);

  /// The songs [track] knows, by ID, besides the liked songs.
  final Map<String, SpotifyTrack> tracks = <String, SpotifyTrack>{};

  @override
  Future<SpotifyTrack> track(String id) async {
    await _libraryCall('track');
    return tracks[id] ??
        savedTrackList.firstWhere(
          (SpotifyTrack track) => track.id == id,
          orElse: () => throw const SpotifyApiNotFound(),
        );
  }

  @override
  Future<SpotifyPage<SpotifyTrack>> savedTracksFrom(int offset) =>
      _page('savedTracksFrom', savedTrackList, offset);

  @override
  Future<SpotifyPage<SpotifyAlbum>> savedAlbums() =>
      _page('savedAlbums', savedAlbumList);

  @override
  Future<SpotifyPage<SpotifyTrack>> albumTracks(SpotifyAlbum album) =>
      _page('albumTracks', albumTrackLists[album.id] ?? <SpotifyTrack>[]);

  @override
  Future<SpotifyPage<SpotifyArtist>> followedArtists() =>
      _page('followedArtists', artistList);

  @override
  Future<SpotifyPage<SpotifyShow>> savedShows() =>
      _page('savedShows', showList);

  /// Counted by method name: `artistAlbums`, `artistSingles` and
  /// `artistAppearsOn`, one for each group.
  @override
  Future<SpotifyPage<SpotifyAlbum>> artistAlbums(
    SpotifyArtist artist,
    SpotifyAlbumGroup group,
  ) {
    final (
      String method,
      Map<String, List<SpotifyAlbum>> lists,
    ) = switch (group) {
      SpotifyAlbumGroup.album => ('artistAlbums', artistAlbumLists),
      SpotifyAlbumGroup.single => ('artistSingles', artistSingleLists),
      SpotifyAlbumGroup.appearsOn => ('artistAppearsOn', artistAppearsOnLists),
    };
    return _page(method, lists[artist.id] ?? <SpotifyAlbum>[]);
  }

  @override
  Future<SpotifyPage<SpotifyTrack>> showEpisodes(SpotifyShow show) =>
      _page('showEpisodes', showEpisodeLists[show.id] ?? <SpotifyTrack>[]);

  /// The library changes made, in order: `+uri` for an add and `-uri` for
  /// a removal.
  final List<String> libraryChanges = <String>[];

  Future<void> _libraryCall(String method) async {
    await gate?.future;
    calls[method] = (calls[method] ?? 0) + 1;
    final Exception? error = errors[method];
    if (error != null) {
      throw error;
    }
  }

  @override
  Future<bool> isInLibrary(String uri) async {
    await _libraryCall('isInLibrary');
    return _saved(uri);
  }

  /// Whether Spotify takes a change but goes on answering with the lists
  /// from before it, until [catchUp].
  bool answersLate = false;

  final List<void Function()> _lateChanges = <void Function()>[];

  void _changeLists(void Function() change) =>
      answersLate ? _lateChanges.add(change) : change();

  /// Makes the lists show every change made while [answersLate].
  void catchUp() {
    answersLate = false;
    for (final void Function() change in _lateChanges) {
      change();
    }
    _lateChanges.clear();
  }

  bool _saved(String uri) =>
      savedTrackList.any((SpotifyTrack track) => track.uri == uri) ||
      savedAlbumList.any((SpotifyAlbum album) => album.uri == uri) ||
      artistList.any((SpotifyArtist artist) => artist.uri == uri);

  @override
  Future<void> addToLibrary(String uri) async {
    await _libraryCall('addToLibrary');
    libraryChanges.add('+$uri');
    _changeLists(() => _add(uri));
  }

  void _add(String uri) {
    if (_saved(uri)) {
      return;
    }
    final Iterable<SpotifyTrack> tracks = <SpotifyTrack>[
      for (final List<SpotifyTrack> list in playlistItems.values) ...list,
      for (final List<SpotifyTrack> list in albumTrackLists.values) ...list,
    ].where((SpotifyTrack track) => track.uri == uri);
    if (tracks.isNotEmpty) {
      savedTrackList.insert(0, tracks.first);
    }
    final Iterable<SpotifyAlbum> albums = <SpotifyAlbum>[
      for (final List<SpotifyAlbum> list in <List<SpotifyAlbum>>[
        ...artistAlbumLists.values,
        ...artistSingleLists.values,
        ...artistAppearsOnLists.values,
      ])
        ...list,
    ].where((SpotifyAlbum album) => album.uri == uri);
    if (albums.isNotEmpty) {
      savedAlbumList.insert(0, albums.first);
    }
    artistList.insertAll(
      0,
      otherArtists.where((SpotifyArtist artist) => artist.uri == uri),
    );
  }

  @override
  Future<void> removeFromLibrary(String uri) async {
    await _libraryCall('removeFromLibrary');
    libraryChanges.add('-$uri');
    _changeLists(() => _remove(uri));
  }

  void _remove(String uri) {
    savedTrackList.removeWhere((SpotifyTrack track) => track.uri == uri);
    savedAlbumList.removeWhere((SpotifyAlbum album) => album.uri == uri);
    artistList.removeWhere((SpotifyArtist artist) => artist.uri == uri);
  }
}

/// A made-up track for widget tests.
SpotifyTrack fakeTrack(String name, {String artist = 'Test Artist'}) =>
    SpotifyTrack(
      id: name,
      uri: 'spotify:track:$name',
      name: name,
      duration: const Duration(minutes: 3),
      artists: <SpotifyArtist>[
        SpotifyArtist(id: artist, uri: 'spotify:artist:$artist', name: artist),
      ],
    );
