import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/art/list_art_panel.dart';
import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/lyrics/lyrics_panel.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/now_playing/album_art.dart';
import 'package:rotor/src/now_playing/artists_and_album_panel.dart';
import 'package:rotor/src/now_playing/panel_rows.dart';
import 'package:rotor/src/now_playing/panel_slide.dart';
import 'package:rotor/src/now_playing/panel_tabs.dart';
import 'package:rotor/src/now_playing/progress_bar.dart';
import 'package:rotor/src/now_playing/scrolling_names.dart';
import 'package:rotor/src/now_playing/shuffle_icon.dart';
import 'package:rotor/src/now_playing/track_progress.dart';
import 'package:rotor/src/now_playing/up_next_jump.dart';
import 'package:rotor/src/now_playing/up_next_panel.dart';
import 'package:rotor/src/playback/counted_playback.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/screens/hold_hint.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/screens/screen_page.dart';
import 'package:rotor/src/settings/hold_hint_place.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_queue.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// What the panel under the progress bar shows, in the order the center
/// button goes through them.
enum NowPlayingPanel {
  none(value: 'none', label: 'Panel closed', tab: null),
  upNext(value: 'up_next', label: 'Up Next', tab: 'Up Next'),
  artistsAndAlbum(
    value: 'artists_and_album',
    label: 'Artists and Album',
    tab: 'Album',
  ),
  lyrics(value: 'lyrics', label: 'Lyrics', tab: 'Lyrics');

  const NowPlayingPanel({
    required this.value,
    required this.label,
    required this.tab,
  });

  /// The text it's saved as.
  final String value;

  /// What a screen reader calls it.
  final String label;

  /// Its name in the row of tabs, or null for none.
  final String? tab;

  /// The share of the screen's height below the title bar an open panel takes,
  /// with its tabs, while the cover grows into the rest. It's rounded up to
  /// whole rows where that costs the cover next to nothing. It's the same for
  /// all, so the song stays where it is as one changes to another.
  static const double share = 1 / 3;
}

/// The Now Playing screen: the cover, title, artist and album of what
/// Spotify plays, and a progress bar with the elapsed and remaining time.
///
/// **Progress.** Spotify reports a player state only when something
/// changes, so between states the bar moves on from the last one every
/// frame while playing ([TrackProgress.positionAt]).
///
/// **Shuffle.** Between the times, a [ShuffleIcon] shows while Spotify says
/// that shuffle is on, whoever turned it on.
///
/// **The wheel scrubs** while connected. Each step moves
/// [TrackProgress.scrubStep] through the track, with a tick, and none at
/// either end; it stops [scrubEndMargin] before the end, so a scrub doesn't
/// skip to the next track. A marker shows on the bar while scrubbing. The
/// seek is sent once the wheel rests for [seekDelay], and the marker goes
/// after [scrubIdle] without a step, or at once with the center button.
/// After a seek, the bar shows its position until Spotify reports a state
/// within [seekAgreement] of it, or for [seekSettle] at most. App Remote
/// has no volume control, so the wheel doesn't set the volume.
///
/// **The center button** ends a scrub, or without one switches what the
/// [NowPlayingPanel] under the bar shows: nothing, what plays next
/// ([UpNextPanel]), the song's artists and album ([ArtistsAndAlbumPanel]), or
/// the lyrics ([LyricsPanel]). The cover, the
/// details and the bar stay, higher up and with a cover sized to leave the
/// panel its room. Dots at the bottom show that there is more. The choice is
/// kept in the settings, for the next song and the next time.
///
/// The wheel still scrubs, except over lyrics without times that don't fit,
/// which it scrolls, and over what plays next, where it moves a highlight.
/// Without a [LyricsScope], there are no lyrics, and without a login with a
/// queue, nothing plays next.
///
/// While a row of Up Next is highlighted, the center button plays its song
/// instead ([UpNextPanelState.select]).
///
/// **Holding the center button** opens the [LibraryOptions] of the song
/// playing, to add it to the library or remove it. An episode or a local
/// file has none, so holding is a normal press.
///
/// **⏮ and ⏭ skip within an episode**, [TrackProgress.skipBack] back and
/// [TrackProgress.skipForward] forward from the position shown, as the
/// iPod does for podcasts, and stop [scrubEndMargin] before the end. The
/// seek is sent at once, and the bar shows its position as after a scrub.
/// Like scrubbing, a skip needs the connection: while an episode is shown
/// without one, ⏮ and ⏭ do nothing. For a song, or an episode Spotify won't
/// seek in, they go to the previous and next track as on every screen. A
/// screen reader names them [skipBackLabel] and [skipForwardLabel] while
/// they skip.
///
/// ⏯ works as on every screen, through the device shell. MENU goes back.
/// With no track loaded, it shows [emptyMessage].
///
/// Opened right after a play of one of [startingUris], it shows nothing
/// until Spotify reports one of them as the track or the context, for
/// [startWait] at most, rather than the track before.
class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({this.startingUris = const <String>{}, super.key});

  /// The tracks, episodes or contexts just asked to play, if any.
  final Set<String> startingUris;

  /// How long the screen waits for [startingUris] before showing what
  /// Spotify reports anyway.
  static const Duration startWait = Duration(seconds: 2);

  /// How close Spotify's position must be to a sent seek's to count as
  /// having done it.
  static const Duration seekAgreement = Duration(seconds: 2);

  /// How far before the end a scrub stops.
  static const Duration scrubEndMargin = Duration(seconds: 1);

  /// What a screen reader calls ⏮ while it skips back in an episode.
  static const String skipBackLabel = 'Back 15 seconds';

  /// What a screen reader calls ⏭ while it skips forward in an episode.
  static const String skipForwardLabel = 'Forward 30 seconds';

  /// The title in the title bar.
  static const String title = 'Now Playing';

  /// Shown when no track is loaded.
  static const String emptyMessage = 'Nothing playing';

  /// How long the wheel rests before a scrub is sent to Spotify.
  static const Duration seekDelay = Duration(milliseconds: 300);

  /// How long after the last step the scrub marker stays.
  static const Duration scrubIdle = Duration(seconds: 2);

  /// How long Rotor shows a sent seek's position while waiting for Spotify
  /// to report it. After that it trusts Spotify's last state again.
  static const Duration seekSettle = Duration(seconds: 3);

  /// The share of the content's width the cover takes.
  static const double artFraction = 0.42;

  /// The most of the content's width the cover takes over a panel with a
  /// [NowPlayingPanel.share], so the names beside it stay readable.
  static const double largeArtFraction = 0.62;

  /// The gap between the screen's edges and the content.
  static const double margin = 14;

  /// Keys for tests.
  static const Key artKey = Key('now-playing-art');
  static const Key progressKey = Key('now-playing-progress');
  static const Key elapsedKey = Key('now-playing-elapsed');
  static const Key remainingKey = Key('now-playing-remaining');

  /// The two lines under the title: the artist and the album, or for an
  /// episode, the show and whatever else App Remote names as its album,
  /// such as the publisher. App Remote names an episode's show as its
  /// artist; if it doesn't, the album's name stands in for the show. A line
  /// that would only repeat the show is empty, and an empty line isn't
  /// shown.
  static ({String artist, String album}) labelsOf(PlayerState player) {
    if (!player.isEpisode) {
      return (artist: player.artistName, album: player.albumName);
    }
    final String show = player.artistName.isNotEmpty
        ? player.artistName
        : player.albumName;
    return (
      artist: show,
      album: player.albumName == show ? '' : player.albumName,
    );
  }

  @override
  State<NowPlayingScreen> createState() => NowPlayingScreenState();
}

