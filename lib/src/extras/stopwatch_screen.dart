import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/extras/stopwatch.dart';
import 'package:rotor/src/feedback/wheel_feedback.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/screens/clock_screen.dart';
import 'package:rotor/src/screens/screen_page.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The Stopwatch timer: the time run, large, then the laps, newest first.
///
/// - The center button starts the stopwatch, and pauses it while it runs.
/// - ⏭ records a lap while it runs, with the song playing and its artist.
///   While the stopwatch has a time, paused or running, ⏭ belongs to it and
///   never skips the song; only a reset stopwatch lets ⏭ skip as on every
///   screen. Until the first lap, a caption under the time says so.
/// - Holding the center button while paused resets it, saving a run with
///   laps to Stopwatch → Logs. Held at any other time, it does nothing, and
///   letting go isn't a press.
/// - The wheel scrolls the laps when they don't all fit.
/// - MENU goes back. The stopwatch keeps running: it belongs to the app,
///   not the screen ([RotorStopwatch]).
///
/// Only the time redraws every frame while the stopwatch runs and the
/// screen is shown ([StopwatchTime]); the rest of the screen rebuilds when
/// the stopwatch changes.
class StopwatchScreen extends StatefulWidget {
  const StopwatchScreen({super.key});

  /// The title bar's text.
  static const String title = 'Stopwatch';

  /// What a lap shows for its song when nothing was playing.
  static const String noSong = '—';

  /// The caption under the time until the first lap.
  static const String lapHint = '⏭ Lap';

  /// The key of the large time, for tests.
  static const Key timeKey = Key('stopwatch-time');

  /// The key of the current lap's line, for tests.
  static const Key currentLapKey = Key('stopwatch-current-lap');

  /// The key of the caption under the time before the first lap, for tests.
  static const Key hintKey = Key('stopwatch-hint');

  /// Opens the timer.
  static void open(BuildContext context) =>
      unawaited(Navigator.of(context).push(StopwatchRoute()));

  @override
  State<StopwatchScreen> createState() => StopwatchScreenState();
}

/// The route to the [StopwatchScreen], with the same slide as every screen.
class StopwatchRoute extends PageRouteBuilder<void> {
  StopwatchRoute()
    : super(
        settings: const RouteSettings(name: StopwatchScreen.title),
        transitionDuration: ScreenRoute.duration,
        reverseTransitionDuration: ScreenRoute.duration,
        pageBuilder: (
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
        ) => const StopwatchScreen(),
        transitionsBuilder: ScreenRoute.slide,
      );
}

/// The state of a [StopwatchScreen]. Public so tests can check which laps
/// are in view.
class StopwatchScreenState extends State<StopwatchScreen> {
  RotorStopwatch? _stopwatch;

  // The whole seconds run, for the screen reader's value, kept by the
  // time's ticker.
  final ValueNotifier<int> _seconds = ValueNotifier<int>(0);

  // The newest lap in view, counted from the newest, and how many fit, as
  // of the last layout.
  int _first = 0;
  int _fits = 0;

