/// Small, immutable views of Spotify Web API objects, holding only what the
/// menus and Now Playing need.
///
/// Each `tryParse` returns null for JSON that can't be shown or played: null
/// items, local files, unplayable tracks and objects without an ID or URI.
library;

/// Why a library entry was skipped instead of shown.
enum SpotifySkipReason {
  /// The entry, or the object in it, was null.
  nullItem,

  /// A local file, which Spotify can't play through Rotor.
  localFile,

  /// Spotify says it can't play (`is_playable: false`).
  notPlayable,

  /// Spotify sent `restrictions` (market, product or explicit).
  restricted,

  /// It had no ID or URI.
  missingId,
}

/// One size of a cover or artist image.
class SpotifyImage {
  const SpotifyImage({required this.url, this.width, this.height});

  final String url;

  /// In pixels, when Spotify says.
  final int? width;
  final int? height;

  static SpotifyImage? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final String? url = _string(json['url']);
    if (url == null) {
      return null;
    }
    return SpotifyImage(
      url: url,
      width: _int(json['width']),
      height: _int(json['height']),
    );
  }

  /// The smallest of [images] that is at least [size] pixels wide, else the
  /// largest one, or null when there are none. Images without a size count
  /// as large enough.
  static SpotifyImage? pick(List<SpotifyImage> images, {required int size}) {
    int widthOf(SpotifyImage image) => image.width ?? size;
    SpotifyImage? smallestLargeEnough;
    SpotifyImage? largest;
    for (final SpotifyImage image in images) {
      final int width = widthOf(image);
      if (width >= size &&
          (smallestLargeEnough == null ||
              width < widthOf(smallestLargeEnough))) {
        smallestLargeEnough = image;
      }
      if (largest == null || width > widthOf(largest)) {
        largest = image;
      }
    }
    return smallestLargeEnough ?? largest;
  }
}

/// An artist: a followed one with [images], or one credited on a track or an
/// album, which has none.
class SpotifyArtist {
  SpotifyArtist({
    required this.id,
    required this.uri,
    required this.name,
    List<SpotifyImage> images = const <SpotifyImage>[],
  }) : images = List<SpotifyImage>.unmodifiable(images);

  final String id;
  final String uri;
  final String name;

  /// Widest first, as Spotify sends them.
  final List<SpotifyImage> images;

  static SpotifyArtist? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final String? id = _string(json['id']);
    final String? uri = _string(json['uri']);
    if (id == null || uri == null) {
      return null;
    }
    return SpotifyArtist(
      id: id,
      uri: uri,
      name: _string(json['name']) ?? '',
      images: _images(json['images']),
    );
  }
}

/// An album, saved or as the album of a track.
class SpotifyAlbum {
  SpotifyAlbum({
    required this.id,
    required this.uri,
    required this.name,
    List<SpotifyArtist> artists = const <SpotifyArtist>[],
    List<SpotifyImage> images = const <SpotifyImage>[],
    this.totalTracks,
    this.releaseDate,
    this.addedAt,
  }) : artists = List<SpotifyArtist>.unmodifiable(artists),
       images = List<SpotifyImage>.unmodifiable(images);

  final String id;
  final String uri;
  final String name;
  final List<SpotifyArtist> artists;

  /// The cover, widest first.
  final List<SpotifyImage> images;

  final int? totalTracks;

  /// As Spotify sends it: `2004`, `2004-10` or `2004-10-04`.
  final String? releaseDate;

  /// When the user saved the album, in UTC, for an album from the saved
  /// albums. Null for other lists.
  final DateTime? addedAt;

  /// Parses an album object. A saved album's save time comes from the
  /// entry around it, so pass it as [addedAt].
  static SpotifyAlbum? tryParse(Object? json, {DateTime? addedAt}) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final String? id = _string(json['id']);
    final String? uri = _string(json['uri']);
    if (id == null || uri == null) {
      return null;
    }
    return SpotifyAlbum(
      addedAt: addedAt,
      id: id,
      uri: uri,
      name: _string(json['name']) ?? '',
      artists: _artists(json['artists']),
      images: _images(json['images']),
      totalTracks: _int(json['total_tracks']),
      releaseDate: _string(json['release_date']),
    );
  }
}

/// A song, or a podcast episode in a playlist ([isEpisode]).
class SpotifyTrack {
  SpotifyTrack({
    required this.id,
    required this.uri,
    required this.name,
    required this.duration,
    List<SpotifyArtist> artists = const <SpotifyArtist>[],
    this.album,
    List<SpotifyImage> images = const <SpotifyImage>[],
    this.addedAt,
    this.isEpisode = false,
    this.position,
    this.resumePoint,
    this.explicit = false,
    this.discNumber,
    this.trackNumber,
  }) : artists = List<SpotifyArtist>.unmodifiable(artists),
       images = List<SpotifyImage>.unmodifiable(images);

