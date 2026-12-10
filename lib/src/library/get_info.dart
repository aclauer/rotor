import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import 'package:rotor/src/art/item_art.dart';
import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// What Get Info describes: a song, an album or an artist.
sealed class InfoSubject {
  const InfoSubject();

  /// The screen's title.
  String get name;
}

/// Get Info for a song.
final class SongInfo extends InfoSubject {
  const SongInfo(this.track);

  final SpotifyTrack track;

  @override
  String get name => track.name;
}

/// Get Info for an album.
final class AlbumInfo extends InfoSubject {
  const AlbumInfo(this.album);

  final SpotifyAlbum album;

  @override
  String get name => album.name;
}

/// Get Info for an artist.
final class ArtistInfo extends InfoSubject {
  const ArtistInfo(this.artist);

  final SpotifyArtist artist;

  @override
  String get name => artist.name;
}

/// Get Info: a read-only list of label and value rows about a song, an
/// album or an artist, opened from its library options.
///
/// The values come from what the app already holds (the item itself, the
/// loaded library lists and the listening history), so the screen sends
/// at most one request: an album's songs when they aren't all loaded, or
/// whether an artist is followed when the followed artists don't say.
abstract final class GetInfo {
  static const String title = 'Get Info';

  static const String playsLabel = 'Plays';
  static const String lastPlayedLabel = 'Last Played';
  static const String lengthLabel = 'Length';
  static const String albumLabel = 'Album';
  static const String artistLabel = 'Artist';
  static const String yearLabel = 'Year';
  static const String dateAddedLabel = 'Date Added';
  static const String tracksLabel = 'Tracks';
  static const String playsThisWeekLabel = 'Plays This Week';
  static const String albumsInLibraryLabel = 'Albums in Library';
  static const String followedLabel = 'Followed';

  /// Last Played for a song with no play in the history.
  static const String neverPlayed = 'Never';

  /// The row that opens Get Info for [subject], with [art] in the art
  /// panel. Without a [SpotifyScope], the screen says it isn't logged in.
  static ListItem row(InfoSubject subject, {ItemArt? art}) => ListItem(
    title: title,
    opens: ListSpec.source(
      title: subject.name,
      art: art,
      source: (context) {
        final RotorSpotify? spotify = SpotifyScope.maybeOf(context);
        if (spotify == null) {
          return MessageListSource(
            const SpotifyNotLoggedIn(),
            SpotifyMenus.noSpotifyMessage,
          );
        }
        return GetInfoSource(spotify, subject);
      },
    ),
  );

  /// The song [player] plays, as far as the player describes it: Get Info
  /// fills in the rest from the liked songs, if it's one.
  static SpotifyTrack songOf(PlayerState player) => SpotifyTrack(
    id: player.trackUri.split(':').last,
    uri: player.trackUri,
    name: player.trackName,
    duration: player.duration,
    artists: <SpotifyArtist>[
      if (player.artistName.isNotEmpty)
        SpotifyArtist(id: '', uri: '', name: player.artistName),
    ],
    album: player.albumName.isEmpty
        ? null
        : SpotifyAlbum(id: '', uri: '', name: player.albumName),
  );

  /// The Plays label: "Plays since Dec 4", from the day of the oldest play
  /// in the history, or "Plays" when the history is empty.
  static String playsLabelSince(DateTime? firstPlay) => firstPlay == null
      ? playsLabel
      : '$playsLabel since ${DateFormat('MMM d', 'en_US').format(firstPlay.toLocal())}';

  /// When a play was, for Last Played: "Today 8:14 PM",
  /// "Yesterday 8:14 PM", else the weekday, such as "Mon 8:14 PM", which
  /// is unambiguous within the week the history keeps.
  static String lastPlayed(DateTime playedAt, DateTime now) {
    final DateTime local = playedAt.toLocal();
    final String time = DateFormat('h:mm a', 'en_US').format(local);
    final int daysAgo = HistoryRules.dateOf(now)
        .difference(HistoryRules.dateOf(playedAt))
        .inDays;
    return switch (daysAgo) {
      0 => 'Today $time',
      1 => 'Yesterday $time',
      _ => '${DateFormat('EEE', 'en_US').format(local)} $time',
    };
  }

