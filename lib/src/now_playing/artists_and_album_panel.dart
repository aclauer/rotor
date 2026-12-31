import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/song_links.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/panel_rows.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The artists of the song playing and its album, in the panel under the
/// progress bar on Now Playing: a row for each artist, then one for the album.
/// The highlight, and which row a press is for, are as [PanelRows] says.
///
/// **The center button** opens the highlighted artist or album
/// ([ArtistsAndAlbumPanelState.select]) over Now Playing, so MENU comes back
/// to it.
///
/// **What the player knows** shows at once: one artist and the album, by name
/// only. Once the song has played for [settleDelay] with the panel in front,
/// Spotify is asked for the rest, in one request ([RotorSpotify.fullSong]). A
/// press before that asks at once, and its row says so meanwhile. It opens
/// what its row said, also when another song has started since. Turning the
/// wheel, switching the panel or leaving calls it off.
///
/// If Spotify can't be asked, the rows stay as they are. Only a press shows
/// why, below them, and the next one asks again.
class ArtistsAndAlbumPanel extends StatefulWidget {
  const ArtistsAndAlbumPanel({
    required this.player,
    required this.spotify,
    this.onChanged,
    super.key,
  });

  /// What Spotify plays: a song [isFor] is true for.
  final PlayerState player;

  final RotorSpotify spotify;

  /// Called when the rows, or what the wheel does or reads here, may have
  /// changed.
  final VoidCallback? onChanged;

  /// How long a song plays before Spotify is asked for all of its artists.
  static const Duration settleDelay = Duration(milliseconds: 700);

  /// What stands on the right of an artist's row and of the album's.
  static const String artistDetail = 'Artist';
  static const String albumDetail = 'Album';

  /// Whether [player] has a song with an album and artists to go to: not an
  /// episode or a local file.
  static bool isFor(PlayerState? player) =>
      player != null &&
      player.hasTrack &&
      !player.isEpisode &&
      LibraryOptions.canSave(player.trackUri);

  /// How many rows [player]'s song has before Spotify is asked.
  static int rowsAtFirst(PlayerState player) =>
      _linksOf(GetInfo.songOf(player)).length;

  static List<_Link> _linksOf(SpotifyTrack song) => <_Link>[
    for (final SpotifyArtist artist in song.artists)
      if (artist.name.isNotEmpty) (song: song.uri, artist: artist.name),
    if (song.album?.name.isNotEmpty ?? false) (song: song.uri, artist: null),
  ];

  @override
  State<ArtistsAndAlbumPanel> createState() => ArtistsAndAlbumPanelState();
}

/// A row: the artist of that name of the song with URI `song`, or without
/// one, its album.
typedef _Link = ({String song, String? artist});

