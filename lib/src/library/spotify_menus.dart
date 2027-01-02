import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/art/art_cache.dart';
import 'package:rotor/src/art/item_art.dart';
import 'package:rotor/src/history/history_store.dart';
import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/library/album_of_the_day.dart';
import 'package:rotor/src/library/artist_songs.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/library_sort.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/random_liked_songs.dart';
import 'package:rotor/src/library/shuffle_list.dart';
import 'package:rotor/src/library/smart_playlists.dart';
import 'package:rotor/src/library/song_links.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/now_playing_menu.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/search/search_cache.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/similar/song_name.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_queue.dart';
import 'package:rotor/src/spotify/spotify_search.dart';
import 'package:rotor/src/spotify/spotify_stats.dart';

/// Spotify for the menus: the [account], the [library], and the lists
/// loaded from it in this app session.
///
/// The cache and the [searches] are cleared whenever the login changes.
class RotorSpotify {
  RotorSpotify({
    required this.account,
    required this.library,
    required this.stats,
    SpotifyLibrary? quickLibrary,
    this.devices,
    this.search,
    this.art,
    this.queue,
    HistoryStore? historyStore,
    AlbumOfTheDayStore? albumOfTheDayStore,
    DateTime Function()? clock,
  }) : quickLibrary = quickLibrary ?? library,
       clock = clock ?? DateTime.now,
       cache = LibraryCache(clock: clock),
       _historyStore = historyStore ?? MemoryHistoryStore(),
       _albumOfTheDayStore = albumOfTheDayStore ?? MemoryAlbumOfTheDayStore(),
       _session = account.session {
    account.addListener(_accountChanged);
  }

  final SpotifyAccount account;
  final SpotifyLibrary library;

  /// The same library for requests that are worth little when late: they
  /// fail fast instead of waiting and retrying. Defaults to [library].
  final SpotifyLibrary quickLibrary;

  /// The listening stats behind Main → Stats.
  final SpotifyStats stats;

  /// The Spotify Connect devices behind Settings → Speakers, or null where
  /// they aren't set up.
  final SpotifyDevices? devices;

  /// What plays next, behind Up Next on Now Playing, or null where it isn't
  /// set up.
  final SpotifyQueue? queue;

  final StreamController<String> _addedToUpNext =
      StreamController<String>.broadcast();
  final Map<String, Future<void>> _addingToUpNext = <String, Future<void>>{};

  /// The URI of each song added to Up Next, as it's added.
  Stream<String> get addedToUpNext => _addedToUpNext.stream;

  // When each song was last added, for [recentlyAddedToUpNext].
  final Map<String, DateTime> _addedAt = <String, DateTime>{};

  /// How long Spotify may take to list a song added to Up Next.
  static const Duration recently = Duration(seconds: 10);

  /// The URIs of the songs added in the last moments ([recently]), which
  /// Spotify may not list yet.
  Set<String> get recentlyAddedToUpNext {
    final DateTime now = clock();
    _addedAt.removeWhere(
      (_, DateTime at) => now.difference(at).abs() > recently,
    );
    return _addedAt.keys.toSet();
  }

  /// The URIs of the songs added to Up Next since the app started, in order.
  /// Most may have played by now.
  List<String> get queuedByRotor => List<String>.unmodifiable(_queuedByRotor);
  final List<String> _queuedByRotor = <String>[];

  void _noteAdded(String uri) {
    _addedAt[uri] = clock();
    _queuedByRotor.add(uri);
    _addedToUpNext.add(uri);
  }

  /// Adds the song [uri] to what plays next. While it's being added, another
  /// call for it waits for that one, so a song chosen twice is added once.
  Future<void> addToUpNext(String uri) =>
      _addingToUpNext[uri] ??= _addToUpNext(uri)
          .whenComplete(() => unawaited(_addingToUpNext.remove(uri)));

  Future<void> _addToUpNext(String uri) async {
    try {
      await queue!.add(uri);
    } on Object catch (error) {
      loadFailed(error);
      if (error is SpotifyOutcomeUnknown) {
        // It may be there: let an open list look.
        _noteAdded(uri);
      }
      rethrow;
    }
    _noteAdded(uri);
  }

  /// The current time, for Recently Played times.
  final DateTime Function() clock;

  /// The lists loaded so far.
  final LibraryCache cache;

  /// The images of library rows for the art panel, or null to show the
  /// placeholder instead (see [SpotifyArt]).
  final ArtCache? art;

  /// Searches the Spotify catalog, or null where search isn't set up.
  final SpotifySearch? search;

  /// The recent searches, or null without [search].
  late final SearchCache? searches = switch (search) {
    final SpotifySearch search => SearchCache(
      search,
      onError: loadFailed,
      clock: clock,
    ),
    null => null,
  };

  final HistoryStore _historyStore;

  /// The songs played over the last week, kept on the device, behind
  /// Stats → History.
  late final ListeningHistory history = ListeningHistory(
    fetch: stats.recentlyPlayed,
    store: _historyStore,
    userId: () => account.profile?.id,
    loadUser: account.loadProfile,
    onError: loadFailed,
    clock: clock,
  );

  final AlbumOfTheDayStore _albumOfTheDayStore;

  /// The logged-in user's ID, loading the profile first if it isn't
  /// loaded, or null if it can't be loaded, such as while offline.
  Future<String?> loadUserId() async {
    if (account.profile == null) {
      try {
        await account.loadProfile();
      } on Object {
        // Seen below: the user is still unknown.
      }
    }
    return account.profile?.id;
  }