  /// A save date, such as "Dec 4, 2026", in the phone's time zone.
  static String date(DateTime time) =>
      DateFormat('MMM d, y', 'en_US').format(time.toLocal());

  /// The year of a release date as Spotify sends it, or null.
  static String? year(String? releaseDate) =>
      releaseDate == null || releaseDate.length < 4
      ? null
      : releaseDate.substring(0, 4);

  /// Whether a history play is by [artist]. The history keeps artists by
  /// name.
  static bool playedBy(HistoryPlay play, SpotifyArtist artist) =>
      play.artists.contains(artist.name);
}

/// The rows of a [GetInfo] screen.
///
/// The rows show once every value is known. A value that failed to load is
/// left out, with the error below the rows, and a turn past the end tries
/// again.
class GetInfoSource extends ChangeNotifier implements ListSource {
  GetInfoSource(this.spotify, this.subject) {
    spotify.history.addListener(_changed);
    unawaited(spotify.history.load());
    switch (subject) {
      case SongInfo():
        break;
      case AlbumInfo(:final SpotifyAlbum album):
        _list = spotify.albumTracks(album)..addListener(_changed);
        _requestAll();
      case ArtistInfo(:final SpotifyArtist artist):
        _list = spotify.savedAlbums..addListener(_changed);
        _requestAll();
        _followed = _followedFromCache(artist);
        if (_followed == null) {
          unawaited(_checkFollowed(artist));
        }
    }
    _value = _rows();
  }

  final RotorSpotify spotify;
  final InfoSubject subject;

  // The list every page of which a value needs: an album's songs, or the
  // saved albums for an artist.
  CachedList<Object?>? _list;
  bool? _followed;
  Object? _followedError;
  bool _checking = false;
  bool _disposed = false;
  late ListRows _value;

  @override
  ListRows get value => _value;

  @override
  void request(int count) {
    // Only a turn past the last row asks after an error: try again.
    if (_value.error == null) {
      return;
    }
    final CachedList<Object?>? list = _list;
    if (list != null && list.error != null) {
      _requestAll();
    }
    if (_followedError != null && subject is ArtistInfo) {
      unawaited(_checkFollowed((subject as ArtistInfo).artist));
    }
    _changed();
  }

  void _requestAll() {
    final CachedList<Object?>? list = _list;
    if (list != null && !list.isComplete) {
      // Every page: the values count or add up every item.
      list.request(1 << 30);
    }
  }

  bool? _followedFromCache(SpotifyArtist artist) {
    final CachedList<SpotifyArtist> followed = spotify.followedArtists;
    if (followed.items.any((SpotifyArtist other) => other.id == artist.id)) {
      return true;
    }
    return followed.isComplete && !followed.isStale ? false : null;
  }

  Future<void> _checkFollowed(SpotifyArtist artist) async {
    if (_checking) {
      return;
    }
    _checking = true;
    _followedError = null;
    _changed();
    try {
      _followed = await spotify.isInLibrary(artist.uri);
    } on Exception catch (error) {
      _followedError = error;
    } finally {
      _checking = false;
    }
    _changed();
  }

  void _changed() {
    if (_disposed) {
      return;
    }
    _value = _rows();
    notifyListeners();
  }

  ListItem _info(String label, String value) =>
      ListItem(title: label, detail: value);

  ListRows _rows() {
    final ListeningHistory history = spotify.history;
    final CachedList<Object?>? list = _list;
    final bool listReady = list == null || (list.isComplete && !list.isStale);
    final Object? listError = list?.error;
    final bool waiting =
        !history.isLoaded ||
        (!listReady && listError == null) ||
        _checking ||
        (subject is ArtistInfo && _followed == null && _followedError == null);
    if (waiting) {
      return ListRows.loading;
    }
    final List<ListItem> items = switch (subject) {
      SongInfo(:final SpotifyTrack track) => _songRows(track, history),
      AlbumInfo(:final SpotifyAlbum album) => _albumRows(album, listReady),
      ArtistInfo(:final SpotifyArtist artist) => _artistRows(
        artist,
        history,
        listReady,
      ),
    };
    final Object? error = listReady ? _followedError : listError;
    return ListRows(
      items: items,
      error: error,
      errorMessage: error == null ? null : libraryErrorMessage(error),
    );
  }

