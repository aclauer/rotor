import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';

/// Spotify for the menus: the [account], the [library], and the lists
/// loaded from it in this app session.
///
/// The cache is cleared whenever the login changes.
class RotorSpotify {
  RotorSpotify({
    required this.account,
    required this.library,
    this.stats,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now,
       cache = LibraryCache(clock: clock),
       _session = account.session {
    account.addListener(_accountChanged);
  }

  final SpotifyAccount account;
  final SpotifyLibrary library;

  /// The listening stats behind Main → Stats, or null in an app without
  /// them, whose Stats lists then fail with [SpotifyNotLoggedIn].
  final SpotifyStats? stats;

  /// The current time, for retry gaps and Recently Played times.
  final DateTime Function() clock;

  /// The lists loaded so far.
  final LibraryCache cache;

  int _session;

  void _accountChanged() {
    if (account.session != _session) {
      _session = account.session;
      cache.clear();
    }
  }

  CachedList<T> _list<T>(String key, Future<SpotifyPage<T>> Function() load) =>
      cache.list<T>(key, load, onError: _loadFailed);

  void _loadFailed(Object error) {
    // The login ended, for example because Spotify revoked it: show the
    // menus as logged out.
    if (error is SpotifyAuthException || error is SpotifyApiUnauthorized) {
      unawaited(account.recheck());
    }
  }

  CachedList<SpotifyPlaylist> get playlists =>
      _list('playlists', library.playlists);

  CachedList<SpotifyTrack> playlistTracks(SpotifyPlaylist playlist) => _list(
    'playlist:${playlist.id}',
    () => library.playlistTracks(playlist.id),
  );

  /// Liked songs, shared by Liked Songs and Songs.
  CachedList<SpotifyTrack> get savedTracks =>
      _list('savedTracks', library.savedTracks);

  CachedList<SpotifyAlbum> get savedAlbums =>
      _list('savedAlbums', library.savedAlbums);

  CachedList<SpotifyTrack> albumTracks(SpotifyAlbum album) =>
      _list('album:${album.id}', () => library.albumTracks(album));

  CachedList<SpotifyArtist> get followedArtists =>
      _list('followedArtists', library.followedArtists);

  CachedList<SpotifyAlbum> artistAlbums(SpotifyArtist artist) =>
      _list('artistAlbums:${artist.id}', () => library.artistAlbums(artist));

  CachedList<SpotifyShow> get savedShows =>
      _list('savedShows', library.savedShows);

  CachedList<SpotifyTrack> showEpisodes(SpotifyShow show) =>
      _list('show:${show.id}', () => library.showEpisodes(show));

  /// Top tracks over [range], kept for the session like the library.
  CachedList<SpotifyRanked<SpotifyTrack>> topTracks(SpotifyTimeRange range) =>
      _list('topTracks:${range.apiValue}', () => _stats.topTracks(range));

  /// Top artists over [range], kept for the session like the library.
  CachedList<SpotifyRanked<SpotifyArtist>> topArtists(SpotifyTimeRange range) =>
      _list('topArtists:${range.apiValue}', () => _stats.topArtists(range));

  /// The recently played songs, as a new list each time, never cached, so
  /// opening Recently Played always shows the latest plays.
  CachedList<SpotifyPlay> recentlyPlayed() => CachedList<SpotifyPlay>(
    () async {
      final List<SpotifyPlay> plays = await _stats.recentlyPlayed();
      return SpotifyPage<SpotifyPlay>(items: plays, total: plays.length);
    },
    onError: _loadFailed,
    retryGap: cache.retryGap,
    clock: clock,
  );

  SpotifyStats get _stats => stats ?? const _NoStats();
}

/// The [SpotifyStats] of an app built without them: every list fails as
/// logged out.
class _NoStats implements SpotifyStats {
  const _NoStats();

  @override
  Future<SpotifyPage<SpotifyRanked<SpotifyTrack>>> topTracks(
    SpotifyTimeRange range,
  ) => Future<SpotifyPage<SpotifyRanked<SpotifyTrack>>>.error(
    const SpotifyNotLoggedIn(),
  );

  @override
  Future<SpotifyPage<SpotifyRanked<SpotifyArtist>>> topArtists(
    SpotifyTimeRange range,
  ) => Future<SpotifyPage<SpotifyRanked<SpotifyArtist>>>.error(
    const SpotifyNotLoggedIn(),
  );

  @override
  Future<List<SpotifyPlay>> recentlyPlayed() =>
      Future<List<SpotifyPlay>>.error(const SpotifyNotLoggedIn());
}

/// Provides [RotorSpotify] to the screens below it.
class SpotifyScope extends InheritedWidget {
  const SpotifyScope({required this.spotify, required super.child, super.key});

  final RotorSpotify spotify;

  /// The closest [RotorSpotify] above [context], or null.
  static RotorSpotify? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SpotifyScope>()?.spotify;

  @override
  bool updateShouldNotify(SpotifyScope oldWidget) =>
      spotify != oldWidget.spotify;
}

/// The Spotify parts of the menus, as functions that make a screen's
/// [ListSource] from the [SpotifyScope] above it. `MenuTree` uses them in
/// [ListSpec.source].
///
/// Without a [SpotifyScope], the menus act as logged out, and logging in
/// does nothing.
abstract final class SpotifyMenus {
  /// The row that starts the login while logged out.
  static const String logInTitle = 'Log in to Spotify';

  /// Shown in a library list opened without a [SpotifyScope].
  static const String noSpotifyMessage = 'Not logged in to Spotify.';

  /// [loggedIn]'s rows while logged in to Spotify; otherwise one row that
  /// starts the login.
  static ListSource loginGate(
    BuildContext context,
    ListSource Function(RotorSpotify spotify) loggedIn,
  ) {
    final RotorSpotify? spotify = SpotifyScope.maybeOf(context);
    if (spotify == null) {
      return StaticListSource(const <ListItem>[ListItem(title: logInTitle)]);
    }
    return LoginGateSource(
      account: spotify.account,
      loggedIn: () => loggedIn(spotify),
      loggedOut: () => <ListItem>[
        ListItem(
          title: logInTitle,
          onSelect: (_) => unawaited(spotify.account.logIn()),
        ),
      ],
    );
  }

  /// Podcasts: the saved shows, behind the login.
  static ListSource podcasts(BuildContext context) => loginGate(
    context,
    (RotorSpotify spotify) =>
        CachedListSource<SpotifyShow>(spotify.savedShows, _show(spotify)),
  );

  /// Music → Playlists.
  static ListSource playlists(BuildContext context) => _library(
    context,
    (RotorSpotify spotify) => CachedListSource<SpotifyPlaylist>(
      spotify.playlists,
      _playlist(spotify),
    ),
  );

  /// Music → Artists: followed artists.
  static ListSource artists(BuildContext context) => _library(
    context,
    (RotorSpotify spotify) => CachedListSource<SpotifyArtist>(
      spotify.followedArtists,
      _artist(spotify),
    ),
  );

  /// Music → Albums: saved albums.
  static ListSource albums(BuildContext context) => _library(
    context,
    (RotorSpotify spotify) => CachedListSource<SpotifyAlbum>(
      spotify.savedAlbums,
      _album(spotify, detail: _artistNames),
    ),
  );

  /// Music → Songs: the liked songs A–Z by title, once every page loaded.
  static ListSource songs(BuildContext context) => _library(
    context,
    (RotorSpotify spotify) => CachedListSource<SpotifyTrack>(
      spotify.savedTracks,
      trackRow,
      sort: compareSongs,
    ),
  );

  /// Music → Liked Songs: most recently saved first.
  static ListSource likedSongs(BuildContext context) => _library(
    context,
    (RotorSpotify spotify) =>
        CachedListSource<SpotifyTrack>(spotify.savedTracks, trackRow),
  );

  /// Settings → Spotify: the account's name and Log Out, or Log In.
  static ListSource account(BuildContext context) {
    final RotorSpotify? spotify = SpotifyScope.maybeOf(context);
    if (spotify == null) {
      return StaticListSource(const <ListItem>[ListItem(title: 'Log In')]);
    }
    final SpotifyAccount account = spotify.account;
    return AccountListSource(
      account: account,
      rows: (SpotifyAccount account) => switch (account.state) {
        SpotifyLoginState.checking => ListRows.loading,
        SpotifyLoginState.loggedIn => ListRows(
          items: <ListItem>[
            ListItem(title: account.profile?.name ?? 'Spotify account'),
            ListItem(
              title: 'Log Out',
              onSelect: (_) => unawaited(account.logOut()),
            ),
          ],
        ),
        SpotifyLoginState.loggedOut => ListRows(
          items: <ListItem>[
            ListItem(
              title: 'Log In',
              onSelect: (_) => unawaited(account.logIn()),
            ),
          ],
          error: account.error,
          errorMessage: account.error,
        ),
      },
    );
  }

  /// The order of Songs: by title, then by artist, ignoring case.
  static int compareSongs(SpotifyTrack a, SpotifyTrack b) {
    final int byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (byName != 0) {
      return byName;
    }
    return a.artistNames.toLowerCase().compareTo(b.artistNames.toLowerCase());
  }

  /// The row of a song or episode: the artist, or an episode's length, on
  /// the right. Selecting it does nothing yet.
  static ListItem trackRow(SpotifyTrack track) => ListItem(
    title: track.name,
    detail: track.isEpisode
        ? formatDuration(track.duration)
        : _nonEmpty(track.artistNames),
  );

  /// `m:ss`, or `h:mm:ss` from an hour.
  static String formatDuration(Duration duration) {
    final int hours = duration.inHours;
    final String minutes = duration.inMinutes.remainder(60).toString();
    final String seconds = duration.inSeconds
        .remainder(60)
        .toString()
        .padLeft(2, '0');
    return hours > 0
        ? '$hours:${minutes.padLeft(2, '0')}:$seconds'
        : '$minutes:$seconds';
  }

  /// A library list under Music, which is already behind the login.
  static ListSource _library(
    BuildContext context,
    ListSource Function(RotorSpotify spotify) source,
  ) {
    final RotorSpotify? spotify = SpotifyScope.maybeOf(context);
    if (spotify == null) {
      return MessageListSource(const SpotifyNotLoggedIn(), noSpotifyMessage);
    }
    return source(spotify);
  }

  static ListItem Function(SpotifyPlaylist playlist) _playlist(
    RotorSpotify spotify,
  ) {
    final String? userId = spotify.account.profile?.id;
    return (SpotifyPlaylist playlist) {
      // Without the profile, Rotor can't tell, so it asks Spotify, which
      // answers 403 for a playlist it won't share.
      final bool readable = userId == null || playlist.itemsReadableBy(userId);
      // Only counted when Rotor knows the songs can be listed.
      final int? count = userId != null && readable
          ? playlist.totalItems
          : null;
      return ListItem(
        title: playlist.name,
        detail: count?.toString(),
        opens: ListSpec.source(
          title: playlist.name,
          source: (_) => readable
              ? CachedListSource<SpotifyTrack>(
                  spotify.playlistTracks(playlist),
                  trackRow,
                )
              : unreadablePlaylist(playlist),
        ),
      );
    };
  }

  /// What opening a playlist shows when Spotify won't share its songs, the
  /// one place that handles such playlists. A 403 for a playlist Rotor
  /// thought it could read shows the same [unreadablePlaylistMessage].
  static ListSource unreadablePlaylist(SpotifyPlaylist playlist) =>
      MessageListSource(
        const SpotifyPlaylistNotReadable(),
        unreadablePlaylistMessage,
      );

  static ListItem Function(SpotifyArtist artist) _artist(
    RotorSpotify spotify,
  ) =>
      (SpotifyArtist artist) => ListItem(
        title: artist.name,
        opens: ListSpec.source(
          title: artist.name,
          source: (_) => CachedListSource<SpotifyAlbum>(
            spotify.artistAlbums(artist),
            _album(spotify, detail: _year),
          ),
        ),
      );

  static ListItem Function(SpotifyAlbum album) _album(
    RotorSpotify spotify, {
    required String? Function(SpotifyAlbum album) detail,
  }) =>
      (SpotifyAlbum album) => ListItem(
        title: album.name,
        detail: detail(album),
        opens: ListSpec.source(
          title: album.name,
          source: (_) => CachedListSource<SpotifyTrack>(
            spotify.albumTracks(album),
            trackRow,
          ),
        ),
      );

  static ListItem Function(SpotifyShow show) _show(RotorSpotify spotify) =>
      (SpotifyShow show) => ListItem(
        title: show.name,
        opens: ListSpec.source(
          title: show.name,
          source: (_) => CachedListSource<SpotifyTrack>(
            spotify.showEpisodes(show),
            trackRow,
          ),
        ),
      );

  static String? _artistNames(SpotifyAlbum album) => _nonEmpty(
    album.artists.map((SpotifyArtist artist) => artist.name).join(', '),
  );

  static String? _year(SpotifyAlbum album) {
    final String? date = album.releaseDate;
    return date == null || date.length < 4 ? null : date.substring(0, 4);
  }

  static String? _nonEmpty(String text) => text.isEmpty ? null : text;
}
