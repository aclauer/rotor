import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_cache.dart';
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
import 'package:rotor/src/spotify/spotify_retry.dart';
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
/// wheel, MENU, switching the panel or going to another screen calls it off.
///
/// If Spotify can't be asked, the rows stay as they are. Only a press shows
/// why, below them, and the next one asks again. Without any row, the reason
/// shows by itself.
class ArtistsAndAlbumPanel extends StatefulWidget {
  const ArtistsAndAlbumPanel({
    required this.player,
    required this.spotify,
    required this.lookup,
    this.onChanged,
    super.key,
  });

  /// What Spotify plays: a song [isFor] is true for.
  final PlayerState player;

  final RotorSpotify spotify;

  /// Finds all of a song. Kept by the screen, so it outlasts the panel.
  final SongLookup lookup;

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

  /// How many rows [player]'s song has when the panel opens.
  static int rowsAtFirst(PlayerState player, SongLookup lookup) =>
      _linksOf(lookup.known(player)).length;

  static List<_Link> _linksOf(SpotifyTrack song) => <_Link>[
    for (final (int index, SpotifyArtist artist) in song.artists.indexed)
      if (artist.name.isNotEmpty) (song: song.uri, artist: index),
    if (song.album?.name.isNotEmpty ?? false) (song: song.uri, artist: null),
  ];

  @override
  State<ArtistsAndAlbumPanel> createState() => ArtistsAndAlbumPanelState();
}

/// A row: the artist at that place among those of the song with URI `song`, or
/// without a place, its album.
typedef _Link = ({String song, int? artist});

/// Finds the album and all artists of songs the player only knows by name.
///
/// It keeps the last song it found, asks once at a time for a song, however
/// often it's called, and after Spotify asked to wait, asks nothing until then.
/// A song that needs no request ([RotorSpotify.knownSong]) is found meanwhile.
class SongLookup {
  SpotifyTrack? _found;

  ({String uri, Future<SpotifyTrack> answer})? _running;

  // Why Spotify wants no requests, and until when.
  ({Exception error, DateTime until})? _wait;

  /// [player]'s song as far as it's known without asking.
  SpotifyTrack known(PlayerState player) => switch (_found) {
    final SpotifyTrack found when found.uri == player.trackUri => found,
    _ => GetInfo.songOf(player),
  };

  /// All of [song], from [spotify].
  Future<SpotifyTrack> find(RotorSpotify spotify, SpotifyTrack song) {
    if (_running case (:final String uri, :final Future<SpotifyTrack> answer)
        when uri == song.uri) {
      return answer;
    }
    final Future<SpotifyTrack> answer = _ask(spotify, song);
    _running = (uri: song.uri, answer: answer);
    return answer;
  }

  Future<SpotifyTrack> _ask(RotorSpotify spotify, SpotifyTrack song) async {
    // Lets the caller keep this as the one running.
    await null;
    try {
      final SpotifyTrack full =
          spotify.knownSong(song) ?? await _request(spotify, song);
      // The player may know the song by another URI than Spotify answers.
      return _found = SpotifyTrack(
        id: song.id,
        uri: song.uri,
        name: full.name,
        duration: full.duration,
        artists: full.artists,
        album: full.album,
      );
    } finally {
      if (_running?.uri == song.uri) {
        _running = null;
      }
    }
  }

  /// Asks Spotify, or fails as before while it wants no requests.
  Future<SpotifyTrack> _request(RotorSpotify spotify, SpotifyTrack song) async {
    if (_wait case (:final Exception error, :final DateTime until)
        when clock.now().isBefore(until)) {
      throw error;
    }
    try {
      return await spotify.fullSong(song);
    } on Exception catch (error) {
      if (asksToWait(error)) {
        _wait = (
          error: error,
          until: clock.now().add(CachedList.waitAfter(error)),
        );
      }
      rethrow;
    }
  }
}