  List<ListItem> _songRows(SpotifyTrack track, ListeningHistory history) {
    final List<HistoryPlay> all = history.plays;
    final List<HistoryPlay> plays = <HistoryPlay>[
      for (final HistoryPlay play in all)
        if (play.trackUri == track.uri) play,
    ];
    // The same song as a liked song may hold what this copy lacks, such
    // as its album or when it was liked.
    SpotifyTrack? liked;
    for (final SpotifyTrack other in spotify.savedTracks.items) {
      if (other.uri == track.uri) {
        liked = other;
        break;
      }
    }
    final SpotifyAlbum? album = liked?.album ?? track.album;
    final DateTime? addedAt = track.addedAt ?? liked?.addedAt;
    final String? albumName = _nonEmpty(album?.name);
    final String? artists = _nonEmpty(track.artistNames);
    final String? year = GetInfo.year(album?.releaseDate);
    return <ListItem>[
      _info(
        GetInfo.playsLabelSince(all.isEmpty ? null : all.first.playedAt),
        '${plays.length}',
      ),
      _info(
        GetInfo.lastPlayedLabel,
        plays.isEmpty
            ? GetInfo.neverPlayed
            : GetInfo.lastPlayed(plays.last.playedAt, spotify.clock()),
      ),
      if (track.duration > Duration.zero)
        _info(GetInfo.lengthLabel, SpotifyMenus.formatDuration(track.duration)),
      if (albumName != null) _info(GetInfo.albumLabel, albumName),
      if (artists != null) _info(GetInfo.artistLabel, artists),
      if (year != null) _info(GetInfo.yearLabel, year),
      if (addedAt != null) _info(GetInfo.dateAddedLabel, GetInfo.date(addedAt)),
    ];
  }

  List<ListItem> _albumRows(SpotifyAlbum album, bool tracksReady) {
    final String? year = GetInfo.year(album.releaseDate);
    final List<SpotifyTrack> tracks = tracksReady
        ? spotify.albumTracks(album).items
        : const <SpotifyTrack>[];
    final int? count =
        album.totalTracks ?? (tracksReady ? tracks.length : null);
    final Duration length = tracks.fold(
      Duration.zero,
      (Duration sum, SpotifyTrack track) => sum + track.duration,
    );
    DateTime? addedAt = album.addedAt;
    if (addedAt == null) {
      for (final SpotifyAlbum saved in spotify.savedAlbums.items) {
        if (saved.uri == album.uri) {
          addedAt = saved.addedAt;
          break;
        }
      }
    }
    return <ListItem>[
      if (year != null) _info(GetInfo.yearLabel, year),
      if (count != null) _info(GetInfo.tracksLabel, '$count'),
      if (tracksReady && length > Duration.zero)
        _info(GetInfo.lengthLabel, SpotifyMenus.formatDuration(length)),
      if (addedAt != null) _info(GetInfo.dateAddedLabel, GetInfo.date(addedAt)),
    ];
  }

  List<ListItem> _artistRows(
    SpotifyArtist artist,
    ListeningHistory history,
    bool albumsReady,
  ) {
    final int plays = history.plays
        .where((HistoryPlay play) => GetInfo.playedBy(play, artist))
        .length;
    final int albums = spotify.savedAlbums.items
        .where(
          (SpotifyAlbum album) =>
              album.artists.any((SpotifyArtist other) => other.id == artist.id),
        )
        .length;
    final bool? followed = _followed;
    return <ListItem>[
      _info(GetInfo.playsThisWeekLabel, '$plays'),
      if (albumsReady) _info(GetInfo.albumsInLibraryLabel, '$albums'),
      if (followed != null)
        _info(GetInfo.followedLabel, followed ? 'Yes' : 'No'),
    ];
  }

  static String? _nonEmpty(String? text) =>
      text == null || text.isEmpty ? null : text;

  @override
  void dispose() {
    _disposed = true;
    spotify.history.removeListener(_changed);
    _list?.removeListener(_changed);
    super.dispose();
  }
}
