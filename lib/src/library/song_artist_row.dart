import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/song_links.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_models.dart';

/// The last row of a song's [LibraryOptions]: it adds the song's artist to
/// the library or removes them, without going to the artist first.
///
/// The row names the artist beside its title, so it can't be taken for the
/// song's own row. While Rotor finds out who the artist is and whether
/// they're in the library, it's [checkingTitle] and does nothing. A song
/// with several artists has [artistsTitle] instead, which opens a list to
/// pick one from and then that artist's options. Which of several
/// is in the library is only asked once one is picked. When finding out
/// fails, it's [LibraryOptions.tryAgainTitle], and [error] says why. The
/// row is there from the start, so no other row ever moves.
///
/// The rules are the ones for every item: adding happens at once, removing
/// asks first, and the login must have the permission.
class SongArtistRow extends ChangeNotifier {
  SongArtistRow(
    this.spotify,
    this.song, {
    required this.onStart,
    this.openedFrom,
  }) {
    unawaited(_find());
  }

  static const String addTitle = 'Add Artist';
  static const String removeTitle = 'Remove Artist';
  static const String addedTitle = 'Artist Added';
  static const String removedTitle = 'Artist Removed';
  static const String confirmRemoveTitle = 'Remove Artist?';
  static const String checkingTitle = 'Checking Artist…';

  /// The row after finding out failed, while another row tries again for
  /// both. Selecting it does nothing.
  static const String unknownTitle = 'Artist';
  // True whether or not any of them is in the library, as that is only
  // asked once one is picked.
  static const String artistsTitle = 'Artists in Library';

  /// The title of the list [artistsTitle] opens. It's not that of the list
  /// that leads to the artists ([SongLinks.artistsListTitle]), which looks
  /// the same otherwise.
  static const String pickTitle = 'Add or Remove';

  final RotorSpotify spotify;
  final SpotifyTrack song;

  /// Called when finding out starts again or a change starts, so an older
  /// error doesn't stay or hide a new one.
  final VoidCallback onStart;

  /// The Spotify URI of the artist or album the options were opened from,
  /// if any. An artist's own songs don't offer that artist again.
  final String? openedFrom;

  // The artists to offer, once known with their Spotify IDs.
  List<SpotifyArtist>? _artists;
  bool? _saved;
  bool _changing = false;
  Object? _error;
  bool _findFailed = false;
  bool _disposed = false;

  // Counts searches, so one that [restart] replaced drops what it finds.
  int _search = 0;

  /// Whether a change is on its way to Spotify.
  bool get isChanging => _changing;

  /// Why finding out about the artist, or changing them, failed, or null.
  Object? get error => _error;

  /// Why finding out about the artist failed, or null.
  Object? get findError => _findFailed ? _error : null;

  /// When that was.
  DateTime? get failedAt => _failedAt;
  DateTime? _failedAt;

  /// Tries again after finding out about the artist failed.
  void retry() {
    if (_findFailed) {
      restart();
    }
  }

  /// Finds out again, such as with a new login.
  void restart() {
    onStart();
    _full = null;
    _artists = null;
    _saved = null;
    _changing = false;
    _error = null;
    unawaited(_find());
    _changed();
  }

  Future<SpotifyTrack>? _full;

  /// The song with its album and every artist ([RotorSpotify.fullSong]),
  /// looked up once for the whole options screen, or again after a failure.
  Future<SpotifyTrack> fullSong() => _full ??= _lookUp();

  Future<SpotifyTrack> _lookUp() async {
    try {
      return await spotify.fullSong(song);
    } on Exception {
      _full = null;
      rethrow;
    }
  }

  List<SpotifyArtist> _offered(List<SpotifyArtist> artists) => <SpotifyArtist>[
    for (final SpotifyArtist artist in artists)
      if (artist.uri.isEmpty || artist.uri != openedFrom) artist,
  ];

  Future<void> _find() async {
    final int search = ++_search;
    _findFailed = false;
    if (_offered(song.artists).isEmpty) {
      _artists = const <SpotifyArtist>[];
      return;
    }
    try {
      List<SpotifyArtist> artists = SongLinks.artistsOf(song);
      if (artists.isEmpty) {
        artists = SongLinks.artistsOf(await fullSong());
        if (artists.isEmpty) {
          throw const SpotifyApiNotFound();
        }
      }
      artists = _offered(artists);
      final bool? saved = artists.length == 1
          ? await _isFollowed(artists.single)
          : null;
      if (search != _search) {
        return;
      }
      _artists = artists;
      _saved = saved;
    } on Exception catch (error) {
      if (search != _search) {
        return;
      }
      _findFailed = true;
      _failedAt = spotify.clock();
      _error = error;
    }
    _changed();
  }

