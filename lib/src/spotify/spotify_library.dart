import 'dart:math' as math;

import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

/// One page of a library list. Call [next] to load the following page only
/// when it is needed, since a library can hold thousands of songs.
class SpotifyPage<T> {
  SpotifyPage({
    required List<T> items,
    required this.total,
    Map<SpotifySkipReason, int> skippedByReason =
        const <SpotifySkipReason, int>{},
    this._next,
  }) : items = List<T>.unmodifiable(items),
       skippedByReason = Map<SpotifySkipReason, int>.unmodifiable(
         skippedByReason,
       );

  /// The items on this page that Rotor can show.
  final List<T> items;

  /// How many items the whole list has, as Spotify counts them, including
  /// the ones Rotor skips. Don't size a list from it: fewer items may load.
  final int total;

  /// How many entries on this page were skipped, by reason. Reasons with
  /// no skips are left out.
  final Map<SpotifySkipReason, int> skippedByReason;

  /// How many entries on this page were skipped: null entries, local files
  /// and unplayable tracks.
  int get skipped =>
      skippedByReason.values.fold(0, (int sum, int count) => sum + count);

  final Future<SpotifyPage<T>> Function()? _next;

  Future<SpotifyPage<T>>? _loadingNext;

  /// Whether there is another page.
  bool get hasNext => _next != null;

  /// Loads the next page. Calls made while it is loading share one request;
  /// after a failure, calling again retries. Fails with a [StateError] on
  /// the last page.
  Future<SpotifyPage<T>> next() {
    final Future<SpotifyPage<T>> Function()? next = _next;
    if (next == null) {
      return Future<SpotifyPage<T>>.error(StateError('This is the last page.'));
    }
    return _loadingNext ??= next().then(
      (SpotifyPage<T> page) => page,
      onError: (Object error, StackTrace stackTrace) {
        _loadingNext = null;
        return Future<SpotifyPage<T>>.error(error, stackTrace);
      },
    );
  }

  /// This page and then every following one, loaded one at a time as the
  /// stream is listened to.
  Stream<SpotifyPage<T>> andFollowing() async* {
    SpotifyPage<T> page = this;
    yield page;
    while (page.hasNext) {
      page = await page.next();
      yield page;
    }
  }
}

/// A saved album that came with the first page of its tracks, as
/// `GET /me/albums` sends them, so opening it needs no request for them.
/// The tracks carry the album without them.
///
/// The saved albums list keeps every album it loaded, so each holds up to
/// 50 tracks for the app session, unlike the detail lists, which the cache
/// limits.
class SpotifySavedAlbum extends SpotifyAlbum {
  SpotifySavedAlbum(SpotifyAlbum album, {required this.firstTracks})
    : super(
        id: album.id,
        uri: album.uri,
        name: album.name,
        artists: album.artists,
        images: album.images,
        totalTracks: album.totalTracks,
        releaseDate: album.releaseDate,
        addedAt: album.addedAt,
      );

  /// The first page of the album's tracks. Later pages load through
  /// [SpotifyPage.next].
  final SpotifyPage<SpotifyTrack> firstTracks;
}

/// Which of an artist's releases to list, as `GET /artists/{id}/albums`
/// groups them.
enum SpotifyAlbumGroup {
  /// The artist's albums.
  album('album'),

  /// The artist's singles and EPs.
  single('single'),

  /// Other artists' releases the artist appears on.
  appearsOn('appears_on');

  const SpotifyAlbumGroup(this.apiValue);

  /// The value of the `include_groups` parameter.
  final String apiValue;
}

/// The user's Spotify library. Every method returns the first page of a
/// list; later pages load through [SpotifyPage.next].
///
/// The real implementation is [SpotifyWebLibrary]; tests use a fake.
/// Methods throw `SpotifyApiException`s and `SpotifyAuthException`s.
abstract interface class SpotifyLibrary {
  /// The permission for adding artists to the library and removing them.
  static const String followModifyScope = 'user-follow-modify';

  /// Playlists the user owns or follows, in the order of the Spotify app.
  Future<SpotifyPage<SpotifyPlaylist>> playlists();

  /// The songs and episodes of a playlist the user owns or collaborates on.
  /// Other playlists throw [SpotifyPlaylistNotReadable]; check
  /// [SpotifyPlaylist.itemsReadableBy] first.
  Future<SpotifyPage<SpotifyTrack>> playlistTracks(String playlistId);