  /// The index, counted from the newest lap, of the first lap in view.
  @visibleForTesting
  int get firstLapInView => _first;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final RotorStopwatch? stopwatch = RotorStopwatch.maybeOf(context);
    if (stopwatch != _stopwatch) {
      _stopwatch?.removeListener(_changed);
      _stopwatch = stopwatch?..addListener(_changed);
      _seconds.value = stopwatch?.elapsed.inSeconds ?? 0;
    }
  }

  @override
  void dispose() {
    _stopwatch?.removeListener(_changed);
    _seconds.dispose();
    super.dispose();
  }

  void _changed() {
    _seconds.value = _stopwatch?.elapsed.inSeconds ?? 0;
    setState(() {});
  }

  void _tick() => unawaited(WheelFeedback.maybeOf(context)?.tick());

  void _select() {
    final RotorStopwatch? stopwatch = _stopwatch;
    if (stopwatch == null) {
      return;
    }
    stopwatch.toggle();
    _tick();
  }

  // A hold resets a paused stopwatch. Otherwise it does nothing, and still
  // counts as handled, so letting go doesn't start or pause it.
  bool _hold() {
    final RotorStopwatch? stopwatch = _stopwatch;
    if (stopwatch != null && stopwatch.reset()) {
      _first = 0;
      _tick();
    }
    return true;
  }

  // ⏭ is the stopwatch's while it has a time: a lap while running, nothing
  // while paused. Only a reset stopwatch lets ⏭ skip the song.
  bool _next() {
    final RotorStopwatch? stopwatch = _stopwatch;
    if (stopwatch == null || stopwatch.isReset) {
      return false;
    }
    final PlayerState? player = _playing();
    if (stopwatch.lap(song: player?.trackName, artist: _artistOf(player))) {
      // The new lap goes on top, so it's in view.
      _first = 0;
      _tick();
    }
    return true;
  }

  /// What's playing now, or null if nothing is.
  PlayerState? _playing() {
    final PlayerState? player = PlaybackScope.maybeOf(context)
        ?.state
        .value
        .player;
    if (player == null || player.isPaused || player.trackName.isEmpty) {
      return null;
    }
    return player;
  }

  static String? _artistOf(PlayerState? player) {
    final String? artist = player?.artistName;
    return artist == null || artist.isEmpty ? null : artist;
  }

  bool _step(int direction) {
    final int laps = _stopwatch?.laps.length ?? 0;
    final int last = laps - _fits < 0 ? 0 : laps - _fits;
    final int first = (_first + direction).clamp(0, last);
    if (first == _first) {
      return false;
    }
    setState(() => _first = first);
    return true;
  }

  /// What a screen reader hears as the wheel's value, such as "Running,
  /// 1 minute 2 seconds, 3 laps".
  String _spoken(int seconds) {
    final RotorStopwatch? stopwatch = _stopwatch;
    final List<StopwatchLap> laps = stopwatch?.laps ?? const <StopwatchLap>[];
    final String state = (stopwatch?.isRunning ?? false)
        ? 'Running'
        : (stopwatch?.isReset ?? true)
        ? 'Stopped'
        : 'Paused';
    return <String>[
      state,
      spokenStopwatchTime(Duration(seconds: seconds)),
      if (laps.isNotEmpty) '${laps.length} lap${laps.length == 1 ? '' : 's'}',
    ].join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final RotorStopwatch? stopwatch = _stopwatch;
    final List<StopwatchLap> laps = stopwatch?.laps ?? const <StopwatchLap>[];
    final bool reset = stopwatch?.isReset ?? true;
    final Widget page = ScreenPage(
      title: StopwatchScreen.title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const SizedBox(height: 6),
          if (stopwatch == null)
            const SizedBox.shrink()
          else
            StopwatchTime(stopwatch: stopwatch, seconds: _seconds),
          const SizedBox(height: 4),
          if (laps.isNotEmpty)
            Container(height: 1, color: theme.titleBarDividerColor),
          Expanded(child: _lapList(theme, laps)),
        ],
      ),
    );
    return ValueListenableBuilder<int>(
      valueListenable: _seconds,
      builder: (BuildContext context, int seconds, Widget? page) => WheelInput(
        onStep: _step,
        onSelect: _select,
        onHold: _hold,
        onNext: _next,
        nextLabel: reset ? null : 'Lap',
        semanticsValue: WheelSemanticsValue(_spoken(seconds)),
        child: page!,
      ),
      child: page,
    );
  }

  Widget _lapList(RotorTheme theme, List<StopwatchLap> laps) {
    final double lapHeight = lapHeightFor(theme);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        _fits = (constraints.maxHeight / lapHeight).floor();
        final int last = laps.length - _fits < 0 ? 0 : laps.length - _fits;
        if (_first > last) {
          _first = last;
        }
        final int end = (_first + _fits).clamp(0, laps.length);
        return ClipRect(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (int i = _first; i < end; i++)
                SizedBox(
                  height: lapHeight,
                  child: LapRow(
                    number: laps.length - i,
                    lap: laps[laps.length - 1 - i],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  /// The height of one lap in the list: a list row's title line and a
  /// detail line.
  static double lapHeightFor(RotorTheme theme) =>
      (theme.listRowHeight * 1.5).roundToDouble();
}

/// The large time and the line under it: the current lap's time, or the
/// ⏭ caption before the first lap.
///
/// While the stopwatch runs and this is shown, a ticker redraws it every
/// frame, reading the time from [stopwatch], and keeps [seconds] at the
/// whole seconds run. Only this widget rebuilds per frame. A screen reader
/// doesn't read it: the wheel's value says the time in whole seconds.
class StopwatchTime extends StatefulWidget {
  const StopwatchTime({
    required this.stopwatch,
    required this.seconds,
    super.key,
  });

  final RotorStopwatch stopwatch;

  /// Set to the whole seconds run on each frame.
  final ValueNotifier<int> seconds;

  @override
  State<StopwatchTime> createState() => _StopwatchTimeState();
}

class _StopwatchTimeState extends State<StopwatchTime>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    widget.stopwatch.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(StopwatchTime oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stopwatch != widget.stopwatch) {
      oldWidget.stopwatch.removeListener(_sync);
      widget.stopwatch.addListener(_sync);
      _sync();
    }
  }

  @override
  void dispose() {
    widget.stopwatch.removeListener(_sync);
    _ticker.dispose();
    super.dispose();
  }

  void _sync() {
    final bool running = widget.stopwatch.isRunning;
    if (running && !_ticker.isActive) {
      unawaited(_ticker.start());
    } else if (!running && _ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final RotorStopwatch stopwatch = widget.stopwatch;
    final Duration elapsed = stopwatch.elapsed;
    final List<StopwatchLap> laps = stopwatch.laps;
    // Updated after the frame, as listeners rebuild.
    final int seconds = elapsed.inSeconds;
    if (widget.seconds.value != seconds) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        widget.seconds.value = seconds;
      });
    }
    final TextStyle small = theme.clockDateTextStyle.copyWith(
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
    return ExcludeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                formatStopwatchTime(elapsed),
                key: StopwatchScreen.timeKey,
                style: theme.clockTimeTextStyle,
                maxLines: 1,
                textScaler: TextScaler.noScaling,
              ),
            ),
          ),
          SizedBox(
            height: 18,
            child: Center(
              child: laps.isEmpty
                  ? Text(
                      StopwatchScreen.lapHint,
                      key: StopwatchScreen.hintKey,
                      style: small,
                      maxLines: 1,
                      textScaler: TextScaler.noScaling,
                    )
                  : Text(
                      'Lap ${laps.length + 1}  '
                      '${formatStopwatchTime(stopwatch.currentSplit)}',
                      key: StopwatchScreen.currentLapKey,
                      style: small,
                      maxLines: 1,
                      textScaler: TextScaler.noScaling,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One lap in the stopwatch's list: its number and split on the first
/// line, the song and artist and the total on the second.
class LapRow extends StatelessWidget {
  const LapRow({required this.number, required this.lap, super.key});

  /// The lap's number, from 1.
  final int number;

  final StopwatchLap lap;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    const List<FontFeature> figures = <FontFeature>[
      FontFeature.tabularFigures(),
    ];
    Widget line(String left, String right, TextStyle style) => Row(
      children: <Widget>[
        Expanded(
          child: Text(
            left,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            textScaler: TextScaler.noScaling,
            style: style,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          right,
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          style: style.copyWith(fontFeatures: figures),
        ),
      ],
    );
    final String? song = lap.songAndArtist;
    return Semantics(
      container: true,
      label:
          'Lap $number, ${formatStopwatchTime(lap.split)}, '
          'total ${formatStopwatchTime(lap.total)}, '
          '${song ?? 'no song'}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            line(
              'Lap $number',
              formatStopwatchTime(lap.split),
              theme.listTextStyle,
            ),
            line(
              song ?? StopwatchScreen.noSong,
              formatStopwatchTime(lap.total),
              theme.listDetailTextStyle,
            ),
          ],
        ),
      ),
    );
  }
}