/// The state of an [ArtistsAndAlbumPanel]. Public so the screen can send it
/// the wheel, and tests can read what it shows.
class ArtistsAndAlbumPanelState extends State<ArtistsAndAlbumPanel>
    with PanelRows<ArtistsAndAlbumPanel> {
  late SpotifyTrack _song = GetInfo.songOf(widget.player);
  Timer? _settle;
  bool _isInFront = true;

  // The row whose artist or album is being looked up, to open it.
  _Link? _opening;
  Object? _error;

  late List<_Link> _links = ArtistsAndAlbumPanel._linksOf(_song);

  @override
  List<Object> get rowIds => _links;

  @override
  List<ListItem> get items => <ListItem>[
    for (final _Link link in _links)
      ListItem(
        title: link.artist ?? _song.album!.name,
        detail: link == _opening
            ? ListScreen.loadingMessage
            : link.artist == null
            ? ArtistsAndAlbumPanel.albumDetail
            : ArtistsAndAlbumPanel.artistDetail,
        titleFirst: true,
        showsChevron: true,
        onSelect: (_) => select(),
      ),
  ];

  @override
  String get summary => 'Artists and Album';

  // The highlight stays while its row is being opened.
  @override
  bool get keepsHighlight => _opening != null;

  @override
  void highlightChanged() => widget.onChanged?.call();

  /// How many rows high the panel would be to show everything of [player]'s
  /// song.
  int rowCount(PlayerState player) => player.trackUri == _song.uri
      ? _links.length + (_error == null ? 0 : 1)
      : ArtistsAndAlbumPanel.rowsAtFirst(player);

  @override
  void initState() {
    super.initState();
    _startSettling();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A covered screen's tickers are off.
    final bool isInFront = TickerMode.valuesOf(context).enabled;
    if (isInFront != _isInFront) {
      _isInFront = isInFront;
      _startSettling();
    }
  }

  @override
  void didUpdateWidget(ArtistsAndAlbumPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.player.trackUri != oldWidget.player.trackUri) {
      _song = GetInfo.songOf(widget.player);
      _links = ArtistsAndAlbumPanel._linksOf(_song);
      _error = null;
      rowsChanged(another: true);
      _startSettling();
    }
  }

  @override
  void dispose() {
    _settle?.cancel();
    super.dispose();
  }

  bool get _isFull =>
      SongLinks.albumOf(_song) != null && SongLinks.artistsOf(_song).isNotEmpty;

  void _startSettling() {
    _settle?.cancel();
    if (_isInFront && !_isFull) {
      _settle = Timer(
        ArtistsAndAlbumPanel.settleDelay,
        () => unawaited(_lookUp(_song).then((_) {}, onError: (_) {})),
      );
    }
  }

  /// Asks Spotify for all of [song], and shows it if it still plays.
  Future<SpotifyTrack> _lookUp(SpotifyTrack song) async {
    _settle?.cancel();
    final SpotifyTrack full = await widget.spotify.fullSong(song);
    if (mounted && song.uri == _song.uri && !_isFull) {
      setState(() {
        // The player may know the song by another URI than Spotify answers.
        _song = SpotifyTrack(
          id: song.id,
          uri: song.uri,
          name: full.name,
          duration: full.duration,
          artists: full.artists,
          album: full.album,
        );
        _links = ArtistsAndAlbumPanel._linksOf(_song);
        rowsChanged(another: false);
      });
      widget.onChanged?.call();
    }
    return full;
  }

  @override
  bool step(int direction) {
    if (_opening != null || _error != null) {
      setState(() => _opening = _error = null);
      widget.onChanged?.call();
    }
    return super.step(direction);
  }

  /// Opens the highlighted artist or album. Returns false when the press isn't
  /// for a row.
  bool select() {
    final (:bool isMine, :int? row) = pressed;
    if (!isMine) {
      return false;
    }
    if (row != null && _links[row] != _opening) {
      unawaited(_open(_links[row]));
    }
    return true;
  }

  Future<void> _open(_Link link) async {
    ScreenSpec? spec = _screenOf(link, _song);
    if (spec == null) {
      final SpotifyTrack song = _song;
      setState(() {
        _opening = link;
        _error = null;
      });
      widget.onChanged?.call();
      Object? failure;
      try {
        spec = _screenOf(link, await _lookUp(song));
        failure = spec == null ? const SpotifyApiNotFound() : null;
      } on Exception catch (error) {
        failure = error;
      }
      if (!mounted || _opening != link) {
        return;
      }
      setState(() {
        _opening = null;
        _error = song.uri == _song.uri ? failure : null;
      });
      restartHighlightTimer();
      widget.onChanged?.call();
    }
    if (spec != null && mounted && _isInFront) {
      unawaited(Navigator.of(context).push(ScreenRoute<void>(spec)));
    }
  }

  /// The screen [link] leads to, or null while [song] lacks its Spotify ID.
  ScreenSpec? _screenOf(_Link link, SpotifyTrack song) {
    if (link.artist == null) {
      final SpotifyAlbum? album = SongLinks.albumOf(song);
      return album == null ? null : SongLinks.album(widget.spotify, album);
    }
    final List<SpotifyArtist> artists = SongLinks.artistsOf(song);
    if (artists.isEmpty) {
      return null;
    }
    // The player names the first artist, maybe spelled another way.
    return SongLinks.artist(
      widget.spotify,
      artists.firstWhere(
        (SpotifyArtist artist) => artist.name == link.artist,
        orElse: () => artists.first,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Object? error = _error;
    if (_links.isEmpty) {
      return Center(
        child: Text(
          ListScreen.loadingMessage,
          textScaler: TextScaler.noScaling,
          style: RotorTheme.of(context).listDetailTextStyle,
        ),
      );
    }
    return Semantics(
      liveRegion: error != null,
      child: buildRows(
        context,
        status: error == null ? null : libraryErrorMessage(error),
      ),
    );
  }
}