  /// Liked songs, most recently saved first.
  Future<SpotifyPage<SpotifyTrack>> savedTracks();

  /// The page of [savedTracks] that starts at [offset], as Spotify counts
  /// them, skipped entries included. Past the end, it has no items.
  Future<SpotifyPage<SpotifyTrack>> savedTracksFrom(int offset);

  /// The song with Spotify ID [id], with its album and every artist.
  Future<SpotifyTrack> track(String id);

  /// Saved albums, most recently saved first.
  Future<SpotifyPage<SpotifyAlbum>> savedAlbums();

  /// The songs of [album], in album order. Each track carries [album].
  Future<SpotifyPage<SpotifyTrack>> albumTracks(SpotifyAlbum album);

  /// Followed artists.
  Future<SpotifyPage<SpotifyArtist>> followedArtists();

  /// Saved podcasts.
  Future<SpotifyPage<SpotifyShow>> savedShows();

  /// The releases of [artist] in [group], in Spotify's order: newest
  /// first for albums and singles, an order of Spotify's own for the
  /// releases the artist appears on.
  Future<SpotifyPage<SpotifyAlbum>> artistAlbums(
    SpotifyArtist artist,
    SpotifyAlbumGroup group,
  );

  /// The episodes of [show], newest first. Each episode carries the show's
  /// name as its artist.
  Future<SpotifyPage<SpotifyTrack>> showEpisodes(SpotifyShow show);

  /// Whether the song, album or artist with Spotify URI [uri] is in the
  /// library. Throws [SpotifyPermissionMissing] when the login may not read it.
  Future<bool> isInLibrary(String uri);

  /// Adds the song, album or artist with Spotify URI [uri] to the library:
  /// an artist in the library is one the user follows. Throws
  /// [SpotifyPermissionMissing] when the login may not change it.
  Future<void> addToLibrary(String uri);

  /// Removes the song, album or artist with Spotify URI [uri] from it.
  /// Throws [SpotifyPermissionMissing] when the login may not change it.
  Future<void> removeFromLibrary(String uri);
}

/// [SpotifyLibrary] backed by the Web API.
class SpotifyWebLibrary implements SpotifyLibrary {
  const SpotifyWebLibrary(this.api, {this.pageSize = maxPageSize});

  /// The largest page Spotify returns for these endpoints.
  static const int maxPageSize = 50;

  /// The largest page Spotify returns for an artist's albums.
  static const int maxArtistAlbumsPageSize = 10;

  final SpotifyWebApi api;

  /// Items per request, at most [maxPageSize].
  final int pageSize;

  @override
  Future<SpotifyPage<SpotifyPlaylist>> playlists() =>
      _first('me/playlists', SpotifyPlaylist.tryParse);

  @override
  Future<SpotifyPage<SpotifyTrack>> playlistTracks(String playlistId) => _first(
    'playlists/${Uri.encodeComponent(playlistId)}/items',
    _playlistItem,
    query: <String, String>{
      'additional_types': 'track,episode',
      'market': _fromToken,
    },
    // Spotify answers 403 for playlists the user doesn't own or collaborate
    // on. On the first page, Spotify might also mean the account itself
    // isn't allowed, but the playlist list loaded, so that's unlikely.
    onForbidden: const SpotifyPlaylistNotReadable(),
    skipReason: _playlistItemSkipReason,
    positioned: _trackAt,
  );

  @override
  Future<SpotifyPage<SpotifyTrack>> savedTracks() => _savedTracks();

  @override
  Future<SpotifyPage<SpotifyTrack>> savedTracksFrom(int offset) =>
      _savedTracks(<String, String>{'offset': '$offset'});

  Future<SpotifyPage<SpotifyTrack>> _savedTracks([
    Map<String, String> query = const <String, String>{},
  ]) => _first(
    'me/tracks',
    _savedTrack,
    query: <String, String>{'market': _fromToken, ...query},
    skipReason: (Object? item) =>
        _trackSkipReason(item is Map<String, Object?> ? item['track'] : null),
    positioned: _trackAt,
  );

  @override
  Future<SpotifyTrack> track(String id) async =>
      // Without a market, Spotify doesn't say whether the song can play, so
      // one that can't still has its album and artists.
      SpotifyTrack.tryParse(
        await api.getJson(api.endpoint('tracks/${Uri.encodeComponent(id)}')),
      ) ??
      (throw const SpotifyUnexpectedResponse());

