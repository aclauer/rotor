import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_web_api.dart';

/// One page of a library list. Call [next] to load the following page only
/// when it is needed, since a library can hold thousands of songs.
class SpotifyPage<T> {
  SpotifyPage({
    required List<T> items,
    required this.total,
    this.skipped = 0,
    this._next,
  }) : items = List<T>.unmodifiable(items);

  /// The items on this page that Rotor can show.
  final List<T> items;

  /// How many items the whole list has, as Spotify counts them (including
  /// the ones Rotor skips).
  final int total;

  /// How many entries on this page were skipped: null entries, local files
  /// and unplayable tracks.
  final int skipped;

  final Future<SpotifyPage<T>> Function()? _next;

  /// Whether there is another page.
  bool get hasNext => _next != null;

  /// Loads the next page. Throws a [StateError] on the last page.
  Future<SpotifyPage<T>> next() {
    final Future<SpotifyPage<T>> Function()? next = _next;
    if (next == null) {
      throw StateError('This is the last page.');
    }
    return next();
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

/// The user's Spotify library. Every method returns the first page of a
/// list; later pages load through [SpotifyPage.next].
///
/// The real implementation is [SpotifyWebLibrary]; tests use a fake.
/// Methods throw `SpotifyApiException`s and `SpotifyAuthException`s.
abstract interface class SpotifyLibrary {
  /// Playlists the user owns or follows, in the order of the Spotify app.
  Future<SpotifyPage<SpotifyPlaylist>> playlists();

  /// The songs and episodes of a playlist the user owns or collaborates on.
  /// Other playlists throw [SpotifyApiForbidden].
  Future<SpotifyPage<SpotifyTrack>> playlistTracks(String playlistId);

  /// Liked songs, most recently saved first.
  Future<SpotifyPage<SpotifyTrack>> savedTracks();

  /// Saved albums, most recently saved first.
  Future<SpotifyPage<SpotifyAlbum>> savedAlbums();

  /// The songs of [album], in album order. Each track carries [album].
  Future<SpotifyPage<SpotifyTrack>> albumTracks(SpotifyAlbum album);

  /// Followed artists.
  Future<SpotifyPage<SpotifyArtist>> followedArtists();

  /// Saved podcasts.
  Future<SpotifyPage<SpotifyShow>> savedShows();
}

/// [SpotifyLibrary] backed by the Web API.
class SpotifyWebLibrary implements SpotifyLibrary {
  const SpotifyWebLibrary(this.api, {this.pageSize = maxPageSize});

  /// The largest page Spotify returns for these endpoints.
  static const int maxPageSize = 50;

  final SpotifyWebApi api;

  /// Items per request, at most [maxPageSize].
  final int pageSize;

  @override
  Future<SpotifyPage<SpotifyPlaylist>> playlists() =>
      _first('me/playlists', SpotifyPlaylist.tryParse);

  @override
  Future<SpotifyPage<SpotifyTrack>> playlistTracks(String playlistId) async {
    try {
      return await _first(
        'playlists/${Uri.encodeComponent(playlistId)}/items',
        _playlistItem,
        query: <String, String>{'additional_types': 'track,episode'},
      );
    } on SpotifyApiForbidden {
      throw const SpotifyApiForbidden(
        'Spotify only shares the songs of playlists you own or '
        'collaborate on.',
      );
    }
  }

  @override
  Future<SpotifyPage<SpotifyTrack>> savedTracks() => _first(
    'me/tracks',
    (Object? item) => _field(item, 'track', SpotifyTrack.tryParse),
  );

  @override
  Future<SpotifyPage<SpotifyAlbum>> savedAlbums() => _first(
    'me/albums',
    (Object? item) => _field(item, 'album', SpotifyAlbum.tryParse),
  );

  @override
  Future<SpotifyPage<SpotifyTrack>> albumTracks(SpotifyAlbum album) => _first(
    'albums/${Uri.encodeComponent(album.id)}/tracks',
    (Object? item) => SpotifyTrack.tryParse(item, album: album),
  );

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

  Future<SpotifyPage<T>> _first<T>(
    String path,
    T? Function(Object? item) parse, {
    Map<String, String> query = const <String, String>{},
    String? wrappedIn,
  }) => _load(
    api.endpoint(path, <String, String>{...query, 'limit': '$pageSize'}),
    parse,
    wrappedIn,
  );

  Future<SpotifyPage<T>> _load<T>(
    Uri url,
    T? Function(Object? item) parse,
    String? wrappedIn,
  ) async {
    final Map<String, Object?> body = await api.getJson(url);
    final Object? paging = wrappedIn == null ? body : body[wrappedIn];
    if (paging is! Map<String, Object?>) {
      throw const SpotifyUnexpectedResponse();
    }
    final Object? entries = paging['items'];
    final Object? total = paging['total'];
    if (entries is! List<Object?> || total is! int) {
      throw const SpotifyUnexpectedResponse();
    }
    final List<T> items = <T>[];
    int skipped = 0;
    for (final Object? entry in entries) {
      final T? item = parse(entry);
      if (item == null) {
        skipped++;
      } else {
        items.add(item);
      }
    }
    final Object? next = paging['next'];
    final Uri? nextUrl = next is String ? Uri.tryParse(next) : null;
    // An empty page or a link back to this page would never end.
    final bool hasNext =
        nextUrl != null && entries.isNotEmpty && nextUrl != url;
    return SpotifyPage<T>(
      items: items,
      total: total,
      skipped: skipped,
      next: hasNext ? () => _load(nextUrl, parse, wrappedIn) : null,
    );
  }

  static SpotifyTrack? _playlistItem(Object? item) {
    if (item is! Map<String, Object?> || item['is_local'] == true) {
      return null;
    }
    // `item` replaced `track` in 2026; read either.
    return SpotifyTrack.tryParse(item['item'] ?? item['track']);
  }

  static T? _field<T>(
    Object? item,
    String key,
    T? Function(Object? json) parse,
  ) => item is Map<String, Object?> ? parse(item[key]) : null;
}