  /// The saved Album of the Day state of user [userId], or a new one when
  /// none was saved or it can't be read. Each user's state is kept apart.
  Future<AlbumOfTheDayState> albumOfTheDayState(String userId) async {
    String? document;
    try {
      document = await _albumOfTheDayStore.read(userId);
    } on Object {
      debugPrint("Album of the Day couldn't be read; starting again.");
    }
    return (document == null ? null : AlbumOfTheDayState.decode(document)) ??
        AlbumOfTheDayState();
  }

  /// Saves [state] as user [userId]'s Album of the Day state. A failure
  /// only logs: the screen still shows today's album.
  Future<void> saveAlbumOfTheDayState(
    String userId,
    AlbumOfTheDayState state,
  ) async {
    try {
      await _albumOfTheDayStore.write(userId, state.encode());
    } on Object {
      debugPrint("Album of the Day couldn't be saved.");
    }
  }

  int _session;

  void _accountChanged() {
    if (account.session != _session) {
      _session = account.session;
      cache.clear();
      searches?.clear();
      history.loginChanged();
    }
    // The profile, and so the user the history belongs to, may have loaded.
    history.userChanged();
  }

  CachedList<T> _list<T>(
    String key,
    Future<SpotifyPage<T>> Function() load, {
    Object Function(T item)? idOf,
  }) => cache.list<T>(key, load, onError: loadFailed, idOf: idOf);

  /// Handles a failed Spotify request: a login that ended shows the menus
  /// as logged out.
  void loadFailed(Object error) {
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

  /// The songs of the playlist, album or liked songs [uri] loaded so far, in
  /// Spotify's order, and whether those are all, or null when none are. Loads
  /// nothing.
  ({List<SpotifyTrack> songs, bool areAll})? loadedSongsOf(String uri) {
    final CachedList<SpotifyTrack>? list = switch (uri.split(':')) {
      ['spotify', 'playlist' || 'album', _] => cache.peek<SpotifyTrack>(
        uri.substring('spotify:'.length),
      ),
      _ when uri.contains(':collection') => savedTracks,
      _ => null,
    };
    return list == null || list.items.isEmpty
        ? null
        : (songs: list.items, areAll: list.isComplete);
  }

  /// Liked songs, shared by Liked Songs and Songs.
  CachedList<SpotifyTrack> get savedTracks => _list(
    'savedTracks',
    library.savedTracks,
    idOf: (SpotifyTrack track) => track.uri,
  );

  CachedList<SpotifyAlbum> get savedAlbums => _list(
    'savedAlbums',
    library.savedAlbums,
    idOf: (SpotifyAlbum album) => album.uri,
  );

  /// The songs of [album]. A saved album starts with the songs Spotify
  /// sent with it, so only later pages are requested.
  CachedList<SpotifyTrack> albumTracks(SpotifyAlbum album) => cache.list(
    'album:${album.id}',
    () => library.albumTracks(album),
    onError: loadFailed,
    first: album is SpotifySavedAlbum ? album.firstTracks : null,
  );

  CachedList<SpotifyArtist> get followedArtists => _list(
    'followedArtists',
    library.followedArtists,
    idOf: (SpotifyArtist artist) => artist.uri,
  );

  /// The releases of [artist] in [group], in Spotify's order.
  CachedList<SpotifyAlbum> artistAlbums(
    SpotifyArtist artist,
    SpotifyAlbumGroup group,
  ) => _list(
    'artistAlbums:${group.apiValue}:${artist.id}',
    () => library.artistAlbums(artist, group),
  );

  /// Every song of [artist]'s albums and singles, album by album, newest
  /// first, loaded one album at a time as far as it's asked for.
  CachedList<ArtistSong> artistSongs(SpotifyArtist artist) => _list(
    'artistSongs:${artist.id}',
    () => ArtistSongs.firstPage(
      albums: artistAlbums(artist, SpotifyAlbumGroup.album),
      singles: artistAlbums(artist, SpotifyAlbumGroup.single),
      tracks: albumTracks,
    ),
  );

  CachedList<SpotifyShow> get savedShows =>
      _list('savedShows', library.savedShows);

  /// A show's episodes, as a new list each time, never cached, so opening
  /// a show shows how far the user got in each episode now, also after
  /// listening to one.
  CachedList<SpotifyTrack> showEpisodes(SpotifyShow show) =>
      cache.uncached<SpotifyTrack>(
        () => library.showEpisodes(show),
        onError: loadFailed,
      );

  /// [track] with its album and every artist, as far as that's known without a
  /// request: from [track] itself or the liked songs loaded so far, or null.
  SpotifyTrack? knownSong(SpotifyTrack track) {
    bool isFull(SpotifyTrack track) =>
        SongLinks.albumOf(track) != null &&
        SongLinks.artistsOf(track).isNotEmpty;
    for (final SpotifyTrack known in <SpotifyTrack>[
      track,
      ...savedTracks.items,
    ]) {
      if (known.uri == track.uri && isFull(known)) {
        return known;
      }
    }
    return null;
  }

  /// [track] with its album and every artist, also when it only has their
  /// names: the [knownSong], or else from Spotify, in one request.
  Future<SpotifyTrack> fullSong(SpotifyTrack track) async =>
      knownSong(track) ??
      await _reportingErrors(() => library.track(track.uri.split(':').last));

  /// Whether the song, album or artist with Spotify URI [uri] is in the
  /// library. A change Spotify confirmed counts until its own list shows
  /// it ([CachedList.confirm]), as it may answer with what was true before
  /// for a while.
  Future<bool> isInLibrary(String uri) async =>
      _libraryList(uri)?.confirmed(uri) ??
      await _reportingErrors(() => library.isInLibrary(uri));

  /// The library list that has the item with Spotify URI [uri], which is
  /// `spotify:<type>:<id>`, or null for another kind of item.
  CachedList<Object?>? _libraryList(String uri) => switch (uri.split(':')) {
    [_, 'track', _] => savedTracks,
    [_, 'album', _] => savedAlbums,
    [_, 'artist', _] => followedArtists,
    _ => null,
  };

  /// Adds the song, album or artist with Spotify URI [uri] to the library
  /// if [saved] is true, else removes it. Then Songs and Liked Songs,
  /// Albums, or Artists show the change at once and load again
  /// ([CachedList.confirm]). [item] is the item, so an added one can show
  /// before Spotify's own list has it.
  Future<void> setInLibrary(
    String uri, {
    required bool saved,
    InfoSubject? item,
  }) async {
    // The list of the login that asks: a new login has lists of its own,
    // which this change must not reach.
    final CachedList<Object?>? list = _libraryList(uri);
    await _reportingErrors(
      () => saved ? library.addToLibrary(uri) : library.removeFromLibrary(uri),
    );
    list?.confirm(
      uri,
      present: saved,
      item: switch (item) {
        SongInfo(:final SpotifyTrack track) => track.savedAt(clock().toUtc()),
        AlbumInfo(:final SpotifyAlbum album) => album,
        ArtistInfo(:final SpotifyArtist artist) => artist,
        null => null,
      },
    );
  }

  /// Runs [request], passing a failure to [loadFailed] too, so a login
  /// that ended shows the menus as logged out.
  Future<T> _reportingErrors<T>(Future<T> Function() request) async {
    try {
      return await request();
    } on Object catch (error) {
      loadFailed(error);
      rethrow;
    }
  }

  /// Top tracks over [range], kept for the session like the library.
  CachedList<SpotifyRanked<SpotifyTrack>> topTracks(SpotifyTimeRange range) =>
      _list('topTracks:${range.apiValue}', () => stats.topTracks(range));

  /// Top artists over [range], kept for the session like the library.
  CachedList<SpotifyRanked<SpotifyArtist>> topArtists(SpotifyTimeRange range) =>
      _list('topArtists:${range.apiValue}', () => stats.topArtists(range));

  /// The recently played songs, as a new list each time, never cached, so
  /// opening Recently Played always shows the latest plays.
  CachedList<SpotifyPlay> recentlyPlayed() =>
      cache.uncached<SpotifyPlay>(() async {
        final List<SpotifyPlay> plays = await stats.recentlyPlayed();
        return SpotifyPage<SpotifyPlay>(items: plays, total: plays.length);
      }, onError: loadFailed);
}

/// The art of a Spotify item's row: the smallest of its [images] at least
/// as wide as the panel, loaded through [RotorSpotify.art]. With no images,
/// or no [SpotifyScope] or [RotorSpotify.art] above, the placeholder.
class SpotifyArt implements ItemArt {
  SpotifyArt(this.images);