  /// Saved albums. Spotify sends the first tracks of each album with it,
  /// so an album that came with tracks is a [SpotifySavedAlbum] holding
  /// them as its [SpotifySavedAlbum.firstTracks].
  @override
  Future<SpotifyPage<SpotifyAlbum>> savedAlbums() => _first(
    'me/albums',
    _savedAlbum,
    query: <String, String>{'market': _fromToken},
  );

  @override
  Future<SpotifyPage<SpotifyTrack>> albumTracks(SpotifyAlbum album) => _first(
    _albumTracksPath(album),
    (Object? item) => SpotifyTrack.tryParse(item, album: album),
    query: <String, String>{'market': _fromToken},
    skipReason: _trackSkipReason,
    positioned: _trackAt,
  );

  static String _albumTracksPath(SpotifyAlbum album) =>
      'albums/${Uri.encodeComponent(album.id)}/tracks';

  SpotifyAlbum? _savedAlbum(Object? item) {
    final Object? json = item is Map<String, Object?> ? item['album'] : null;
    final Object? addedAt = item is Map<String, Object?>
        ? item['added_at']
        : null;
    final SpotifyAlbum? album = SpotifyAlbum.tryParse(
      json,
      addedAt: addedAt is String ? DateTime.tryParse(addedAt)?.toUtc() : null,
    );
    if (album == null || json is! Map<String, Object?>) {
      return album;
    }
    final SpotifyPage<SpotifyTrack>? tracks = _embeddedTracks(
      album,
      json['tracks'],
    );
    return tracks == null
        ? album
        : SpotifySavedAlbum(album, firstTracks: tracks);
  }

  /// The first page of [album]'s tracks from the `tracks` paging object
  /// Spotify sends inside a saved album, or null if it's missing, empty,
  /// not the first page, or doesn't say which tracks can play, so the
  /// tracks are requested as for any album.
  SpotifyPage<SpotifyTrack>? _embeddedTracks(
    SpotifyAlbum album,
    Object? paging,
  ) {
    if (paging is! Map<String, Object?>) {
      return null;
    }
    final Object? entries = paging['items'];
    final Object? offset = paging['offset'];
    if (entries is! List<Object?> ||
        entries.isEmpty ||
        (offset != null && offset != 0) ||
        !entries.every(_saysIfPlayable)) {
      return null;
    }
    final Object? href = paging['href'];
    final Uri? url = href is String ? Uri.tryParse(href) : null;
    return _page(
      paging,
      _Listing<SpotifyTrack>(
        (Object? item) => SpotifyTrack.tryParse(item, album: album),
        skipReason: _trackSkipReason,
        positioned: _trackAt,
        // Spotify only says whether a track can play when a market is
        // given, and the link to the next page may leave it out.
        nextQuery: const <String, String>{'market': _fromToken},
      ),
      <Uri>{url ?? api.endpoint(_albumTracksPath(album))},
      0,
    );
  }

  @override
  Future<SpotifyPage<SpotifyArtist>> followedArtists() => _first(
    'me/following',
    SpotifyArtist.tryParse,
    query: <String, String>{'type': 'artist'},
    // This list is cursor-paged and wrapped in an `artists` object.
    wrappedIn: 'artists',
  );

  @override
  Future<SpotifyPage<SpotifyShow>> savedShows() => _first(
    'me/shows',
    (Object? item) => _field(item, 'show', SpotifyShow.tryParse),
  );

  @override
  Future<SpotifyPage<SpotifyAlbum>> artistAlbums(
    SpotifyArtist artist,
    SpotifyAlbumGroup group,
  ) => _first(
    'artists/${Uri.encodeComponent(artist.id)}/albums',
    SpotifyAlbum.tryParse,
    query: <String, String>{
      'include_groups': group.apiValue,
      'market': _fromToken,
    },
    maxLimit: maxArtistAlbumsPageSize,
  );

  @override
  Future<SpotifyPage<SpotifyTrack>> showEpisodes(SpotifyShow show) => _first(
    'shows/${Uri.encodeComponent(show.id)}/episodes',
    (Object? item) => SpotifyTrack.tryParse(item, show: show),
    query: <String, String>{'market': _fromToken},
    skipReason: _trackSkipReason,
    positioned: _trackAt,
  );

