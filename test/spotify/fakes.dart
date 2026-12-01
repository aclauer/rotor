import 'dart:async';

import 'package:rotor/src/spotify/auth_browser.dart';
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

  @override
  Future<SpotifyTokens?> read() async => tokens;

  @override
  Future<void> write(SpotifyTokens tokens) async {
    writes++;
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

  @override
  Future<bool> isLoggedIn() async => loggedIn;

  @override
  Future<void> logIn() async {
    logInCalls++;
    final SpotifyAuthException? error = logInError;
    if (error != null) {
      logInError = null;
      throw error;
    }
    loggedIn = true;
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

  @override
  Future<void> logOut() async {
    logOutCalls++;
    loggedIn = false;
  }
}

/// A [SpotifyLibrary] in memory. Each list is split into pages of
/// [pageSize] items.
class FakeSpotifyLibrary implements SpotifyLibrary {
  FakeSpotifyLibrary({
    this.playlistList = const <SpotifyPlaylist>[],
    this.playlistItems = const <String, List<SpotifyTrack>>{},
    this.savedTrackList = const <SpotifyTrack>[],
    this.savedAlbumList = const <SpotifyAlbum>[],
    this.albumTrackLists = const <String, List<SpotifyTrack>>{},
    this.artistList = const <SpotifyArtist>[],
    this.showList = const <SpotifyShow>[],
    this.artistAlbumLists = const <String, List<SpotifyAlbum>>{},
    this.showEpisodeLists = const <String, List<SpotifyTrack>>{},
    this.pageSize = 50,
  });

  final List<SpotifyPlaylist> playlistList;
  final Map<String, List<SpotifyTrack>> playlistItems;
  final List<SpotifyTrack> savedTrackList;
  final List<SpotifyAlbum> savedAlbumList;
  final Map<String, List<SpotifyTrack>> albumTrackLists;
  final List<SpotifyArtist> artistList;
  final List<SpotifyShow> showList;
  final Map<String, List<SpotifyAlbum>> artistAlbumLists;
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

  @override
  Future<SpotifyPage<SpotifyAlbum>> artistAlbums(SpotifyArtist artist) =>
      _page('artistAlbums', artistAlbumLists[artist.id] ?? <SpotifyAlbum>[]);

  @override
  Future<SpotifyPage<SpotifyTrack>> showEpisodes(SpotifyShow show) =>
      _page('showEpisodes', showEpisodeLists[show.id] ?? <SpotifyTrack>[]);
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