  final String id;
  final String uri;
  final String name;
  final Duration duration;
  final List<SpotifyArtist> artists;

  /// The album, or null for an episode.
  final SpotifyAlbum? album;

  /// The album cover, or the episode's image, widest first.
  final List<SpotifyImage> images;

  /// Whether this is a podcast episode rather than a song.
  final bool isEpisode;

  /// When the user liked the song, in UTC, for a song from the liked songs.
  /// Null for other lists.
  final DateTime? addedAt;

  /// Where the track sits in the list it was loaded from (a playlist, an
  /// album or the liked songs), from 0, as Spotify counts: entries Rotor
  /// skips, such as local files, count too. Playing the list from this
  /// track uses it. Null when unknown.
  final int? position;

  /// How far the user got in an episode, or null for a song, or when
  /// Spotify didn't say (it needs the `user-read-playback-position` scope).
  final SpotifyResumePoint? resumePoint;

  /// Whether Spotify marks the track as explicit.
  final bool explicit;

  /// The disc of the album the song is on, from 1, when Spotify says.
  final int? discNumber;

  /// Where the song sits on its disc, from 1, when Spotify says.
  final int? trackNumber;

  /// This track at [position] in its list.
  SpotifyTrack atPosition(int position) => _copy(position, addedAt);

  /// This track as a liked song added at [time]. Where it sits in the
  /// liked songs isn't known until Spotify lists it.
  SpotifyTrack savedAt(DateTime time) => _copy(null, time);

  SpotifyTrack _copy(int? position, DateTime? addedAt) => SpotifyTrack(
    id: id,
    uri: uri,
    name: name,
    duration: duration,
    artists: artists,
    album: album,
    images: images,
    addedAt: addedAt,
    isEpisode: isEpisode,
    position: position,
    resumePoint: resumePoint,
    explicit: explicit,
    discNumber: discNumber,
    trackNumber: trackNumber,
  );

  /// The credited artists, joined for a list row. For an episode, the
  /// show's name.
  String get artistNames =>
      artists.map((SpotifyArtist artist) => artist.name).join(', ');

  /// Why [tryParse] skips this track or episode JSON, or null if it doesn't.
  static SpotifySkipReason? skipReason(Object? json) {
    if (json is! Map<String, Object?>) {
      return SpotifySkipReason.nullItem;
    }
    if (json['is_local'] == true) {
      return SpotifySkipReason.localFile;
    }
    if (json['is_playable'] == false) {
      return SpotifySkipReason.notPlayable;
    }
    if (json['restrictions'] != null) {
      return SpotifySkipReason.restricted;
    }
    if (_string(json['id']) == null || _string(json['uri']) == null) {
      return SpotifySkipReason.missingId;
    }
    return null;
  }

  /// Parses a track or episode object. Tracks from an album's track list
  /// have no album of their own, so pass it as [album]; episodes from a
  /// show's episode list have no show, so pass it as [show]. A liked song's
  /// save time comes from the entry around it, so pass it as [addedAt].
  static SpotifyTrack? tryParse(
    Object? json, {
    SpotifyAlbum? album,
    SpotifyShow? show,
    DateTime? addedAt,
  }) {
    if (json is! Map<String, Object?> || skipReason(json) != null) {
      return null;
    }
    final String id = _string(json['id'])!;
    final String uri = _string(json['uri'])!;
    final String name = _string(json['name']) ?? '';
    final Duration duration = Duration(
      milliseconds: _int(json['duration_ms']) ?? 0,
    );
    if (json['type'] == 'episode') {
      final Object? showJson = json['show'];
      final SpotifyArtist? showAsArtist =
          (showJson is Map<String, Object?>
              ? SpotifyArtist.tryParse(showJson)
              : null) ??
          (show == null
              ? null
              : SpotifyArtist(id: show.id, uri: show.uri, name: show.name));
      final List<SpotifyImage> images = _images(json['images']);
      return SpotifyTrack(
        id: id,
        uri: uri,
        name: name,
        duration: duration,
        artists: <SpotifyArtist>[?showAsArtist],
        images: images.isEmpty && show != null ? show.images : images,
        isEpisode: true,
        resumePoint: SpotifyResumePoint.tryParse(json['resume_point']),
      );
    }
    final SpotifyAlbum? trackAlbum = SpotifyAlbum.tryParse(json['album']);
    final SpotifyAlbum? resolvedAlbum = trackAlbum ?? album;
    return SpotifyTrack(
      id: id,
      uri: uri,
      name: name,
      duration: duration,
      addedAt: addedAt,
      artists: _artists(json['artists']),
      album: resolvedAlbum,
      images: resolvedAlbum?.images ?? const <SpotifyImage>[],
      explicit: json['explicit'] == true,
      discNumber: _int(json['disc_number']),
      trackNumber: _int(json['track_number']),
    );
  }
}