  @override
  Future<bool> isInLibrary(String uri) async {
    final Object? json = await _library(
      _isArtist(uri) ? 'user-follow-read' : 'user-library-read',
      () => api.getJsonValue(_libraryUrl('me/library/contains', uri)),
    );
    // One flag per URI asked about, in order.
    if (json is! List<Object?> || json.length != 1 || json.single is! bool) {
      throw const SpotifyUnexpectedResponse();
    }
    return json.single! as bool;
  }

  @override
  Future<void> addToLibrary(String uri) => _library(
    _changeScope(uri),
    () => api.send('PUT', _libraryUrl('me/library', uri)),
  );

  @override
  Future<void> removeFromLibrary(String uri) => _library(
    _changeScope(uri),
    () => api.send('DELETE', _libraryUrl('me/library', uri)),
  );

  static bool _isArtist(String uri) => uri.startsWith('spotify:artist:');

  /// The permission that changing the item with [uri] needs: an artist in
  /// the library is one the user follows, which has permissions of its own.
  static String _changeScope(String uri) =>
      _isArtist(uri) ? SpotifyLibrary.followModifyScope : 'user-library-modify';

  Uri _libraryUrl(String path, String uri) =>
      api.endpoint(path, <String, String>{'uris': uri});

  /// Runs a library request, which needs the permission [scope]. A 403
  /// means the login lacks it, which only logging in again can grant, when
  /// Spotify says it's about a scope, or when the login's stored grant
  /// doesn't include [scope]. Any other 403 stays as it is.
  Future<T> _library<T>(String scope, Future<T> Function() request) async {
    try {
      return await request();
    } on SpotifyApiForbidden catch (error) {
      if (error.isMissingScope) {
        throw const SpotifyPermissionMissing();
      }
      final Set<String>? granted = await api.auth.grantedScopes();
      if (granted != null && !granted.contains(scope)) {
        throw const SpotifyPermissionMissing();
      }
      rethrow;
    }
  }

  /// The user's country. Spotify only says whether a track can play
  /// (`is_playable`) when a market is given.
  static const String _fromToken = 'from_token';

  Future<SpotifyPage<T>> _first<T>(
    String path,
    T? Function(Object? item) parse, {
    Map<String, String> query = const <String, String>{},
    String? wrappedIn,
    SpotifyApiException? onForbidden,
    SpotifySkipReason Function(Object? item)? skipReason,
    T Function(T item, int position)? positioned,
    int maxLimit = maxPageSize,
  }) => _load(
    api.endpoint(path, <String, String>{
      ...query,
      'limit': '${math.min(pageSize, maxLimit)}',
    }),
    _Listing<T>(
      parse,
      wrappedIn: wrappedIn,
      onForbidden: onForbidden,
      skipReason: skipReason,
      positioned: positioned,
    ),
    <Uri>{},
    0,
  );

  /// Loads the page at [url]. [visited] holds the URLs of the pages before
  /// it, so a bad response that links in a cycle can't page forever.
  /// [start] is the position of the page's first entry, unless Spotify says
  /// otherwise (`offset`).
  Future<SpotifyPage<T>> _load<T>(
    Uri url,
    _Listing<T> listing,
    Set<Uri> visited,
    int start,
  ) async {
    visited.add(url);
    final Map<String, Object?> body;
    try {
      body = await api.getJson(url);
    } on SpotifyApiForbidden {
      throw listing.onForbidden ?? const SpotifyApiForbidden();
    }
    final String? wrappedIn = listing.wrappedIn;
    return _page(
          wrappedIn == null ? body : body[wrappedIn],
          listing,
          visited,
          start,
        ) ??
        (throw const SpotifyUnexpectedResponse());
  }