  final List<SpotifyImage> images;

  @override
  ArtSource? sourceFor(BuildContext context, int pixels) {
    final ArtCache? cache = SpotifyScope.maybeOf(context)?.art;
    final SpotifyImage? image = SpotifyImage.pick(images, size: pixels);
    if (cache == null || image == null) {
      return null;
    }
    final String url = image.url;
    return ArtSource(
      key: url,
      load: () => cache.load(url),
      peek: () => cache.peek(url),
    );
  }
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

  /// Podcasts: the saved shows, behind the login, in the order chosen in
  /// Settings → Sorting.
  static ListSource podcasts(BuildContext context) {
    final RotorSettings? settings = RotorSettings.maybeRead(context);
    return loginGate(
      context,
      (RotorSpotify spotify) => SettingSortedSource(
        list: SortedList.podcasts,
        settings: settings,
        build: (LibrarySort sort) => CachedListSource<SpotifyShow>(
          spotify.savedShows,
          _show(spotify),
          sort: LibrarySorting.podcasts(sort)?.sortedIndexes,
          letterOf: LibrarySorting.podcasts(sort)?.letterOf,
        ),
      ),
    );
  }

  /// Music → Playlists: the smart playlists, then the user's playlists.
  static ListSource playlists(BuildContext context) => _library(
    context,
    (RotorSpotify spotify) => PrefixedListSource(
      SmartPlaylists.items(spotify),
      CachedListSource<SpotifyPlaylist>(
        spotify.playlists,
        _playlist(spotify),
        // The rows depend on the user's ID, which may load later.
        remapOn: spotify.account,
      ),
    ),
  );

  /// Music → Artists: followed artists, A to Z.
  static ListSource artists(BuildContext context) => _library(
    context,
    (RotorSpotify spotify) => CachedListSource<SpotifyArtist>(
      spotify.followedArtists,
      _artist(spotify),
      sort: LibrarySorting.artistNames.sortedIndexes,
      letterOf: LibrarySorting.artistNames.letterOf,
    ),
  );

  /// Music → Albums: saved albums, in the order chosen in Settings →
  /// Sorting.
  static ListSource albums(BuildContext context) {
    final RotorSettings? settings = RotorSettings.maybeRead(context);
    return _library(
      context,
      (RotorSpotify spotify) => SettingSortedSource(
        list: SortedList.albums,
        settings: settings,
        build: (LibrarySort sort) => CachedListSource<SpotifyAlbum>(
          spotify.savedAlbums,
          _album(spotify, detail: _artistNames),
          sort: LibrarySorting.albums(sort)?.sortedIndexes,
          letterOf: LibrarySorting.albums(sort)?.letterOf,
        ),
      ),
    );
  }

