import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/art/list_art_panel.dart';
import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/library/get_info.dart';
import 'package:rotor/src/library/library_options.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/lyrics/lyrics_view.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/now_playing/album_art.dart';
import 'package:rotor/src/now_playing/page_dots.dart';
import 'package:rotor/src/now_playing/progress_bar.dart';
import 'package:rotor/src/now_playing/track_progress.dart';
import 'package:rotor/src/now_playing/up_next.dart';
import 'package:rotor/src/now_playing/up_next_jump.dart';
import 'package:rotor/src/playback/counted_playback.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/screens/screen_page.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The pages of [NowPlayingScreen], in order.
enum NowPlayingPage { cover, lyrics, upNext }

/// The Now Playing screen: the cover, title, artist and album of what
/// Spotify plays, and a progress bar with the elapsed and remaining time.
///
/// **Progress.** Spotify reports a player state only when something
/// changes, so between states the bar moves on from the last one every
/// frame while playing ([TrackProgress.positionAt]).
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
/// **The center button** ends a scrub, or without one goes on to the next
/// of the [NowPlayingPage]s: the cover and the bar, the lyrics
/// ([LyricsView]), what plays next ([UpNextSource]), and the cover again.
/// Dots at the bottom show the pages. On the others, the wheel scrolls, ⏯ ⏮
/// ⏭ work as here, and MENU comes back to the cover. A page without what it
/// needs, a [LyricsScope] or a login with a queue, is left out.
///
/// **On Up Next**, the center button plays the highlighted song
/// ([UpNextJump]), and then the cover shows. Leaving the page, or any other
/// button that changes what plays, stops it on the way.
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

  /// The title of the page with what plays next.
  static const String upNextTitle = 'Up Next';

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
    with SingleTickerProviderStateMixin {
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
  NowPlayingPage _page = NowPlayingPage.cover;

  // The Up Next list while its page is open.
  ListSpec? _upNext;

  // Plays the song chosen in it, while that runs.
  UpNextJump? _jump;

  // Completes once the last one has ended.
  Future<void> _jumpEnd = Future<void>.value();
  late final AppLifecycleListener _lifecycle;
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

  /// The page shown. While nothing is loaded, it's the cover's.
  NowPlayingPage get page =>
      _hasPages && _pages.contains(_page) ? _page : NowPlayingPage.cover;

  bool get _hasPages => !_starting && (_player?.hasTrack ?? false);

  List<NowPlayingPage> get _pages {
    final RotorSpotify? spotify = SpotifyScope.maybeOf(context);
    return <NowPlayingPage>[
      NowPlayingPage.cover,
      if (LyricsScope.maybeOf(context) != null) NowPlayingPage.lyrics,
      if (_playback != null &&
          spotify?.queue != null &&
          spotify!.account.isLoggedIn)
        NowPlayingPage.upNext,
    ];
  }

  /// Whether the scrub marker shows.
  bool get isScrubbing => _scrubbing;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _stopJump);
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
    _stopJump();
    _lifecycle.dispose();
    _playback?.state.removeListener(_stateChanged);
    // A scrub the wheel left before its delay still seeks.
    _sendSeek();
    _seekTimer?.cancel();
    _idleTimer?.cancel();
    _settleTimer?.cancel();
    _startTimer?.cancel();
    _ticker.dispose();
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
    if (_position.inSeconds != shown && page == NowPlayingPage.cover) {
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

  /// Opens the [LibraryOptions] of the song playing, and returns whether
  /// it did: not for an episode or a local file, which can't be saved,
  /// nor with nothing shown or while logged out, as Spotify may still play
  /// after a logout.
  bool _hold() {
    final PlayerState? player = _player;
    if (_starting ||
        player == null ||
        !player.hasTrack ||
        player.isEpisode ||
        !LibraryOptions.canSave(player.trackUri) ||
        !(SpotifyScope.maybeOf(context)?.account.isLoggedIn ?? false)) {
      return false;
    }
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

  void _select() {
    if (_scrubbing) {
      _endScrub();
    } else {
      _nextPage();
    }
  }

  void _nextPage() {
    if (_hasPages) {
      final List<NowPlayingPage> pages = _pages;
      _show(pages[(pages.indexOf(page) + 1) % pages.length]);
    }
  }

  void _show(NowPlayingPage page) => setState(() {
    _stopJump();
    _page = page;
    _upNext = page == NowPlayingPage.upNext ? _upNextSpec() : null;
  });

  ListSpec _upNextSpec() => ListSpec.source(
    title: NowPlayingScreen.upNextTitle,
    source: (BuildContext context) {
      final RotorSpotify spotify = SpotifyScope.maybeOf(context)!;
      return UpNextSource(
        queue: spotify.queue!,
        playback: _playback!,
        onSelect: _playUpNext,
        added: spotify.addedToUpNext,
        recentlyAdded: spotify.recentlyAddedToUpNext,
        onError: spotify.loadFailed,
      );
    },
  );

  /// Plays the song chosen in Up Next, and then shows the cover. Choosing
  /// another one on the way there plays that instead.
  void _playUpNext(UpNextSource source, int id) {
    final Playback? playback = _playback;
    if (playback is! CountedPlayback) {
      _nextPage();
      return;
    }
    source.starting = id;
    // One that was stopped can't be sent elsewhere: another takes over.
    if (!(_jump?.isWanted ?? false)) {
      _stopJump();
      final ListSpec? list = _upNext;
      final ModalRoute<Object?>? route = ModalRoute.of(context);
      final RotorSpotify spotify = SpotifyScope.maybeOf(context)!;
      final UpNextJump jump = UpNextJump(
        playback: playback,
        source: source,
        mayGoOn: () =>
            mounted && identical(_upNext, list) && (route?.isCurrent ?? true),
        inContext: (List<SpotifyTrack?> path) => _inContext(spotify, path),
        pausesFirst:
            RotorSettings.maybeRead(context)?[BoolSetting.pausesToSkip] ??
            false,
      );
      _jump = jump;
      _jumpEnd = _finish(jump, source, list, after: _jumpEnd);
    }
  }

  Future<void> _finish(
    UpNextJump jump,
    UpNextSource source,
    ListSpec? list, {
    required Future<void> after,
  }) async {
    // One at a time: a stopped one may still wait for its last skip.
    await after;
    final bool started = await jump.run();
    // Another may have taken over, whose song is starting now.
    if (_jump != null && !identical(_jump, jump)) {
      return;
    }
    _jump = null;
    source.starting = null;
    // The user may have gone elsewhere meanwhile.
    if (started && mounted && identical(_upNext, list)) {
      _show(NowPlayingPage.cover);
    }
  }

  void _stopJump() {
    _jump?.stop();
    _jump = null;
  }

  /// The request that plays the last of [path] in the playlist or album that
  /// plays, if Rotor has its songs and [path] is certain to follow there.
  Future<PlayRequest?> _inContext(
    RotorSpotify spotify,
    List<SpotifyTrack?> path,
  ) async {
    final PlayerState? player = _player;
    final String? contextUri = player?.contextUri;
    final List<SpotifyTrack>? songs = contextUri == null
        ? null
        : spotify.loadedSongsOf(contextUri);
    if (songs == null) {
      return null;
    }
    final PlayRequest? request = requestInContext(
      contextUri: contextUri!,
      songs: songs,
      currentUri: player!.trackUri,
      path: path,
    );
    if (request == null) {
      return null;
    }
    try {
      final String? inOrder = await spotify.queue!.contextInOrder();
      return inOrder == contextUri ? request : null;
    } on Exception {
      return null;
    }
  }

  bool _previous() => _skip(-TrackProgress.skipBack);

  bool _next() => _skip(TrackProgress.skipForward);

  @override
  Widget build(BuildContext context) {
    final PlayerState? player = _player;
    final bool skips = _ownsSkipButtons(player);
    final String? previousLabel = skips ? NowPlayingScreen.skipBackLabel : null;
    final String? nextLabel = skips ? NowPlayingScreen.skipForwardLabel : null;
    final List<NowPlayingPage> pages = _pages;
    final NowPlayingPage page = this.page;
    final Widget content = switch (page) {
      NowPlayingPage.cover => _buildTrack(
        context,
        player,
        previousLabel,
        nextLabel,
      ),
      NowPlayingPage.lyrics => LyricsView(
        player: player!,
        position: _shownPosition,
        library: LyricsScope.maybeOf(context)!,
        onNextPage: _nextPage,
        onHold: _hold,
        onPrevious: _previous,
        onNext: _next,
        previousLabel: previousLabel,
        nextLabel: nextLabel,
      ),
      NowPlayingPage.upNext => ListScreen(
        spec: _upNext!,
        onSelectNothing: _nextPage,
        onPrevious: _previous,
        onNext: _next,
        previousLabel: previousLabel,
        nextLabel: nextLabel,
      ),
    };
    return PopScope<Object?>(
      // MENU goes back to the cover first.
      canPop: page == NowPlayingPage.cover,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) {
          _show(NowPlayingPage.cover);
        }
      },
      child: pages.length > 1 && (_starting || _hasPages)
          ? Column(
              children: <Widget>[
                Expanded(child: content),
                PageDots(count: pages.length, index: pages.indexOf(page)),
              ],
            )
          : content,
    );
  }

  Widget _buildTrack(
    BuildContext context,
    PlayerState? player,
    String? previousLabel,
    String? nextLabel,
  ) {
    return WheelInput(
      onStep: _step,
      onSelect: _select,
      onHold: _hold,
      onPrevious: _previous,
      onNext: _next,
      previousLabel: previousLabel,
      nextLabel: nextLabel,
      semanticsValue: _semanticsValue(player),
      child: ScreenPage(
        title: NowPlayingScreen.title,
        child: _starting
            ? const SizedBox.expand()
            : player == null || !player.hasTrack
            ? const _Empty()
            : _content(context, player),
      ),
    );
  }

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

  Widget _content(BuildContext context, PlayerState player) {
    final RotorTheme theme = RotorTheme.of(context);
    final bool showsArt = DeviceLayout.of(context).showsArtPanel;
    final CrossAxisAlignment textAlignment = showsArt
        ? CrossAxisAlignment.start
        : CrossAxisAlignment.center;
    final TextAlign textAlign = showsArt ? TextAlign.start : TextAlign.center;

    Widget line(String text, TextStyle style, {int maxLines = 1}) => Text(
      text,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      textAlign: textAlign,
      // Laid out to fit the screen, like the list rows.
      textScaler: TextScaler.noScaling,
      style: style,
    );

    final ({String artist, String album}) labels = NowPlayingScreen.labelsOf(
      player,
    );
    final Widget details = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: textAlignment,
      children: <Widget>[
        line(player.trackName, theme.nowPlayingTitleStyle, maxLines: 2),
        if (labels.artist.isNotEmpty) ...<Widget>[
          const SizedBox(height: 4),
          line(labels.artist, theme.nowPlayingArtistStyle),
        ],
        if (labels.album.isNotEmpty) ...<Widget>[
          const SizedBox(height: 3),
          line(labels.album, theme.nowPlayingAlbumStyle),
        ],
      ],
    );

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double width = constraints.maxWidth - NowPlayingScreen.margin * 2;
        // Only read by the ticker, so no rebuild.
        _barWidth = width * MediaQuery.devicePixelRatioOf(context);
        // The cover never crowds out the progress bar on a short screen.
        final double art = math.max(
          0,
          math.min(
            width * NowPlayingScreen.artFraction,
            constraints.maxHeight - 90,
          ),
        );
        return Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: NowPlayingScreen.margin,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (showsArt && art > 0)
                Row(
                  children: <Widget>[
                    SizedBox.square(
                      key: NowPlayingScreen.artKey,
                      dimension: art,
                      child: AlbumArt(imageRef: player.imageRef),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: details),
                  ],
                )
              else
                details,
              const SizedBox(height: 18),
              ProgressBar(
                key: NowPlayingScreen.progressKey,
                fraction: _fraction,
                scrubbing: _scrubbing,
              ),
              const SizedBox(height: 2),
              Row(
                children: <Widget>[
                  Text(
                    TrackProgress.elapsedText(_position),
                    key: NowPlayingScreen.elapsedKey,
                    textScaler: TextScaler.noScaling,
                    style: theme.progressTimeTextStyle,
                  ),
                  const Spacer(),
                  Text(
                    TrackProgress.remainingText(_position, player.duration),
                    key: NowPlayingScreen.remainingKey,
                    textScaler: TextScaler.noScaling,
                    style: theme.progressTimeTextStyle,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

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
