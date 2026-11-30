import 'package:flutter/widgets.dart';

import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_library.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// A bare debug view for checking library loading on a phone: each
/// category's count and first few names, and a button that pages through
/// every liked song.
class SpotifyLibraryDebugView extends StatefulWidget {
  const SpotifyLibraryDebugView({
    required this.library,
    this.userId,
    super.key,
  });

  final SpotifyLibrary library;

  /// The logged-in user, to pick a playlist they own or that is
  /// collaborative for the playlist-items check. Spotify only returns the
  /// items of those.
  final String? userId;

  /// How many names each category shows.
  static const int namesShown = 3;

  @override
  State<SpotifyLibraryDebugView> createState() =>
      _SpotifyLibraryDebugViewState();
}

class _SpotifyLibraryDebugViewState extends State<SpotifyLibraryDebugView> {
  final List<_Row> _rows = <_Row>[];
  bool _loading = true;
  bool _paging = false;
  String? _pagingStatus;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    final SpotifyLibrary library = widget.library;
    // One request at a time, to stay clear of Spotify's rate limit.
    final SpotifyPage<SpotifyPlaylist>? playlists = await _load(
      'Playlists',
      library.playlists,
      (SpotifyPlaylist p) => p.name,
    );
    final SpotifyPlaylist? playlist = _ownPlaylist(playlists?.items);
    if (playlist != null) {
      await _load(
        'Items of "${playlist.name}"',
        () => library.playlistTracks(playlist.id),
        _trackName,
      );
    }
    await _load('Liked songs', library.savedTracks, _trackName);
    final SpotifyPage<SpotifyAlbum>? albums = await _load(
      'Albums',
      library.savedAlbums,
      (SpotifyAlbum a) => a.name,
    );
    final SpotifyAlbum? album = albums?.items.firstOrNull;
    if (album != null) {
      await _load(
        'Tracks of "${album.name}"',
        () => library.albumTracks(album),
        _trackName,
      );
    }
    await _load(
      'Artists',
      library.followedArtists,
      (SpotifyArtist a) => a.name,
    );
    await _load('Podcasts', library.savedShows, (SpotifyShow s) => s.name);
    if (mounted) {
      setState(() => _loading = false);
    }
  }

  /// The first playlist whose items Spotify shares with the user.
  SpotifyPlaylist? _ownPlaylist(List<SpotifyPlaylist>? playlists) {
    final String userId = widget.userId ?? '';
    for (final SpotifyPlaylist playlist
        in playlists ?? const <SpotifyPlaylist>[]) {
      if (playlist.itemsReadableBy(userId)) {
        return playlist;
      }
    }
    return null;
  }

  static String _trackName(SpotifyTrack track) => track.artistNames.isEmpty
      ? track.name
      : '${track.name} - ${track.artistNames}';

  /// Loads the first page of a category and adds its row.
  Future<SpotifyPage<T>?> _load<T>(
    String label,
    Future<SpotifyPage<T>> Function() load,
    String Function(T item) name,
  ) async {
    _Row row;
    SpotifyPage<T>? page;
    try {
      page = await load();
      row = _Row(
        label: '$label: ${page.total}',
        names: page.items
            .take(SpotifyLibraryDebugView.namesShown)
            .map(name)
            .toList(),
      );
    } on Exception catch (error) {
      row = _Row(label: '$label: failed', error: _describe(error));
    }
    if (mounted) {
      setState(() => _rows.add(row));
    }
    return page;
  }

  Future<void> _pageThroughLikedSongs() async {
    setState(() {
      _paging = true;
      _pagingStatus = 'Loading...';
    });
    final Stopwatch stopwatch = Stopwatch()..start();
    int pages = 0;
    int loaded = 0;
    int skipped = 0;
    final Map<SpotifySkipReason, int> byReason = <SpotifySkipReason, int>{};
    int total = 0;
    String? error;
    try {
      final SpotifyPage<SpotifyTrack> first = await widget.library
          .savedTracks();
      await for (final SpotifyPage<SpotifyTrack> page in first.andFollowing()) {
        pages++;
        loaded += page.items.length;
        skipped += page.skipped;
        page.skippedByReason.forEach((SpotifySkipReason reason, int count) {
          byReason[reason] = (byReason[reason] ?? 0) + count;
        });
        total = page.total;
        if (!mounted) {
          return;
        }
        setState(() => _pagingStatus = 'Loaded $loaded of $total...');
      }
    } on Exception catch (e) {
      error = _describe(e);
    }
    if (!mounted) {
      return;
    }
    final String reasons = <String>[
      for (final SpotifySkipReason reason in SpotifySkipReason.values)
        if (byReason[reason] case final int count) '${reason.name} $count',
    ].join(', ');
    final String summary =
        '$loaded songs + $skipped skipped of $total, '
        'in $pages pages, ${stopwatch.elapsed.inMilliseconds} ms'
        '${reasons.isEmpty ? '' : '. Skipped: $reasons'}';
    setState(() {
      _paging = false;
      _pagingStatus = error == null ? summary : '$summary. Failed: $error';
    });
  }

  static String _describe(Exception error) => switch (error) {
    SpotifyApiException(:final String message) => message,
    SpotifyAuthException(:final String message) => message,
    _ => 'Unexpected error: $error',
  };

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    // One request at a time: no paging while the categories load.
    final bool canPage = !_loading && !_paging;
    final TextStyle errorStyle = theme.listTextStyle.copyWith(
      color: const Color(0xFFC62828),
    );
    return DefaultTextStyle.merge(
      textAlign: TextAlign.start,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('Library', style: theme.nowPlayingTitleStyle),
          for (final _Row row in _rows) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              row.label,
              style: theme.listTextStyle.copyWith(fontWeight: FontWeight.w600),
            ),
            for (final String name in row.names)
              Text('  $name', maxLines: 1, overflow: TextOverflow.ellipsis),
            if (row.error != null) Text(row.error!, style: errorStyle),
          ],
          if (_loading) ...<Widget>[
            const SizedBox(height: 8),
            const Text('Loading library...'),
          ],
          const SizedBox(height: 16),
          Center(
            child: GestureDetector(
              onTap: canPage ? _pageThroughLikedSongs : null,
              child: Semantics(
                button: true,
                enabled: canPage,
                child: Opacity(
                  opacity: canPage ? 1 : 0.5,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: theme.selectionGradient,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 10,
                      ),
                      child: Text(
                        'Page through liked songs',
                        style: theme.listSelectedTextStyle,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (_pagingStatus != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              _pagingStatus!,
              key: const Key('spotify-library-paging-status'),
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }
}

class _Row {
  const _Row({required this.label, this.names = const <String>[], this.error});

  final String label;
  final List<String> names;
  final String? error;
}