  /// Music → Songs: the liked songs, in the order chosen in Settings →
  /// Sorting. A sorted list shows once every page loaded. A song plays in
  /// Liked Songs, like in [likedSongs], so Spotify goes on in saved order,
  /// not in this list's order.
  static ListSource songs(BuildContext context) {
    final RotorSettings? settings = RotorSettings.maybeRead(context);
    return _library(
      context,
      (RotorSpotify spotify) => SettingSortedSource(
        list: SortedList.songs,
        settings: settings,
        build: (LibrarySort sort) => CachedListSource<SpotifyTrack>(
          spotify.savedTracks,
          _likedSong(spotify),
          sort: LibrarySorting.songs(sort)?.sortedIndexes,
          letterOf: LibrarySorting.songs(sort)?.letterOf,
        ),
      ),
    );
  }

  /// Music → Liked Songs: most recently saved first. A song plays Liked
  /// Songs from that song.
  static ListSource likedSongs(BuildContext context) => _library(
    context,
    (RotorSpotify spotify) => CachedListSource<SpotifyTrack>(
      spotify.savedTracks,
      _likedSong(spotify),
    ),
  );

  /// The title of Main → Shuffle Songs, and of the screen it opens while
  /// logged out.
  static const String shuffleSongsTitle = 'Shuffle Songs';

  /// Main → Shuffle Songs: shuffle-plays the liked songs
  /// ([shuffleLikedSongs]) and opens Now Playing, like the hardware. If it
  /// fails, the menu stays and the error shows in the error bar.
  ///
  /// While not logged in (also while the login is still being checked, or
  /// without a [SpotifyScope]), it opens [shuffleSongsGate] instead, whose
  /// one row starts the login, as in Music.
  static void shuffleSongs(BuildContext context) {
    final RotorSpotify? spotify = SpotifyScope.maybeOf(context);
    if (spotify == null || !spotify.account.isLoggedIn) {
      unawaited(
        Navigator.of(context).push(ScreenRoute<void>(shuffleSongsGate)),
      );
      return;
    }
    _play(context, shuffleLikedSongs(spotify));
  }

  /// What Shuffle Songs opens while logged out: Log in to Spotify, and once
  /// logged in, a Shuffle Songs row that shuffle-plays.
  static const ListSpec shuffleSongsGate = ListSpec.source(
    title: shuffleSongsTitle,
    source: _shuffleSongsGate,
  );

  static ListSource _shuffleSongsGate(BuildContext context) => loginGate(
    context,
    (_) => StaticListSource(const <ListItem>[
      ListItem(
        title: shuffleSongsTitle,
        onSelect: shuffleSongs,
        startsPlayback: true,
      ),
    ]),
  );

  /// Picks the fallback track of [shuffleLikedSongs]. Tests replace it.
  @visibleForTesting
  static Random random = Random();

  /// All liked songs with shuffle on: `spotify:user:<id>:collection`, then
  /// [likedSongsAlternativeUri], as when a liked song is selected. Without
  /// the profile, only [likedSongsAlternativeUri]. If Spotify refuses both,
  /// a random liked song plays, picked from those loaded so far, if any.
  ///
  /// The request can also draw [RandomLikedSongs], for a player that can't
  /// shuffle the collection itself.
  static PlayRequest shuffleLikedSongs(RotorSpotify spotify) {
    final String? userId = spotify.account.profile?.id;
    final List<SpotifyTrack> loaded = spotify.savedTracks.items
        .where((SpotifyTrack track) => !track.isEpisode)
        .toList();
    final String? fallback = loaded.isEmpty
        ? null
        : loaded[random.nextInt(loaded.length)].uri;
    final ShuffleQueue queue = RandomLikedSongs(spotify, random);
    return userId == null
        ? PlayRequest.shuffle(
            likedSongsAlternativeUri,
            fallbackTrackUri: fallback,
            queue: queue,
          )
        : PlayRequest.shuffle(
            likedSongsUri(userId),
            alternativeContextUri: likedSongsAlternativeUri,
            fallbackTrackUri: fallback,
            queue: queue,
          );
  }

  /// The row in Settings → Spotify that logs out, after [confirmLogOut].
  static const String logOutTitle = 'Log Out';

  /// The title of the screen that asks before logging out.
  static const String confirmLogOutTitle = 'Log Out?';

  /// The row of [confirmLogOut] that goes back without logging out.
  static const String cancelTitle = 'Cancel';

  /// Asks before logging out of [account], as the iPod asks before a reset:
  /// Cancel first, so a stray press of the center button changes nothing,
  /// then Log Out. Either goes back to Settings → Spotify; MENU cancels.
  static ListSpec confirmLogOut(SpotifyAccount account) => ListSpec(
    title: confirmLogOutTitle,
    items: <ListItem>[
      ListItem(
        title: cancelTitle,
        onSelect: (BuildContext context) => Navigator.of(context).pop(),
      ),
      ListItem(
        title: logOutTitle,
        onSelect: (BuildContext context) {
          Navigator.of(context).pop();
          unawaited(account.logOut());
        },
      ),
    ],
  );