/// The rows of Stopwatch → Logs and of each saved session.
abstract final class StopwatchLogs {
  /// What Logs says with no saved sessions.
  static const String emptyMessage = 'No logs';

  /// The source of Stopwatch → Logs: one row per saved session, newest
  /// first, with when it started and its total. Each opens the session.
  static ListSource logs(BuildContext context) {
    final List<StopwatchSession> sessions =
        RotorStopwatch.maybeOf(context)?.logs ?? const <StopwatchSession>[];
    final String locale = clockLocale(
      WidgetsBinding.instance.platformDispatcher.locale,
    );
    // The source is made as the screen starts, before it can depend on
    // inherited widgets, so the setting is read from the phone itself.
    final bool use24Hour =
        WidgetsBinding.instance.platformDispatcher.alwaysUse24HourFormat;
    return _FixedRows(
      ListRows(
        items: <ListItem>[
          for (final StopwatchSession session in sessions)
            ListItem(
              title: sessionTitle(session, locale, use24Hour: use24Hour),
              detail: formatStopwatchTime(session.total),
              opens: ListSpec(
                title: DateFormat.MMMd(locale).format(session.startedAt),
                items: sessionItems(session),
              ),
            ),
        ],
        emptyMessage: emptyMessage,
      ),
    );
  }

  /// A session's row title: its date and start time, such as
  /// "Dec 10 9:41 PM".
  static String sessionTitle(
    StopwatchSession session,
    String locale, {
    required bool use24Hour,
  }) =>
      '${DateFormat.MMMd(locale).format(session.startedAt)} '
      '${formatClockTime(session.startedAt, locale, use24Hour: use24Hour)}';

  /// The rows of one session: its total, then each lap with its song and
  /// split, and the total at that lap read with it.
  static List<ListItem> sessionItems(StopwatchSession session) => <ListItem>[
    ListItem(title: 'Total', detail: formatStopwatchTime(session.total)),
    for (int i = 0; i < session.laps.length; i++)
      ListItem(
        title:
            '${i + 1}. ${session.laps[i].songAndArtist ?? StopwatchScreen.noSong}',
        detail: formatStopwatchTime(session.laps[i].split),
        spokenDetail:
            '${formatStopwatchTime(session.laps[i].split)}, total '
            '${formatStopwatchTime(session.laps[i].total)}',
      ),
  ];
}

/// A source of rows that never change, with an empty message.
class _FixedRows implements ListSource {
  _FixedRows(this.value);

  @override
  final ListRows value;

  @override
  void request(int count) {}

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}

  @override
  void dispose() {}
}