/// How far the user got in an episode: the Web API's `resume_point`.
class SpotifyResumePoint {
  const SpotifyResumePoint({required this.fullyPlayed, required this.position});

  /// Whether the user played the episode to the end.
  final bool fullyPlayed;

  /// The user's most recent position in the episode.
  final Duration position;

  /// Where playing the episode should start: [position], or null to start
  /// from the beginning, when the episode was played to the end or never
  /// started.
  Duration? get resumeAt =>
      fullyPlayed || position <= Duration.zero ? null : position;

  static SpotifyResumePoint? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    return SpotifyResumePoint(
      fullyPlayed: json['fully_played'] == true,
      position: Duration(milliseconds: _int(json['resume_position_ms']) ?? 0),
    );
  }
}

/// A playlist the user owns or follows.
///
/// Spotify only returns the items of playlists the user owns or collaborates
/// on; reading another playlist's items fails with 403. See
/// [itemsReadableBy].
class SpotifyPlaylist {
  SpotifyPlaylist({
    required this.id,
    required this.uri,
    required this.name,
    this.ownerId,
    this.ownerName,
    List<SpotifyImage> images = const <SpotifyImage>[],
    this.totalItems,
    this.collaborative = false,
  }) : images = List<SpotifyImage>.unmodifiable(images);

  final String id;
  final String uri;
  final String name;
  final String? ownerId;
  final String? ownerName;

  /// The cover, widest first. Spotify's image URLs expire within a day.
  final List<SpotifyImage> images;

  /// How many items the playlist has, including ones Rotor skips. Null for
  /// playlists the user doesn't own, which Spotify sends without a count.
  final int? totalItems;

  final bool collaborative;

  /// Whether Spotify shares this playlist's items with [userId]: the user
  /// owns it, or it is collaborative. A collaborative playlist the user only
  /// follows may still be refused.
  bool itemsReadableBy(String userId) => collaborative || ownerId == userId;

  static SpotifyPlaylist? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final String? id = _string(json['id']);
    final String? uri = _string(json['uri']);
    if (id == null || uri == null) {
      return null;
    }
    final Object? owner = json['owner'];
    // `items` replaced `tracks` in 2026; read either.
    final Object? items = json['items'] ?? json['tracks'];
    return SpotifyPlaylist(
      id: id,
      uri: uri,
      name: _string(json['name']) ?? '',
      ownerId: owner is Map<String, Object?> ? _string(owner['id']) : null,
      ownerName: owner is Map<String, Object?>
          ? _string(owner['display_name'])
          : null,
      images: _images(json['images']),
      totalItems: items is Map<String, Object?> ? _int(items['total']) : null,
      collaborative: json['collaborative'] == true,
    );
  }
}

/// A saved podcast.
class SpotifyShow {
  SpotifyShow({
    required this.id,
    required this.uri,
    required this.name,
    List<SpotifyImage> images = const <SpotifyImage>[],
    this.totalEpisodes,
    this.publisher,
  }) : images = List<SpotifyImage>.unmodifiable(images);

  final String id;
  final String uri;
  final String name;

  /// Who makes the podcast, when Spotify says.
  final String? publisher;

  /// The cover, widest first.
  final List<SpotifyImage> images;

  final int? totalEpisodes;

  static SpotifyShow? tryParse(Object? json) {
    if (json is! Map<String, Object?>) {
      return null;
    }
    final String? id = _string(json['id']);
    final String? uri = _string(json['uri']);
    if (id == null || uri == null) {
      return null;
    }
    return SpotifyShow(
      id: id,
      uri: uri,
      name: _string(json['name']) ?? '',
      images: _images(json['images']),
      totalEpisodes: _int(json['total_episodes']),
      publisher: _string(json['publisher']),
    );
  }
}

String? _string(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

int? _int(Object? value) => value is num ? value.toInt() : null;

List<SpotifyImage> _images(Object? json) => <SpotifyImage>[
  if (json is List<Object?>)
    for (final Object? image in json) ?SpotifyImage.tryParse(image),
];

List<SpotifyArtist> _artists(Object? json) => <SpotifyArtist>[
  if (json is List<Object?>)
    for (final Object? artist in json) ?SpotifyArtist.tryParse(artist),
];