  /// Settings → Spotify: the account's name and Log Out, or Log In. Log
  /// Out asks first ([confirmLogOut]).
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
              title: logOutTitle,
              onSelect: (BuildContext context) {
                // While a logout runs, the row stays until it ends: asking
                // again would only offer the same logout twice.
                if (account.isBusy || !account.isLoggedIn) {
                  return;
                }
                unawaited(
                  Navigator.of(context)
                      .push(ScreenRoute<void>(confirmLogOut(account))),
                );
              },
              showsChevron: true,
            ),
          ],
          isLoading: account.isBusy,
          error: account.isBusy ? null : account.error,
          errorMessage: account.isBusy ? null : account.error,
        ),
        SpotifyLoginState.loggedOut => ListRows(
          items: <ListItem>[
            ListItem(
              title: 'Log In',
              onSelect: (_) => unawaited(account.logIn()),
            ),
          ],
          isLoading: account.isBusy,
          error: account.isBusy ? null : account.error,
          errorMessage: account.isBusy ? null : account.error,
        ),
      },
    );
  }

  /// The row of a song or episode: [detail] on the right, by default the
  /// artist, or an episode's [episodeDetail]. Selecting it plays what [play]
  /// returns, by default the track on its own, an episode from where the
  /// user left off. Holding the center button on a song opens its
  /// [LibraryOptions]. The art is [images], by default the track's own.
  static ListItem trackRow(
    SpotifyTrack track, {
    PlayRequest Function()? play,
    List<SpotifyImage>? images,
    String? Function(SpotifyTrack track)? detail,
    bool titleFirst = false,
    String? openedFrom,
  }) => ListItem(
    title: track.name,
    art: SpotifyArt(images ?? track.images),
    detail: detail != null
        ? detail(track)
        : track.isEpisode
        ? episodeDetail(track)
        : _nonEmpty(track.artistNames),
    titleFirst: titleFirst,
    onSelect: (BuildContext context) => _play(
      context,
      play?.call() ??
          PlayRequest.track(track.uri, resumeAt: track.resumePoint?.resumeAt),
    ),
    onHold: libraryOptions(track, images: images, openedFrom: openedFrom),
    explicit: track.explicit && !track.isEpisode,
  );

  /// How far the user got in an episode, for its row: "Played" once played
  /// to the end, the time left once started ("12 min left",
  /// "1 hr 5 min left"), else its length ("45:30").
  static String episodeDetail(SpotifyTrack track) {
    final SpotifyResumePoint? resume = track.resumePoint;
    if (resume == null) {
      return formatDuration(track.duration);
    }
    if (resume.fullyPlayed) {
      return 'Played';
    }
    if (resume.position <= Duration.zero) {
      return formatDuration(track.duration);
    }
    return timeLeft(track.duration - resume.position);
  }

  /// [left] in whole minutes, rounded up so a few seconds left still shows:
  /// "12 min left", "1 hr left", "1 hr 5 min left".
  static String timeLeft(Duration left) {
    final int minutes = max(1, (left.inSeconds / 60).ceil());
    final int hours = minutes ~/ 60;
    final int rest = minutes % 60;
    if (hours == 0) {
      return '$rest min left';
    }
    return rest == 0 ? '$hours hr left' : '$hours hr $rest min left';
  }

  /// What holding the center button on [track]'s row does: opens its
  /// [LibraryOptions] for a Spotify song, with [images] (or the track's
  /// own) in the art panel, as on its row, and its [GetInfo]; nothing for
  /// an episode or a local file, which can't be saved to the library.
  /// [openedFrom] is the album or artist whose songs the list shows, if any.
  static void Function(BuildContext context)? libraryOptions(
    SpotifyTrack track, {
    List<SpotifyImage>? images,
    String? openedFrom,
  }) => LibraryOptions.canSave(track.uri) && !track.isEpisode
      ? LibraryOptions.onHold(
          uri: track.uri,
          title: track.name,
          art: SpotifyArt(images ?? track.images),
          info: SongInfo(track),
          openedFrom: openedFrom,
        )
      : null;

  /// Plays [contextUri] (or, if Spotify refuses it, [alternativeContextUri])
  /// from [track], or the track on its own when there's no context or Rotor
  /// doesn't know where the track sits in it.
  ///
  /// [loaded] is the list loaded so far, in the context's order, to tell
  /// whether the track is in it more than once. With [withQueue], the
  /// request also lists up to [maxQueue] songs from [loaded] around the
  /// track, for a player that can't start the context by its URI.
  static PlayRequest playFrom(
    String? contextUri,
    SpotifyTrack track, {
    String? alternativeContextUri,
    Iterable<SpotifyTrack> loaded = const <SpotifyTrack>[],
    bool withQueue = false,
  }) {
    final int? position = track.position;
    if (contextUri == null || position == null) {
      return PlayRequest.track(
        track.uri,
        resumeAt: track.resumePoint?.resumeAt,
      );
    }
    final (List<String> queue, int queueIndex) = withQueue
        ? _queueAround(track, loaded)
        : (const <String>[], 0);
    return PlayRequest.inContext(
      contextUri: contextUri,
      trackUri: track.uri,
      index: position,
      trackName: track.name,
      alternativeContextUri: alternativeContextUri,
      resumeAt: track.resumePoint?.resumeAt,
      trackRepeats:
          loaded.where((SpotifyTrack other) => other.uri == track.uri).length >
          1,
      queueUris: queue,
      queueIndex: queueIndex,
    );
  }

  /// Plays [list] in order from [track], for a list Spotify has no URI for,
  /// such as a top list or the listening history: up to [maxQueue] of its
  /// songs around [track], as for Liked Songs. An episode, a local file or
  /// a track not in [list] plays on its own, as [trackRow] plays it.
  static PlayRequest playInList(
    SpotifyTrack track,
    Iterable<SpotifyTrack> list,
  ) {
    final List<SpotifyTrack> all = list.toList();
    final int at = _indexOf(track, all);
    if (!track.uri.startsWith('spotify:track:') || at < 0) {
      return PlayRequest.track(
        track.uri,
        resumeAt: track.resumePoint?.resumeAt,
      );
    }
    final (List<String> uris, int index) = _window(all, at);
    return PlayRequest.trackList(uris, index: index);
  }

  /// Plays [track] and goes on with the rest of its album, for a song found
  /// outside any list worth playing on, such as in search results.
  ///
  /// The track starts by its URI. Its number tells its likely place on the
  /// first disc only, as Spotify numbers the tracks of each disc from 1. A
  /// track without an album plays on its own. Either way, similar music may
  /// take the place of what follows ([PlayRequest.similarTo]).
  static PlayRequest playInAlbum(SpotifyTrack track) {
    final SpotifyAlbum? album = track.album;
    final int number = track.trackNumber ?? 0;
    final bool isPlaceKnown = number > 0 && (track.discNumber ?? 1) == 1;
    if (!track.uri.startsWith('spotify:track:')) {
      return PlayRequest.track(
        track.uri,
        resumeAt: track.resumePoint?.resumeAt,
      );
    }
    final SongName? similarTo = track.name.isEmpty || track.artists.isEmpty
        ? null
        : SongName(
            title: track.name,
            artists: <String>[
              for (final SpotifyArtist artist in track.artists) artist.name,
            ],
          );
    if (album == null) {
      return PlayRequest.track(track.uri, similarTo: similarTo);
    }
    return PlayRequest.inContext(
      contextUri: album.uri,
      trackUri: track.uri,
      index: isPlaceKnown ? number - 1 : null,
      isIndexCertain: false,
      trackName: track.name,
      similarTo: similarTo,
    );
  }

  /// The most songs [playFrom] lists for a queue.
  static const int maxQueue = 50;

  /// The most songs a queue lists before the track, when enough follow it.
  static const int maxQueueBefore = 10;

  /// Up to [maxQueue] songs of [loaded] around [track], and where [track] is
  /// among them. Up to [maxQueueBefore] come before it, more when too few
  /// follow it. Besides [track], only songs with a Spotify track URI are
  /// listed, as others can't be queued by URI. Without [track] in [loaded],
  /// the queue is the track alone.
  static (List<String>, int) _queueAround(
    SpotifyTrack track,
    Iterable<SpotifyTrack> loaded,
  ) {
    final List<SpotifyTrack> all = loaded.toList();
    final int at = _indexOf(track, all);
    if (at < 0) {
      return (<String>[track.uri], 0);
    }
    return _window(all, at);
  }

  /// Where [track] is in [all]: the same object, else the first with its
  /// URI and position. -1 when it isn't there.
  static int _indexOf(SpotifyTrack track, List<SpotifyTrack> all) {
    final int at = all.indexWhere(
      (SpotifyTrack other) => identical(other, track),
    );
    if (at >= 0) {
      return at;
    }
    return all.indexWhere(
      (SpotifyTrack other) =>
          other.uri == track.uri && other.position == track.position,
    );
  }

  /// Up to [maxQueue] songs of [all] around the one at [at], and where it
  /// is among them, as [_queueAround] lists them.
  static (List<String>, int) _window(List<SpotifyTrack> all, int at) {
    final SpotifyTrack track = all[at];
    bool queueable(SpotifyTrack other) =>
        other.uri.startsWith('spotify:track:');
    final List<String> before = <String>[
      for (int i = at - 1; i >= 0; i--)
        if (queueable(all[i])) all[i].uri,
    ];
    final List<String> after = <String>[
      for (int i = at + 1; i < all.length; i++)
        if (queueable(all[i])) all[i].uri,
    ];
    final int afterCount = after.length.clamp(
      0,
      maxQueue - 1 - before.length.clamp(0, maxQueueBefore),
    );
    final int beforeCount = before.length.clamp(0, maxQueue - 1 - afterCount);
    return (
      <String>[
        ...before.take(beforeCount).toList().reversed,
        track.uri,
        ...after.take(afterCount),
      ],
      beforeCount,
    );
  }

  /// Plays [album] from its first song in track order, with shuffle off,
  /// as selecting the first song of the album's screen does. [songs] are
  /// the album's songs loaded so far, in track order.
  static void playAlbum(
    BuildContext context,
    SpotifyAlbum album,
    List<SpotifyTrack> songs,
  ) {
    if (songs.isEmpty) {
      return;
    }
    _play(context, playFrom(album.uri, songs.first, loaded: songs));
  }

  /// The Spotify URI of the liked songs of user [userId]. Whether App
  /// Remote takes it as a context isn't documented, so
  /// [likedSongsAlternativeUri] is tried next.
  static String likedSongsUri(String userId) =>
      'spotify:user:$userId:collection';

  /// The liked songs as newer Spotify apps name them.
  static const String likedSongsAlternativeUri = 'spotify:collection:tracks';

  /// Starts [request] on the [Playback] above [context], if there is one,
  /// and opens Now Playing once it starts.
  static void _play(BuildContext context, PlayRequest request) =>
      unawaited(playAndOpenNowPlaying(context, request));

  /// The songs of [list], played as [contextUri], below a row that shuffles
  /// it, with [art] and what holding the center button on it does, [onHold].
  static ListSource _inContext(
    RotorSpotify spotify,
    String contextUri,
    CachedList<SpotifyTrack> list, {
    required ItemArt art,
    void Function(BuildContext context)? onHold,
    String? Function(SpotifyTrack track)? detail,
    bool Function(SpotifyTrack track)? titleFirst,
  }) => _shuffled(
    spotify,
    contextUri,
    CachedListSource<SpotifyTrack>(
      list,
      (SpotifyTrack track) => trackRow(
        track,
        play: () => playFrom(contextUri, track, loaded: list.items),
        detail: detail,
        titleFirst: titleFirst?.call(track) ?? false,
        openedFrom: contextUri,
      ),
    ),
    art: art,
    onHold: onHold,
    startsBelow: true,
  );

  /// [source] below a row that shuffles [uri], with [art] and [onHold].
  static ListSource _shuffled(
    RotorSpotify spotify,
    String uri,
    ListSource source, {
    required ItemArt art,
    void Function(BuildContext context)? onHold,
    bool startsBelow = false,
  }) => ShuffleListSource(
    source,
    ShuffleList.row(uri, art: art, onHold: onHold),
    account: spotify.account,
    startsBelow: startsBelow,
  );

  /// The detail of a song in [album]'s song list: its length, as on an
  /// iPod album, since every song shares the album's artist. A song whose
  /// artists differ from the album's, such as on a compilation or with a
  /// featured artist, or whose length is unknown, shows its artists
  /// instead.
  static String? albumTrackDetail(SpotifyAlbum album, SpotifyTrack track) {
    if (track.isEpisode) {
      return episodeDetail(track);
    }
    return _showsLength(album, track)
        ? formatDuration(track.duration)
        : _nonEmpty(track.artistNames);
  }

  /// Whether a song of [album] shows its length rather than its artists.
  static bool _showsLength(SpotifyAlbum album, SpotifyTrack track) {
    final Set<String> albumArtists = album.artists
        .map((SpotifyArtist artist) => artist.name)
        .toSet();
    final Set<String> trackArtists = track.artists
        .map((SpotifyArtist artist) => artist.name)
        .toSet();
    final bool sameArtists =
        trackArtists.isEmpty ||
        (trackArtists.length == albumArtists.length &&
            trackArtists.containsAll(albumArtists));
    // A song without a known length shows its artists rather than "0:00".
    return sameArtists && track.duration > Duration.zero;
  }

  /// A liked song's row: it plays Liked Songs from that song. Without the
  /// profile, Rotor doesn't know the user's ID, so it uses the collection
  /// URI that needs none.
  static ListItem Function(SpotifyTrack track) _likedSong(
    RotorSpotify spotify,
  ) =>
      (SpotifyTrack track) => trackRow(
        track,
        play: () {
          final String? userId = spotify.account.profile?.id;
          return playFrom(
            userId == null ? likedSongsAlternativeUri : likedSongsUri(userId),
            track,
            alternativeContextUri: userId == null
                ? null
                : likedSongsAlternativeUri,
            loaded: spotify.savedTracks.items,
            withQueue: true,
          );
        },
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
    return (SpotifyPlaylist playlist) {
      final String? userId = spotify.account.profile?.id;
      // Without the profile, Rotor can't tell, so it asks Spotify, which
      // answers 403 for a playlist it won't share.
      final bool readable = userId == null || playlist.itemsReadableBy(userId);
      if (!readable) {
        return unreadablePlaylist(playlist);
      }
      // Only counted when Rotor knows the songs can be listed.
      final int? count = userId != null ? playlist.totalItems : null;
      return ListItem(
        title: playlist.name,
        art: SpotifyArt(playlist.images),
        detail: count?.toString(),
        onHold: playlistOptions(playlist),
        opens: ListSpec.source(
          title: playlist.name,
          source: (_) => _inContext(
            spotify,
            playlist.uri,
            spotify.playlistTracks(playlist),
            art: SpotifyArt(playlist.images),
            onHold: playlistOptions(playlist),
          ),
        ),
      );
    };
  }

  /// The row of a playlist, as in Playlists, for other lists of playlists,
  /// such as search results.
  static ListItem Function(SpotifyPlaylist playlist) playlistRow(
    RotorSpotify spotify,
  ) => _playlist(spotify);

  /// The row of a liked song, as in Liked Songs: it plays Liked Songs from
  /// that song.
  static ListItem Function(SpotifyTrack track) likedSongRow(
    RotorSpotify spotify,
  ) => _likedSong(spotify);

  /// The row of an artist, as in Artists: it opens their discography
  /// ([artistMenu]).
  static ListItem Function(SpotifyArtist artist) artistRow(
    RotorSpotify spotify,
  ) => _artist(spotify);

  /// The row of an album, as in Albums, with the artist on the right: it
  /// opens the songs.
  static ListItem Function(SpotifyAlbum album) albumRow(RotorSpotify spotify) =>
      _album(spotify, detail: _artistNames);

  /// The row of a playlist whose songs Spotify won't share, the one place
  /// that handles such playlists: selecting it plays the whole playlist.
  /// A 403 for a playlist Rotor thought it could read shows
  /// [unreadablePlaylistMessage] instead of the songs.
  static ListItem unreadablePlaylist(SpotifyPlaylist playlist) => ListItem(
    title: playlist.name,
    art: SpotifyArt(playlist.images),
    onSelect: (BuildContext context) =>
        _play(context, PlayRequest.context(playlist.uri)),
    onHold: playlistOptions(playlist),
    startsPlayback: true,
  );

  /// What holding the center button on [playlist]'s row, or on Shuffle on its
  /// screen, does: opens its options, which only shuffle it, also when Spotify
  /// won't share its songs. Nothing for one known to have fewer than two.
  static void Function(BuildContext context)? playlistOptions(
    SpotifyPlaylist playlist,
  ) => switch (playlist.totalItems) {
    0 || 1 => null,
    _ => LibraryOptions.onHold(
      uri: playlist.uri,
      title: playlist.name,
      art: SpotifyArt(playlist.images),
    ),
  };

  static ListItem Function(SpotifyArtist artist) _artist(
    RotorSpotify spotify,
  ) =>
      (SpotifyArtist artist) => ListItem(
        title: artist.name,
        art: SpotifyArt(artist.images),
        onHold: artistOptions(artist),
        opens: ListSpec.source(
          title: artist.name,
          source: (_) => _shuffled(
            spotify,
            artist.uri,
            StaticListSource(artistMenu(spotify, artist)),
            art: SpotifyArt(artist.images),
            onHold: artistOptions(artist),
          ),
        ),
      );

  /// What holding the center button on [artist]'s row, or on any row of
  /// their own menu, does: opens the artist's [LibraryOptions].
  static void Function(BuildContext context) artistOptions(
    SpotifyArtist artist,
  ) => LibraryOptions.onHold(
    uri: artist.uri,
    title: artist.name,
    art: SpotifyArt(artist.images),
    info: ArtistInfo(artist),
  );

  static const String albumsInLibraryTitle = 'Albums in Library';
  static const String allAlbumsTitle = 'All Albums';
  static const String singlesTitle = 'Singles & EPs';
  static const String appearsOnTitle = 'Appears On';
  static const String allSongsTitle = 'All Songs';

  /// The fuller title of one of [artist]'s lists, the artist's name and
  /// [title], shown when it fits the title bar whole, or null for an artist
  /// without a name.
  static String? artistListTitle(SpotifyArtist artist, String title) =>
      artist.name.isEmpty ? null : '${artist.name} · $title';

  /// What a list of albums with none in it says.
  static const String noAlbumsMessage = 'No albums';

  /// What a list of songs with none in it says.
  static const String noSongsMessage = 'No songs';

  /// The rows of an artist's screen, below Shuffle: the saved albums by them,
  /// their albums, singles and EPs, the releases they appear on, and all of
  /// their songs. Each row has the artist's photo for the art panel, and
  /// each list it opens is titled with the artist as well when that fits
  /// the title bar ([artistListTitle]).
  static List<ListItem> artistMenu(RotorSpotify spotify, SpotifyArtist artist) {
    ListItem row(String title, ListSource Function() source) => ListItem(
      title: title,
      art: SpotifyArt(artist.images),
      onHold: artistOptions(artist),
      opens: ListSpec.source(
        title: title,
        longTitle: artistListTitle(artist, title),
        source: (_) => source(),
      ),
    );
    // Each group shows in Spotify's order, a page at a time, so a long list
    // never has to load in full before it shows.
    ListSource group(SpotifyAlbumGroup group) => CachedListSource<SpotifyAlbum>(
      spotify.artistAlbums(artist, group),
      _album(spotify, detail: _year),
      emptyMessage: noAlbumsMessage,
    );
    return <ListItem>[
      row(albumsInLibraryTitle, () => _albumsInLibrary(spotify, artist)),
      row(allAlbumsTitle, () => group(SpotifyAlbumGroup.album)),
      row(singlesTitle, () => group(SpotifyAlbumGroup.single)),
      row(appearsOnTitle, () => group(SpotifyAlbumGroup.appearsOn)),
      row(allSongsTitle, () => _allSongs(spotify, artist)),
    ];
  }

  /// The saved albums by [artist], newest first, shown once every saved
  /// album has loaded. They share the saved albums list with Albums.
  static ListSource _albumsInLibrary(
    RotorSpotify spotify,
    SpotifyArtist artist,
  ) {
    final CachedList<SpotifyAlbum> saved = spotify.savedAlbums;
    return DerivedListSource<SpotifyAlbum>(
      saved,
      select: (List<SpotifyAlbum> loaded) => saved.isComplete
          ? newestFirst(<SpotifyAlbum>[
              for (final SpotifyAlbum album in loaded)
                if (album.artists.any(
                  (SpotifyArtist other) => other.id == artist.id,
                ))
                  album,
            ])
          : const <SpotifyAlbum>[],
      row: _album(spotify, detail: _year),
      emptyMessage: noAlbumsMessage,
    );
  }

  /// [albums] by release date, newest first. Albums from the same date keep
  /// their order.
  static List<SpotifyAlbum> newestFirst(List<SpotifyAlbum> albums) =>
      <SpotifyAlbum>[for (final int i in _newestFirstOrder(albums)) albums[i]];

  static final List<int> Function(List<SpotifyAlbum> albums) _newestFirstOrder =
      sortedBy<SpotifyAlbum>(
        (SpotifyAlbum a, SpotifyAlbum b) => ArtistSongs.isNewer(a, b)
            ? -1
            : ArtistSongs.isNewer(b, a)
            ? 1
            : 0,
      );

  /// All Songs: a song plays its album from that song, as in the album.
  static ListSource _allSongs(RotorSpotify spotify, SpotifyArtist artist) {
    final CachedList<ArtistSong> list = spotify.artistSongs(artist);
    return CachedListSource<ArtistSong>(
      list,
      (ArtistSong song) => trackRow(
        song.track,
        images: song.album.images,
        // Every row is the artist's: the album tells versions apart.
        detail: (_) => _nonEmpty(song.album.name),
        openedFrom: artist.uri,
        play: () => playFrom(
          song.album.uri,
          song.track,
          loaded: <SpotifyTrack>[
            for (final ArtistSong other in list.items)
              if (other.album.uri == song.album.uri) other.track,
          ],
        ),
      ),
      emptyMessage: noSongsMessage,
    );
  }

  static ListItem Function(SpotifyAlbum album) _album(
    RotorSpotify spotify, {
    required String? Function(SpotifyAlbum album) detail,
  }) =>
      (SpotifyAlbum album) => ListItem(
        title: album.name,
        art: SpotifyArt(album.images),
        detail: detail(album),
        onHold: albumOptions(album),
        opens: ListSpec.source(
          title: album.name,
          source: (_) => _inContext(
            spotify,
            album.uri,
            spotify.albumTracks(album),
            art: SpotifyArt(album.images),
            onHold: albumOptions(album),
            detail: (SpotifyTrack track) => albumTrackDetail(album, track),
            titleFirst: (SpotifyTrack track) => !_showsLength(album, track),
          ),
        ),
      );

  /// What holding the center button on [album]'s row, or on Shuffle on its
  /// screen, does: opens its [LibraryOptions].
  static void Function(BuildContext context) albumOptions(SpotifyAlbum album) =>
      LibraryOptions.onHold(
        uri: album.uri,
        title: album.name,
        art: SpotifyArt(album.images),
        info: AlbumInfo(album),
      );

  static ListItem Function(SpotifyShow show) _show(RotorSpotify spotify) =>
      (SpotifyShow show) => ListItem(
        title: show.name,
        art: SpotifyArt(show.images),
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