  /// Whether [artist] is in the library, from the followed artists when
  /// they're loaded and up to date, else from Spotify.
  Future<bool> _isFollowed(SpotifyArtist artist) async {
    final CachedList<SpotifyArtist> followed = spotify.followedArtists;
    if (!followed.isStale) {
      if (followed.items.any((SpotifyArtist other) => other.id == artist.id)) {
        return true;
      }
      if (followed.isComplete) {
        return false;
      }
    }
    return spotify.isInLibrary(artist.uri);
  }

  /// The row, or null for none. [enabled] is whether it may start a change
  /// now, and [onChanged] runs once Spotify confirmed one, with the title to
  /// show for it. [onPick] opens the list of several artists. With
  /// [retriedElsewhere], another row offers to try again. [onRetry] does,
  /// once Spotify allows it.
  ListItem? row({
    required bool retriedElsewhere,
    required VoidCallback onRetry,
    required bool Function() enabled,
    required void Function(BuildContext context, ListSpec list) onPick,
    required void Function(
      NavigatorState navigator,
      ModalRoute<Object?>? route,
      String title,
    )
    onChanged,
  }) {
    if (_findFailed) {
      final String names = _offered(song.artists)
          .map((SpotifyArtist artist) => artist.name)
          .join(', ');
      return ListItem(
        title: retriedElsewhere ? unknownTitle : LibraryOptions.tryAgainTitle,
        detail: names.isEmpty ? null : names,
        dropsDetail: true,
        speaksDetail: true,
        onSelect: retriedElsewhere ? null : (_) => onRetry(),
      );
    }
    final List<SpotifyArtist>? artists = _artists;
    if (artists == null) {
      return const ListItem(title: checkingTitle);
    }
    if (artists.isEmpty) {
      return null;
    }
    if (artists.length > 1) {
      return ListItem(
        title: artistsTitle,
        onSelect: (BuildContext context) {
          if (enabled()) {
            onPick(
              context,
              ListSpec(
                title: pickTitle,
                items: <ListItem>[
                  for (final SpotifyArtist artist in artists)
                    ListItem(
                      title: artist.name,
                      art: SpotifyArt(
                        SongLinks.withPhoto(spotify, artist).images,
                      ),
                      onSelect: SpotifyMenus.artistOptions(artist),
                      showsChevron: true,
                    ),
                ],
              ),
            );
          }
        },
        showsChevron: true,
      );
    }
    final SpotifyArtist artist = artists.single;
    return ListItem(
      title: _saved! ? removeTitle : addTitle,
      detail: artist.name.isEmpty ? null : artist.name,
      dropsDetail: true,
      speaksDetail: true,
      onSelect: (BuildContext context) =>
          unawaited(_select(context, artist, enabled, onChanged)),
    );
  }

  Future<void> _select(
    BuildContext context,
    SpotifyArtist artist,
    bool Function() enabled,
    void Function(
      NavigatorState navigator,
      ModalRoute<Object?>? route,
      String title,
    )
    onChanged,
  ) async {
    final int search = _search;
    bool ready() =>
        !_disposed &&
        search == _search &&
        _saved != null &&
        !_changing &&
        enabled();
    if (!ready()) {
      return;
    }
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    // After a new login, everything is looked up again, and the user
    // chooses from what that shows.
    if (!await LibraryOptions.mayChangeArtists(context, spotify) ||
        !ready() ||
        !(route?.isCurrent ?? true)) {
      return;
    }

    Future<void> change({required bool save}) async {
      if (!ready() || _saved == save) {
        return;
      }
      onStart();
      _changing = true;
      _error = null;
      _changed();
      Object? failure;
      try {
        await spotify.setInLibrary(
          artist.uri,
          saved: save,
          item: ArtistInfo(artist),
        );
      } on Exception catch (error) {
        failure = error;
      }
      if (_disposed || search != _search) {
        return;
      }
      _changing = false;
      _error = failure;
      if (failure == null) {
        _saved = save;
        onChanged(navigator, route, save ? addedTitle : removedTitle);
      }
      _changed();
    }

    if (!_saved!) {
      await change(save: true);
      return;
    }
    unawaited(
      navigator.push(
        ScreenRoute<void>(
          LibraryOptions.confirmRemove(
            () => unawaited(change(save: false)),
            title: confirmRemoveTitle,
            action: removeTitle,
            note: LibraryOptions.unfollowNote(artist.name),
          ),
        ),
      ),
    );
  }

  void _changed() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