/// The state of a [NowPlayingScreen]. Public so tests can read what it
/// shows.
class NowPlayingScreenState extends State<NowPlayingScreen>
    with TickerProviderStateMixin {
  Playback? _playback;
  PlayerState? _player;
  late final Ticker _ticker = createTicker((_) => _tick());

  // The position shown, and its fraction of the track for the bar.
  final ValueNotifier<Duration> _shownPosition = ValueNotifier<Duration>(
    Duration.zero,
  );
  final ValueNotifier<double> _fraction = ValueNotifier<double>(0);

  // A scrub position not sent yet, and the last one sent with when.
  Duration? _pending;
  ({Duration position, DateTime at})? _sent;
  bool _scrubbing = false;
  NowPlayingPanel _panel = NowPlayingPanel.none;
  bool _hasReadPanel = false;
  // New ones each time the panel changes, so that one that is chosen again
  // while it still slides out starts over, as it does later.
  GlobalKey<LyricsPanelState> _lyrics = GlobalKey<LyricsPanelState>();
  GlobalKey<UpNextPanelState> _upNext = GlobalKey<UpNextPanelState>();
  GlobalKey<ArtistsAndAlbumPanelState> _links =
      GlobalKey<ArtistsAndAlbumPanelState>();

  void _renewPanels() {
    _lyrics = GlobalKey<LyricsPanelState>();
    _upNext = GlobalKey<UpNextPanelState>();
    _links = GlobalKey<ArtistsAndAlbumPanelState>();
    _lyricsPanel = null;
    _upNextPanel = null;
    _linksPanel = null;
  }

  late final PanelSlide<NowPlayingPanel> _slide = PanelSlide<NowPlayingPanel>(
    vsync: this,
    onSettled: () => setState(() {}),
  );
  Timer? _seekTimer;
  Timer? _idleTimer;
  Timer? _settleTimer;

  // Waiting for the track just asked to play.
  bool _starting = false;
  Timer? _startTimer;

  // The bar's width in pixels, from the last layout, so the ticker skips
  // changes smaller than half a pixel.
  double _barWidth = 0;

  /// The position shown.
  Duration get position => _position;
  Duration get _position => _shownPosition.value;

  /// What the panel shows. Nothing while no track is loaded.
  NowPlayingPanel get panel =>
      _hasPanels && _panels.contains(_panel) ? _panel : NowPlayingPanel.none;

  bool get _hasPanels => !_starting && (_player?.hasTrack ?? false);

  List<NowPlayingPanel> get _panels => <NowPlayingPanel>[
    NowPlayingPanel.none,
    if (_playback != null && _queue != null) NowPlayingPanel.upNext,
    if (_spotify != null && ArtistsAndAlbumPanel.isFor(_player))
      NowPlayingPanel.artistsAndAlbum,
    if (LyricsScope.maybeOf(context) != null) NowPlayingPanel.lyrics,
  ];

  /// Spotify, or null while logged out or without it.
  RotorSpotify? get _spotify {
    final RotorSpotify? spotify = SpotifyScope.maybeOf(context);
    return (spotify?.account.isLoggedIn ?? false) ? spotify : null;
  }

  /// Spotify's queue, or null while logged out or without one.
  SpotifyQueue? get _queue => _spotify?.queue;

  // Only the panel chosen takes the wheel and the center button. One that is
  // still sliding out doesn't.
  UpNextPanelState? get _liveUpNext =>
      panel == NowPlayingPanel.upNext ? _upNext.currentState : null;
  ArtistsAndAlbumPanelState? get _liveLinks =>
      panel == NowPlayingPanel.artistsAndAlbum ? _links.currentState : null;
  LyricsPanelState? get _liveLyrics =>
      panel == NowPlayingPanel.lyrics ? _lyrics.currentState : null;

  /// The panel whose rows the wheel moves through, while it has any.
  PanelRows<StatefulWidget>? get _rows {
    final PanelRows<StatefulWidget>? rows = _liveUpNext ?? _liveLinks;
    return (rows?.hasRows ?? false) ? rows : null;
  }

  /// Whether Up Next is open and has no rows yet, so the wheel has nothing to
  /// do: it was turned for them, not for the song.
  bool get _waitsForRows =>
      panel == NowPlayingPanel.upNext &&
      (_upNext.currentState?.isLoading ?? true);

  /// The lyrics, while the wheel scrolls them rather than the song.
  LyricsPanelState? get _scrolledLyrics {
    final LyricsPanelState? lyrics = _liveLyrics;
    return (lyrics?.scrolls ?? false) ? lyrics : null;
  }

  /// Whether the scrub marker shows.
  bool get isScrubbing => _scrubbing;

  @override
  void initState() {
    super.initState();
    if (widget.startingUris.isNotEmpty) {
      _starting = true;
      _startTimer = Timer(NowPlayingScreen.startWait, () {
        if (mounted && _starting) {
          setState(() => _starting = false);
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_hasReadPanel) {
      _hasReadPanel = true;
      final String? saved = RotorSettings.maybeRead(context)?.nowPlayingPanel;
      _panel = NowPlayingPanel.values.firstWhere(
        (NowPlayingPanel panel) => panel.value == saved,
        orElse: () => NowPlayingPanel.none,
      );
    }
    final Playback? playback = PlaybackScope.maybeOf(context);
    if (playback != _playback) {
      _playback?.state.removeListener(_stateChanged);
      _playback = playback?..state.addListener(_stateChanged);
      // Building already: no setState.
      _readState();
    }
  }

  @override
  void dispose() {
    _playback?.state.removeListener(_stateChanged);
    // A scrub the wheel left before its delay still seeks.
    _sendSeek();
    _seekTimer?.cancel();
    _idleTimer?.cancel();
    _settleTimer?.cancel();
    _startTimer?.cancel();
    _ticker.dispose();
    _slide.dispose();
    _fraction.dispose();
    _shownPosition.dispose();
    super.dispose();
  }

  void _stateChanged() => setState(_readState);

  void _readState() {
    final PlayerState? player = _playback?.state.value.player;
    final PlayerState? old = _player;
    if (player == old) {
      return;
    }
    if (_starting &&
        player != null &&
        (widget.startingUris.contains(player.trackUri) ||
            widget.startingUris.contains(player.contextUri))) {
      _starting = false;
      _startTimer?.cancel();
    }
    if (player?.trackUri != old?.trackUri) {
      // A new track: a scrub in the old one is dropped.
      _pending = null;
      _sent = null;
      _scrubbing = false;
      _seekTimer?.cancel();
      _idleTimer?.cancel();
      _settleTimer?.cancel();
    } else {
      final ({Duration position, DateTime at})? sent = _sent;
      if (sent != null && player != null && _agrees(player, sent)) {
        // Spotify did the seek: trust it again.
        _sent = null;
        _settleTimer?.cancel();
      }
    }
    _player = player;
    final bool moving = player != null && player.hasTrack && !player.isPaused;
    if (moving && !_ticker.isActive) {
      unawaited(_ticker.start());
    } else if (!moving && _ticker.isActive) {
      _ticker.stop();
    }
    _refresh();
  }

  /// Whether [player] is where the seek [sent] put it, give or take
  /// [NowPlayingScreen.seekAgreement]. A state from before the seek, or
  /// sent while it waited in the queue, isn't.
  bool _agrees(PlayerState player, ({Duration position, DateTime at}) sent) {
    final DateTime now = clock.now();
    final Duration reported = TrackProgress.positionAt(player, now);
    final Duration expected = TrackProgress.advance(
      player,
      from: sent.position,
      since: sent.at,
      now: now,
    );
    return (reported - expected).abs() <= NowPlayingScreen.seekAgreement;
  }

  Duration _currentPosition() {
    final PlayerState? player = _player;
    if (player == null || !player.hasTrack) {
      return Duration.zero;
    }
    final Duration? pending = _pending;
    if (pending != null) {
      return pending;
    }
    final DateTime now = clock.now();
    final ({Duration position, DateTime at})? sent = _sent;
    if (sent != null) {
      return TrackProgress.advance(
        player,
        from: sent.position,
        since: sent.at,
        now: now,
      );
    }
    return TrackProgress.positionAt(player, now);
  }

  /// Sets the position shown. The caller rebuilds. Unless [force], the bar
  /// moves only by half a pixel or more.
  void _refresh({bool force = true}) {
    _shownPosition.value = _currentPosition();
    final double fraction = TrackProgress.fraction(
      _position,
      _player?.duration ?? Duration.zero,
    );
    if (force || (fraction - _fraction.value).abs() * _barWidth >= 0.5) {
      _fraction.value = fraction;
    }
  }

  /// Each frame while playing: moves the bar, and rebuilds the times once
  /// a second.
  void _tick() {
    final int shown = _position.inSeconds;
    _refresh(force: false);
    if (_position.inSeconds != shown) {
      setState(() {});
    }
  }

  bool _canScrub(PlayerState? player) =>
      // While waiting for a new track, the one shown isn't the one playing.
      !_starting &&
      _playback?.state.value.connection == PlaybackConnection.connected &&
      player != null &&
      player.hasTrack &&
      player.canSeek &&
      player.duration > Duration.zero;

  /// The position a step in [direction] scrubs to from [from]: never later
  /// than [NowPlayingScreen.scrubEndMargin] before the end, and never
  /// backwards for a step forwards (from later than that).
  Duration _scrubbed(PlayerState player, Duration from, int direction) =>
      TrackProgress.skipped(
        from,
        TrackProgress.scrubStep(player.duration) * direction,
        player.duration,
        endMargin: NowPlayingScreen.scrubEndMargin,
      );

  /// Whether ⏮ and ⏭ belong to the episode shown rather than to the
  /// previous and next track: for an episode Spotify can seek in, and for
  /// any episode while not connected, when they do nothing.
  bool _ownsSkipButtons(PlayerState? player) {
    if (_starting || player == null || !player.hasTrack || !player.isEpisode) {
      return false;
    }
    final bool connected =
        _playback?.state.value.connection == PlaybackConnection.connected;
    return !connected || _canScrub(player);
  }

  bool _step(int direction) {
    final PlayerState? player = _player;
    if (!_canScrub(player)) {
      return false;
    }
    final Duration from = _currentPosition();
    final Duration to = _scrubbed(player!, from, direction);
    if (to == from) {
      return false;
    }
    _pending = to;
    _seekTimer?.cancel();
    _seekTimer = Timer(NowPlayingScreen.seekDelay, _sendSeek);
    _idleTimer?.cancel();
    _idleTimer = Timer(NowPlayingScreen.scrubIdle, _endScrub);
    setState(() {
      _scrubbing = true;
      _refresh();
    });
    return true;
  }

  void _sendSeek() {
    final Duration? pending = _pending;
    final Playback? playback = _playback;
    if (pending == null || playback == null) {
      return;
    }
    _pending = null;
    _seekTimer?.cancel();
    _sent = (position: pending, at: clock.now());
    _settleTimer?.cancel();
    _settleTimer = Timer(NowPlayingScreen.seekSettle, _seekSettled);
    unawaited(playback.seek(pending));
  }

  /// Spotify didn't report the seek in time: show its last state again.
  void _seekSettled() {
    _sent = null;
    if (mounted) {
      setState(_refresh);
    }
  }

  /// Skips [by] within the episode shown, and returns whether ⏮ or ⏭ was
  /// taken: not for a song, which they leave for the previous and next
  /// track, nor for an episode Spotify won't seek in. Without the
  /// connection, or at either end, it does nothing, but still counts as
  /// taken, so the episode isn't skipped.
  bool _skip(Duration by) {
    final PlayerState? player = _player;
    if (!_ownsSkipButtons(player)) {
      return false;
    }
    if (!_canScrub(player)) {
      // The position shown may be stale without the connection.
      return true;
    }
    final Duration from = _currentPosition();
    final Duration to = TrackProgress.skipped(
      from,
      by,
      player!.duration,
      endMargin: NowPlayingScreen.scrubEndMargin,
    );
    if (to == from) {
      return true;
    }
    _pending = to;
    _sendSeek();
    setState(_refresh);
    return true;
  }

  /// Whether holding the center button opens options for the song playing:
  /// not for an episode or a local file, which can't be saved,
  /// nor with nothing shown or while logged out, as Spotify may still play
  /// after a logout.
  bool get _hasOptions {
    final PlayerState? player = _player;
    return !_starting &&
        player != null &&
        player.hasTrack &&
        !player.isEpisode &&
        LibraryOptions.canSave(player.trackUri) &&
        (SpotifyScope.maybeOf(context)?.account.isLoggedIn ?? false);
  }

  /// Opens the [LibraryOptions] of the song playing, and returns whether
  /// it did.
  bool _hold() {
    // The options of the row highlighted in Up Next, if there is one.
    final bool? held = _liveUpNext?.hold(context);
    if (held != null) {
      return held;
    }
    final PlayerState? player = _player;
    if (player == null || !_hasOptions) {
      return false;
    }
    HoldHint.end(context, HoldHintPlace.nowPlaying);
    _endScrub();
    LibraryOptions.open(
      context,
      uri: player.trackUri,
      title: player.trackName,
      art: PlayerCoverArt.of(player),
      info: SongInfo(GetInfo.songOf(player)),
    );
    return true;
  }

  void _endScrub() {
    _sendSeek();
    _idleTimer?.cancel();
    if (mounted && _scrubbing) {
      setState(() => _scrubbing = false);
    }
  }

  /// MENU takes the highlight of a panel away first.
  bool _menu() => _rows?.menu() ?? false;

  void _select() {
    if (_scrubbing) {
      _endScrub();
    } else if (_liveUpNext?.select() ?? false) {
      // The highlighted song plays, or the press came too late for it.
    } else if (_liveLinks?.select() ?? false) {
      // The highlighted artist or album opens, or the press came too late.
    } else if (_hasPanels && _panels.length > 1) {
      final List<NowPlayingPanel> panels = _panels;
      setState(
        () => _panel = panels[(panels.indexOf(panel) + 1) % panels.length],
      );
      RotorSettings.maybeRead(context)?.setNowPlayingPanel(_panel.value);
    }
  }

  bool _turn(int direction) =>
      _scrolledLyrics?.step(direction) ??
      _rows?.step(direction) ??
      (!_waitsForRows && _step(direction));

  bool _adjust(int direction) =>
      _scrolledLyrics?.adjust(direction) ??
      _rows?.step(direction) ??
      (!_waitsForRows && _step(direction));

  /// How to play the entry at [index] of the Up Next list: see [upNextPlan].
  UpNextPlan _plan(List<SpotifyTrack?> entries, int index) {
    final PlayerState? player = _player;
    final Playback? playback = _playback;
    final String? contextUri = player?.contextUri;
    final bool isLiked = contextUri?.contains(':collection') ?? false;
    final ({List<SpotifyTrack> songs, bool areAll})? loaded = contextUri == null
        ? null
        : SpotifyScope.maybeOf(context)?.loadedSongsOf(contextUri);
    return upNextPlan(
      entries: entries,
      index: index,
      added: SpotifyScope.maybeOf(context)?.queuedByRotor ?? const <String>[],
      contextUri: contextUri,
      alternativeContextUri: isLiked
          ? SpotifyMenus.likedSongsAlternativeUri
          : null,
      currentUri: player?.trackUri,
      songs: loaded?.songs ?? const <SpotifyTrack>[],
      hasAllSongs: loaded?.areAll ?? false,
      isShuffling: player?.isShuffling,
      listed: playback is CountedPlayback ? playback.listed : const <String>[],
    );
  }

  bool _previous() => _skip(-TrackProgress.skipBack);

  bool _next() => _skip(TrackProgress.skipForward);

  // The panel as last built.
  NowPlayingPanel _builtPanel = NowPlayingPanel.none;

  @override
  Widget build(BuildContext context) {
    final PlayerState? player = _player;
    if (panel != _builtPanel) {
      _builtPanel = panel;
      _renewPanels();
      // The panel before is still there during this build, and what the wheel
      // does and reads comes from the one that is there.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {});
        }
      });
    }
    final bool skips = _ownsSkipButtons(player);
    return WheelInput(
      onStep: _turn,
      onAdjust: _adjust,
      onSelect: _select,
      onHold: _hold,
      onMenu: _menu,
      onPrevious: _previous,
      onNext: _next,
      previousLabel: skips ? NowPlayingScreen.skipBackLabel : null,
      nextLabel: skips ? NowPlayingScreen.skipForwardLabel : null,
      semanticsValue:
          _scrolledLyrics?.semanticsValue ??
          _rows?.semanticsValue ??
          (_waitsForRows
              ? const WheelSemanticsValue(ListScreen.loadingMessage)
              : _semanticsValue(player)),
      child: ScreenPage(
        title: NowPlayingScreen.title,
        // Next to a highlighted row, the hint would mean the options of that.
        holdHint: _hasOptions && !_scrubbing && _rows?.highlighted == null
            ? HoldHintPlace.nowPlaying
            : null,
        holdHintFor: player?.trackUri,
        child: _starting
            ? const SizedBox.expand()
            : player == null || !player.hasTrack
            ? const _Empty()
            : _content(context, player),
      ),
    );
  }

  // The panels as last built. The same widget again isn't rebuilt, so the time
  // changing each second doesn't lay out and repaint them.
  LyricsPanel? _lyricsPanel;
  UpNextPanel? _upNextPanel;

  LyricsPanel _lyricsPanelFor(PlayerState player) {
    final LyricsLibrary library = LyricsScope.maybeOf(context)!;
    final LyricsPanel? last = _lyricsPanel;
    return last != null && last.player == player && last.library == library
        ? last
        : _lyricsPanel = LyricsPanel(
            key: _lyrics,
            player: player,
            position: _shownPosition,
            library: library,
            onChanged: _panelChanged,
          );
  }

  UpNextPanel _upNextPanelFor(SpotifyQueue queue) {
    final UpNextPanel? last = _upNextPanel;
    return last != null && last.queue == queue && last.playback == _playback
        ? last
        : _upNextPanel = UpNextPanel(
            key: _upNext,
            queue: queue,
            playback: _playback!,
            plan: _plan,
            added: SpotifyScope.maybeOf(context)?.addedToUpNext,
            recentlyAdded: () =>
                SpotifyScope.maybeOf(context)?.recentlyAddedToUpNext ??
                const <String>{},
            onError: SpotifyScope.maybeOf(context)?.loadFailed,
            onChanged: _panelChanged,
          );
  }

  ArtistsAndAlbumPanel? _linksPanel;
  final SongLookup _songLookup = SongLookup();

  ArtistsAndAlbumPanel _linksPanelFor(PlayerState player) {
    final RotorSpotify spotify = _spotify!;
    final ArtistsAndAlbumPanel? last = _linksPanel;
    return last != null && last.player == player && last.spotify == spotify
        ? last
        : _linksPanel = ArtistsAndAlbumPanel(
            key: _links,
            player: player,
            spotify: spotify,
            lookup: _songLookup,
            onChanged: _panelChanged,
          );
  }

  void _panelChanged() => setState(() {});

  WheelSemanticsValue? _semanticsValue(PlayerState? player) {
    if (_starting || player == null || !player.hasTrack) {
      return null;
    }
    String describe(Duration position) =>
        '${TrackProgress.elapsedText(position)} of '
        '${TrackProgress.elapsedText(player.duration)}';
    if (!_canScrub(player)) {
      return WheelSemanticsValue(describe(_position));
    }
    return WheelSemanticsValue(
      describe(_position),
      increased: describe(_scrubbed(player, _position, 1)),
      decreased: describe(_scrubbed(player, _position, -1)),
    );
  }

  /// How high a line of text in [style] is.
  static double _textHeight(BuildContext context, TextStyle style) =>
      _namesHeight(context, <(String, TextStyle, int)>[
        ('0', style, 1),
      ], double.infinity) -
      _namesGaps;

  /// The gaps above the artist and the album.
  static const double _namesGaps = 4 + 3;

  /// How high [names] are below each other in [width], each in its style and
  /// with its most lines, and with the gaps between them.
  static double _namesHeight(
    BuildContext context,
    List<(String, TextStyle, int)> names,
    double width,
  ) {
    final bool isBold = MediaQuery.boldTextOf(context);
    double height = _namesGaps;
    for (final (String text, TextStyle style, int lines) in names) {
      final TextPainter painter = TextPainter(
        text: TextSpan(
          text: text,
          style: isBold ? style.copyWith(fontWeight: FontWeight.bold) : style,
        ),
        textDirection: Directionality.of(context),
        locale: Localizations.maybeLocaleOf(context),
        maxLines: lines,
        ellipsis: '…',
      )..layout(maxWidth: math.max(0, width));
      height += text.isEmpty ? 0 : painter.height;
      painter.dispose();
    }
    return height;
  }

  Widget _content(BuildContext context, PlayerState player) {
    final RotorTheme theme = RotorTheme.of(context);
    final bool showsArt = DeviceLayout.of(context).showsArtPanel;
    final ({String artist, String album}) labels = NowPlayingScreen.labelsOf(
      player,
    );
    final NowPlayingPanel panel = this.panel;
    final List<NowPlayingPanel> panels = _panels;
    Widget details(_NameLines lines) => ScrollingNames(
      textAlign: showsArt ? TextAlign.start : TextAlign.center,
      // Two things moving at once would pull the eyes from the words.
      still:
          panel == NowPlayingPanel.lyrics &&
          (_liveLyrics?.follows(player) ?? false),
      names: <ScrollingName>[
        ScrollingName(
          player.trackName,
          theme.nowPlayingTitleStyle,
          maxLines: lines.title,
        ),
        if (labels.artist.isNotEmpty)
          ScrollingName(
            labels.artist,
            theme.nowPlayingArtistStyle,
            maxLines: lines.artist,
            gapAbove: 4,
          ),
        if (labels.album.isNotEmpty)
          ScrollingName(
            labels.album,
            theme.nowPlayingAlbumStyle,
            maxLines: lines.album,
            gapAbove: 3,
          ),
      ],
    );

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth - NowPlayingScreen.margin * 2;
        // Only read by the ticker, so no rebuild.
        _barWidth = width * MediaQuery.devicePixelRatioOf(context);
        final bool isOpen = panel != NowPlayingPanel.none;
        final List<NowPlayingPanel> tabs = panels.sublist(1);
        // The tabs, and the line above them.
        final double tabsHeight = tabs.isEmpty ? 0 : PanelTabs.height + 1;
        final double height = constraints.maxHeight - tabsHeight;
        final ({SongRoom room, _NameLines lines, double names}) fit = _fit(
          context,
          player,
          panel: panel,
          width: width,
          height: height,
          screenHeight: constraints.maxHeight,
          showsArt: showsArt,
        );
        final Object look = (constraints, theme, showsArt);
        _slide.aim(
          isOpen ? panel : null,
          tab: isOpen ? tabs.indexOf(panel) : 0,
          room: isOpen
              ? fit.room
              // What closes keeps its height on the way down.
              : SongRoom(
                  art: fit.room.art,
                  spare: 0,
                  panel: _slide.panelHeight,
                ),
          // Only for what the user sees change, not for another layout.
          animate:
              look == _look &&
              !MediaQuery.disableAnimationsOf(context) &&
              !MediaQuery.reduceMotionOf(context),
        );
        _look = look;
        final PanelPage<NowPlayingPanel>? current = _slide.current;
        current?.child = switch (current.panel) {
          NowPlayingPanel.none => null,
          NowPlayingPanel.upNext => _upNextPanelFor(_queue!),
          NowPlayingPanel.artistsAndAlbum => _linksPanelFor(player),
          NowPlayingPanel.lyrics => _lyricsPanelFor(player),
        };
        final Widget pages = Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            for (final PanelPage<NowPlayingPanel> page in _slide.pages)
              Positioned(
                key: ValueKey<int>(page.place),
                top: 0,
                left: 0,
                right: 0,
                height: page.height,
                child: _slide.move(
                  page,
                  // One sliding out stands still, and isn't there any more for
                  // a screen reader.
                  TickerMode(
                    enabled: page == current,
                    child: ExcludeSemantics(
                      excluding: page != current,
                      // Its own layer: neither the slide nor the gliding lines
                      // may repaint the rest.
                      child: RepaintBoundary(child: page.child),
                    ),
                  ),
                ),
              ),
          ],
        );
        final Widget about = details(fit.lines);
        if (showsArt) {
          _layNames(
            player,
            // Laid out once, in the room they end up with.
            (child: about, width: width - fit.room.art - 12, height: fit.names),
            fades: _slide.isMoving,
          );
        }
        Widget? song;
        PanelPose? built;
        return AnimatedBuilder(
          animation: _slide.animation,
          builder: (BuildContext context, _) {
            final PanelPose pose = _slide.pose;
            if (song == null ||
                built?.room != pose.room ||
                built?.open != pose.open) {
              song = _song(
                player,
                theme,
                pose,
                about: about,
                showsArt: showsArt,
              );
              built = pose;
            }
            return Stack(
              clipBehavior: Clip.hardEdge,
              children: <Widget>[
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: height,
                  child: CustomSingleChildLayout(
                    delegate: _SongPlace(pose.open),
                    child: song,
                  ),
                ),
                if (tabs.isNotEmpty)
                  Positioned(
                    top: height - pose.open * pose.room.panel,
                    left: 0,
                    right: 0,
                    height: tabsHeight + pose.room.panel,
                    child: RepaintBoundary(
                      child: ColoredBox(
                        color: theme.screenBackground,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Container(
                              height: 1,
                              color: theme.titleBarDividerColor,
                            ),
                            PanelTabs(
                              names: <String>[
                                for (final NowPlayingPanel panel in tabs)
                                  panel.tab!,
                              ],
                              position: pose.tab,
                              emphasis: pose.open,
                              label: isOpen
                                  ? '${panel.label}, '
                                        '${tabs.indexOf(panel) + 1} '
                                        'of ${tabs.length}'
                                  : panel.label,
                            ),
                            Expanded(child: ClipRect(child: pages)),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  // The size and the looks the screen was last laid out for.
  Object? _look;

  /// How the cover and [panel] share the [screenHeight], of which [height] is
  /// left for them and what's around the cover, and how many lines the names
  /// get beside it.
  ({SongRoom room, _NameLines lines, double names}) _fit(
    BuildContext context,
    PlayerState player, {
    required NowPlayingPanel panel,
    required double width,
    required double height,
    required double screenHeight,
    required bool showsArt,
  }) {
    final RotorTheme theme = RotorTheme.of(context);
    final ({String artist, String album}) labels = NowPlayingScreen.labelsOf(
      player,
    );
    double namesHeight(_NameLines lines, double width) =>
        _namesHeight(context, <(String, TextStyle, int)>[
          (player.trackName, theme.nowPlayingTitleStyle, lines.title),
          (labels.artist, theme.nowPlayingArtistStyle, lines.artist),
          (labels.album, theme.nowPlayingAlbumStyle, lines.album),
        ], width);
    if (panel == NowPlayingPanel.none) {
      const _NameLines lines = (title: 2, artist: 1, album: 1);
      // The cover never crowds out the progress bar on a short screen.
      final double art = showsArt
          ? math.max(
              0,
              math.min(width * NowPlayingScreen.artFraction, height - 90),
            )
          : 0;
      return (
        room: SongRoom(art: art, spare: 0, panel: 0),
        lines: lines,
        names: namesHeight(lines, width - art - 12),
      );
    }
    final double row = theme.listRowHeight;
    // Everything but the cover, the spare and the panel: the gaps, the bar and
    // the times.
    final double around =
        _topGap +
        _barGap +
        theme.progressBarHeight * 2 +
        _timesGap +
        _textHeight(context, theme.progressTimeTextStyle) +
        _bottomGap;
    if (!showsArt) {
      const _NameLines lines = (title: 2, artist: 1, album: 1);
      final double names = namesHeight(lines, width);
      return (
        room: SongRoom(
          art: 0,
          spare: 0,
          panel: math.max(row, height - around - names),
        ),
        lines: lines,
        names: names,
      );
    }
    // What the cover can't take is spread over the gaps, up to a limit.
    late double art;
    late double spare;
    void fit(double room) {
      art = math.min(
        math.max(room, row * 2.4),
        width * NowPlayingScreen.largeArtFraction,
      );
      spare = (room - art).clamp(0, 24);
    }

    double left() => height - around - art - spare;

    fit(screenHeight * (1 - NowPlayingPanel.share) - around);
    // A hair more than whole rows, so rounding never costs one.
    final double missing = (left() / row).ceil() * row + 0.1 - left();
    if (missing <= row * 0.4 && missing <= spare + row * 0.3) {
      final double fromSpare = math.min(missing, spare);
      spare -= fromSpare;
      art -= missing - fromSpare;
    }
    if (panel == NowPlayingPanel.lyrics) {
      final double lines =
          _liveLyrics?.leastHeight(
            context,
            player,
            width + NowPlayingScreen.margin * 2,
          ) ??
          0;
      if (lines > left()) {
        fit(height - lines - around);
      }
    }
    _NameLines lines = (title: art < row * 3.4 ? 1 : 2, artist: 1, album: 1);
    if (art > row * 3.4) {
      // Beside a large cover, names have less width and more height. The first
      // of these that fits it.
      const List<_NameLines> choices = <_NameLines>[
        (title: 3, artist: 2, album: 2),
        (title: 3, artist: 2, album: 1),
        (title: 2, artist: 2, album: 1),
      ];
      lines = choices.firstWhere(
        (_NameLines lines) => namesHeight(lines, width - art - 12) <= art,
        orElse: () => (title: 2, artist: 1, album: 1),
      );
    }
    return (
      room: SongRoom(art: art, spare: spare, panel: left()),
      lines: lines,
      names: namesHeight(lines, width - art - 12),
    );
  }

  // The names beside the cover, each with an ID it keeps. While the panel opens
  // or closes, they may have to break into other lines: then the ones before
  // are there too, and fade out before the new ones fade in, as two texts in
  // one place can't be read.
  List<(int, _Names)> _names = const <(int, _Names)>[];
  String? _namesOf;

  // How far the fade is: from -1, with only the ones before, over 0, with
  // none, to 1. Each slide goes on from where the last one left it.
  double _namesAt = 1;
  double _namesFrom = 1;
  Object? _namesSlide;
  int _namesId = 0;

  void _layNames(PlayerState player, _Names names, {required bool fades}) {
    final (int, _Names)? last = _names.lastOrNull;
    final bool isSameSong = _namesOf == player.trackUri;
    _namesOf = player.trackUri;
    final bool isNewSlide = _namesSlide != _slide.animation;
    _namesSlide = _slide.animation;
    if (last == null || !isSameSong || !fades) {
      _names = <(int, _Names)>[(last?.$1 ?? _namesId, names)];
      _namesAt = _namesFrom = 1;
      return;
    }
    if (isNewSlide) {
      _namesFrom = _namesAt;
    }
    final (int, _Names) first = _names.first;
    if (last.$2.height == names.height) {
      _names = <(int, _Names)>[if (_names.length > 1) first, (last.$1, names)];
      return;
    }
    if (_names.length > 1 && first.$2.height == names.height) {
      // Back to the ones before.
      _names = <(int, _Names)>[last, (first.$1, names)];
      _namesFrom = -_namesAt;
    } else if (_namesAt > 0) {
      _names = <(int, _Names)>[last, (++_namesId, names)];
      _namesFrom = -_namesAt;
    } else {
      // The last ones never showed.
      _names = <(int, _Names)>[first, (++_namesId, names)];
      _namesFrom = _namesAt;
    }
    _namesAt = _namesFrom;
  }

  Widget _namesLayer(int id, _Names names) {
    final bool isCurrent = id == _names.last.$1;
    _namesAt = _namesFrom + (1 - _namesFrom) * _slide.progress;
    final double shown = (isCurrent ? _namesAt : -_namesAt).clamp(0, 1);
    return TickerMode(
      key: ValueKey<int>(id),
      enabled: isCurrent,
      child: ExcludeSemantics(
        excluding: !isCurrent,
        child: Opacity(
          opacity: shown,
          child: OverflowBox(
            fit: OverflowBoxFit.deferToChild,
            alignment: Alignment.centerLeft,
            minWidth: names.width,
            maxWidth: names.width,
            child: names.child,
          ),
        ),
      ),
    );
  }

  // The gaps around the song with a panel open, and the one above the bar and
  // below it. The closed screen only has the one above the bar.
  static const double _topGap = 12;
  static const double _barGap = 10;
  static const double _closedBarGap = 18;
  static const double _timesGap = 2;
  static const double _bottomGap = 6;

  /// The cover, [about] beside it, the bar and the times, as [pose] has them.
  /// Unless it [showsArt], there's no cover.
  Widget _song(
    PlayerState player,
    RotorTheme theme,
    PanelPose pose, {
    required Widget about,
    required bool showsArt,
  }) {
    double gap(double closed, double open) =>
        closed + (open + pose.room.spare / 3 - closed) * pose.open;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        NowPlayingScreen.margin,
        gap(0, _topGap),
        NowPlayingScreen.margin,
        gap(0, _bottomGap),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (showsArt && pose.room.art > 0)
            Row(
              children: <Widget>[
                SizedBox.square(
                  key: NowPlayingScreen.artKey,
                  dimension: pose.room.art,
                  child: AlbumArt(imageRef: player.imageRef),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.centerLeft,
                    children: <Widget>[
                      for (final (int id, _Names names) in _names)
                        _namesLayer(id, names),
                    ],
                  ),
                ),
              ],
            )
          else
            about,
          SizedBox(height: gap(_closedBarGap, _barGap)),
          ProgressBar(
            key: NowPlayingScreen.progressKey,
            fraction: _fraction,
            scrubbing: _scrubbing,
          ),
          const SizedBox(height: _timesGap),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  TrackProgress.elapsedText(_position),
                  key: NowPlayingScreen.elapsedKey,
                  textScaler: TextScaler.noScaling,
                  style: theme.progressTimeTextStyle,
                ),
              ),
              if (player.isShuffling ?? false)
                ShuffleIcon(
                  color: theme.progressTimeTextStyle.color!,
                  // As high as the digits beside it.
                  height: theme.progressTimeTextStyle.fontSize! * 0.7,
                ),
              Expanded(
                child: Text(
                  TrackProgress.remainingText(_position, player.duration),
                  key: NowPlayingScreen.remainingKey,
                  textAlign: TextAlign.end,
                  textScaler: TextScaler.noScaling,
                  style: theme.progressTimeTextStyle,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Puts the song in the middle while the panel is closed, and at the top once
/// it's [open].
class _SongPlace extends SingleChildLayoutDelegate {
  const _SongPlace(this.open);

  final double open;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.tightFor(width: constraints.maxWidth)
          .copyWith(maxHeight: double.infinity);

  @override
  Offset getPositionForChild(Size size, Size childSize) =>
      Offset(0, math.max(0, size.height - childSize.height) / 2 * (1 - open));

  @override
  bool shouldRelayout(_SongPlace oldDelegate) => open != oldDelegate.open;
}

/// The most lines each name gets beside the cover.
typedef _NameLines = ({int title, int artist, int album});

/// The names as laid out in a width, and how high that makes them.
typedef _Names = ({Widget child, double width, double height});

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(
        NowPlayingScreen.emptyMessage,
        textScaler: TextScaler.noScaling,
        style: RotorTheme.of(context).listDetailTextStyle,
      ),
    );
  }
}