/// The state of an [ArtistsAndAlbumPanel]. Public so the screen can send it
/// the wheel, and tests can read what it shows.
class ArtistsAndAlbumPanelState extends State<ArtistsAndAlbumPanel>
    with PanelRows<ArtistsAndAlbumPanel> {
  late SpotifyTrack _song = widget.lookup.known(widget.player);
  Timer? _settle;
  bool _isInFront = true;

  // The row whose artist or album is being looked up, to open it.
  _Link? _opening;
  // Counts what was opened or called off, so an old answer opens nothing.
  int _openings = 0;
  Object? _error;

  late List<_Link> _links = ArtistsAndAlbumPanel._linksOf(_song);

  @override
  List<Object> get rowIds => _links;

  @override
  List<ListItem> get items => <ListItem>[
    for (final _Link link in _links)
      ListItem(
        title: _nameOf(link),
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

  String _nameOf(_Link link) => switch (link.artist) {
    final int index => _song.artists[index].name,
    null => _song.album!.name,
  };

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
      : ArtistsAndAlbumPanel.rowsAtFirst(player, widget.lookup);

  @override
  void initState() {
    super.initState();
    _startSettling();
    _changedAfterFrame();
  }

  /// The screen reads the rows as it builds, which is before they are here.
  void _changedAfterFrame() =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.onChanged?.call();
        }
      });

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A covered screen's tickers are off.
    final bool isInFront = TickerMode.valuesOf(context).enabled;
    if (isInFront != _isInFront) {
      _isInFront = isInFront;
      _startSettling();
    }
    // Already false while another screen slides in, or this one out.
    if (_opening != null && !(ModalRoute.isCurrentOf(context) ?? true)) {
      _callOff();
      restartHighlightTimer();
    }
  }

  @override
  void didUpdateWidget(ArtistsAndAlbumPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.player.trackUri != oldWidget.player.trackUri) {
      _song = widget.lookup.known(widget.player);
      _links = ArtistsAndAlbumPanel._linksOf(_song);
      _error = null;
      rowsChanged(another: true);
      _startSettling();
      _changedAfterFrame();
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
        () => unawaited(_complete(_song)),
      );
    }
  }

  /// Shows all of [song] once it's found. A failure shows only without rows.
  Future<void> _complete(SpotifyTrack song) async {
    Object? failure;
    try {
      await _lookUp(song);
      failure = const SpotifyApiNotFound();
    } on Exception catch (error) {
      failure = error;
    }
    if (mounted && song.uri == _song.uri && _links.isEmpty) {
      setState(() => _error = failure);
      widget.onChanged?.call();
    }
  }

  /// Asks Spotify for all of [song], and shows it if it still plays.
  Future<SpotifyTrack> _lookUp(SpotifyTrack song) async {
    _settle?.cancel();
    final SpotifyTrack full = await widget.lookup.find(widget.spotify, song);
    if (mounted && song.uri == _song.uri && !_isFull) {
      setState(() {
        _song = full;
        _links = ArtistsAndAlbumPanel._linksOf(_song);
        _error = null;
        rowsChanged(another: false);
      });
      widget.onChanged?.call();
    }
    return full;
  }

  void _callOff() {
    _openings++;
    _opening = null;
  }

  /// Opens nothing any more, and takes an error away.
  void _forget() {
    if (_opening != null || _error != null) {
      setState(() {
        _callOff();
        _error = null;
      });
      widget.onChanged?.call();
    }
  }

  @override
  bool step(int direction) {
    _forget();
    return super.step(direction);
  }

  @override
  bool menu() {
    final bool isMine = super.menu();
    if (isMine) {
      _forget();
    }
    return isMine;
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
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    final String name = _nameOf(link);
    ScreenSpec? spec = _screenOf(link, name, _song);
    if (spec == null) {
      final SpotifyTrack song = _song;
      final int opening = ++_openings;
      setState(() {
        _opening = link;
        _error = null;
      });
      widget.onChanged?.call();
      Object? failure;
      try {
        spec = _screenOf(link, name, await _lookUp(song));
        failure = spec == null ? const SpotifyApiNotFound() : null;
      } on Exception catch (error) {
        failure = error;
      }
      if (!mounted || opening != _openings) {
        return;
      }
      setState(() {
        _opening = null;
        _error = song.uri == _song.uri ? failure : null;
      });
      restartHighlightTimer();
      widget.onChanged?.call();
    }
    if (spec != null && (route?.isCurrent ?? false)) {
      unawaited(navigator.push(ScreenRoute<void>(spec)));
    }
  }

  /// The screen [link] leads to, whose row said [name], or null while [song]
  /// lacks its Spotify ID.
  ScreenSpec? _screenOf(_Link link, String name, SpotifyTrack song) {
    final int? index = link.artist;
    if (index == null) {
      final SpotifyAlbum? album = SongLinks.albumOf(song);
      return album == null ? null : SongLinks.album(widget.spotify, album);
    }
    final List<SpotifyArtist> artists = SongLinks.artistsOf(song);
    if (index >= artists.length) {
      return null;
    }
    // Spotify may spell the player's artist another way, or place it later.
    return SongLinks.artist(
      widget.spotify,
      artists[index].name == name
          ? artists[index]
          : artists.firstWhere(
              (SpotifyArtist artist) => artist.name == name,
              orElse: () => artists[index],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Object? error = _error;
    if (_links.isEmpty) {
      return Center(
        child: Semantics(
          liveRegion: true,
          child: Text(
            error == null
                ? ListScreen.loadingMessage
                : libraryErrorMessage(error) ?? ListRows.defaultErrorMessage,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textScaler: TextScaler.noScaling,
            style: RotorTheme.of(context).listDetailTextStyle,
          ),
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