  /// The page in the paging object [paging], or null if it isn't one.
  /// [visited] holds the URLs of this page and the ones before it.
  SpotifyPage<T>? _page<T>(
    Object? paging,
    _Listing<T> listing,
    Set<Uri> visited,
    int start,
  ) {
    if (paging is! Map<String, Object?>) {
      return null;
    }
    final Object? entries = paging['items'];
    final Object? total = paging['total'];
    if (entries is! List<Object?> || total is! int) {
      return null;
    }
    final List<T> items = <T>[];
    final Map<SpotifySkipReason, int> skipped = <SpotifySkipReason, int>{};
    final Object? offset = paging['offset'];
    final int first = offset is int ? offset : start;
    final T Function(T item, int position)? positioned = listing.positioned;
    for (int i = 0; i < entries.length; i++) {
      final Object? entry = entries[i];
      final T? item = listing.parse(entry);
      if (item == null) {
        final SpotifySkipReason reason = listing.skipReason(entry);
        skipped[reason] = (skipped[reason] ?? 0) + 1;
      } else {
        items.add(positioned == null ? item : positioned(item, first + i));
      }
    }
    final Object? next = paging['next'];
    final Uri? nextUrl = listing.withNextQuery(
      next is String ? Uri.tryParse(next) : null,
    );
    // Stop on an empty page, a link to a page already loaded, or more pages
    // than the list could fill (every real page has at least one entry).
    final bool hasNext =
        nextUrl != null &&
        entries.isNotEmpty &&
        !visited.contains(nextUrl) &&
        visited.length < total;
    return SpotifyPage<T>(
      items: items,
      total: total,
      skippedByReason: skipped,
      next: hasNext
          ? () => _load(nextUrl, listing, visited, first + entries.length)
          : null,
    );
  }

  /// Whether a track entry says whether it can play: `is_playable` or
  /// `restrictions` (Track Relinking was applied), or it's a local file.
  /// Spotify doesn't list `GET /me/albums` among the endpoints that relink,
  /// so without these Rotor can't hide the tracks that can't play.
  static bool _saysIfPlayable(Object? entry) =>
      entry is Map<String, Object?> &&
      (entry.containsKey('is_playable') ||
          entry['restrictions'] != null ||
          entry['is_local'] == true);

  static SpotifySkipReason _trackSkipReason(Object? json) =>
      SpotifyTrack.skipReason(json) ?? SpotifySkipReason.missingId;

  static SpotifySkipReason _playlistItemSkipReason(Object? item) {
    if (item is! Map<String, Object?>) {
      return SpotifySkipReason.nullItem;
    }
    if (item['is_local'] == true) {
      return SpotifySkipReason.localFile;
    }
    return _trackSkipReason(item['item'] ?? item['track']);
  }

  static SpotifyTrack? _playlistItem(Object? item) {
    if (item is! Map<String, Object?> || item['is_local'] == true) {
      return null;
    }
    // `item` replaced `track` in 2026; read either.
    return SpotifyTrack.tryParse(item['item'] ?? item['track']);
  }

  /// A liked song entry: the track, with when it was saved.
  static SpotifyTrack? _savedTrack(Object? item) {
    if (item is! Map<String, Object?>) {
      return null;
    }
    final Object? addedAt = item['added_at'];
    return SpotifyTrack.tryParse(
      item['track'],
      addedAt: addedAt is String ? DateTime.tryParse(addedAt)?.toUtc() : null,
    );
  }

  static SpotifyTrack _trackAt(SpotifyTrack track, int position) =>
      track.atPosition(position);

  static T? _field<T>(
    Object? item,
    String key,
    T? Function(Object? json) parse,
  ) => item is Map<String, Object?> ? parse(item[key]) : null;
}

/// How to read one kind of list.
class _Listing<T> {
  const _Listing(
    this.parse, {
    this.wrappedIn,
    this.onForbidden,
    this._skipReason,
    this.positioned,
    this.nextQuery = const <String, String>{},
  });

  /// Query parameters added to the link to the next page where it leaves
  /// them out.
  final Map<String, String> nextQuery;

  /// [next] with the [nextQuery] parameters it's missing.
  Uri? withNextQuery(Uri? next) {
    if (next == null ||
        nextQuery.keys.every(next.queryParameters.containsKey)) {
      return next;
    }
    return next.replace(
      queryParameters: <String, String>{
        ...next.queryParameters,
        for (final MapEntry<String, String> entry in nextQuery.entries)
          if (!next.queryParameters.containsKey(entry.key))
            entry.key: entry.value,
      },
    );
  }

  final T? Function(Object? item) parse;

  final SpotifySkipReason Function(Object? item)? _skipReason;

  /// Why [parse] rejected [item].
  SpotifySkipReason skipReason(Object? item) =>
      _skipReason?.call(item) ??
      (item == null ? SpotifySkipReason.nullItem : SpotifySkipReason.missingId);

  /// The key the paging object is wrapped in, if any.
  final String? wrappedIn;

  /// Thrown instead of [SpotifyApiForbidden] when this list answers 403.
  final SpotifyApiException? onForbidden;

  /// Records an item's position in the list, counting skipped entries.
  final T Function(T item, int position)? positioned;
}
