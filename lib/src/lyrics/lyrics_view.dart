import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/lyrics/lyrics.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/screens/screen_page.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The lyrics of the song playing, shown by the Now Playing screen in place
/// of the cover and the progress bar.
///
/// **Synced lyrics follow the song.** The line sung at [position] has the
/// selection highlight, and the lines scroll by themselves to keep it in
/// the middle.
///
/// **The wheel scrolls** a row's height a step, with a tick, and none at
/// either end. The highlight stays on the line being sung, which may scroll
/// out of view. [returnDelay] after the last step, the lines go back to it.
/// With a screen reader on, they stay until the center button is pressed,
/// since reading a line aloud takes its time.
///
/// Lyrics without times only scroll by hand, with nothing highlighted.
/// While there are no lyrics to show, a message says why.
///
/// **The center button** tries again after a failure, goes back to the line
/// being sung after scrolling, and otherwise calls [onNextPage]. When the
/// second try fails too, it also calls that, so a failure never keeps the
/// user from the next page.
///
/// **A new song** loads its own lyrics. One that isn't kept on the phone is
/// looked up only once it has played for [settleDelay], so skipping through
/// songs doesn't look each of them up.
///
/// **A screen reader** hears [followingValue] as the wheel's value while
/// the lines follow the song, so it isn't told about every line. Turning
/// the wheel with it moves a line at a time and reads that line.
class LyricsView extends StatefulWidget {
  const LyricsView({
    required this.player,
    required this.position,
    required this.library,
    required this.onNextPage,
    this.onHold,
    this.onPrevious,
    this.onNext,
    this.previousLabel,
    this.nextLabel,
    super.key,
  });

  /// What Spotify plays.
  final PlayerState player;

  /// Where playback is, kept up to date while the song plays.
  final ValueListenable<Duration> position;

  final LyricsLibrary library;

  /// Goes on to the next page of Now Playing.
  final VoidCallback onNextPage;

  /// These do what they do on the normal Now Playing screen.
  final WheelHoldCallback? onHold;
  final bool Function()? onPrevious;
  final bool Function()? onNext;
  final String? previousLabel;
  final String? nextLabel;

  /// How long after the last wheel step the lines go back to the one being
  /// sung.
  static const Duration returnDelay = Duration(seconds: 4);

  /// How long a new song plays before its lyrics are looked up.
  static const Duration settleDelay = Duration(milliseconds: 700);

  /// How long the lines take to scroll to the one being sung.
  static const Duration scrollDuration = Duration(milliseconds: 300);

  static const String loadingMessage = 'Loading lyrics…';
  static const String noLyricsMessage = 'No lyrics found';
  static const String instrumentalMessage = 'Instrumental';
  static const String episodeMessage = "Podcasts don't have lyrics";
  static const String retryMessage = 'Press the center button to try again.';
  static const String goOnMessage = 'Press the center button to go on.';

  /// Under the last line.
  static const String credit = 'Lyrics from LRCLIB';

  /// What a screen reader hears as the wheel's value while the lines follow
  /// the song.
  static const String followingValue = 'Lyrics, following the song';

  /// The key of the highlighted line, for tests.
  static const Key currentLineKey = Key('lyrics-current-line');

  @override
  State<LyricsView> createState() => LyricsViewState();
}

/// The state of a [LyricsView]. Public so tests can read what it shows.
class LyricsViewState extends State<LyricsView>
    with SingleTickerProviderStateMixin {
  // What was found, or why not. Both null while loading.
  Lyrics? _lyrics;
  LyricsFailure? _failure;

  // Whether the user tried again after a failure.
  bool _retried = false;

  // Counts lookups, so the answer to an old one is ignored.
  int _lookup = 0;
  Timer? _settleTimer;

  // The line being sung, or -1.
  int _current = -1;

  // Whether the wheel moved the lines away from the one being sung.
  bool _reading = false;
  Timer? _returnTimer;

  // The line a screen reader's last turn went to.
  int? _readLine;

  // How far down the lines are scrolled, and the scroll under way.
  double _offset = 0;
  double _from = 0;
  double _to = 0;
  late final AnimationController _scroll = AnimationController(
    vsync: this,
    duration: LyricsView.scrollDuration,
  )..addListener(_scrolled);

  _Rows? _rows;

  /// The index of the line being sung, or -1.
  @visibleForTesting
  int get currentLine => _current;

  /// How far down the lines are scrolled.
  @visibleForTesting
  double get offset => _offset;

  /// Whether the wheel moved the lines away from the one being sung.
  @visibleForTesting
  bool get isReading => _reading;

  List<LyricsLine> get _lines => switch (_lyrics) {
    SyncedLyrics(:final List<LyricsLine> lines) ||
    PlainLyrics(:final List<LyricsLine> lines) => lines,
    _ => const <LyricsLine>[],
  };

  @override
  void initState() {
    super.initState();
    widget.position.addListener(_positionChanged);
    unawaited(_load());
  }

  @override
  void didUpdateWidget(LyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position != widget.position) {
      oldWidget.position.removeListener(_positionChanged);
      widget.position.addListener(_positionChanged);
    }
    if (oldWidget.player.trackUri != widget.player.trackUri ||
        oldWidget.library != widget.library) {
      _retried = false;
      unawaited(_load(settle: true));
    }
  }

  @override
  void dispose() {
    _lookup++;
    widget.position.removeListener(_positionChanged);
    _settleTimer?.cancel();
    _returnTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  /// Starts showing the song playing. Called while building or before a
  /// rebuild, so only what comes after a wait calls [setState].
  Future<void> _load({bool settle = false}) async {
    final int lookup = ++_lookup;
    _settleTimer?.cancel();
    _show(null);
    final PlayerState player = widget.player;
    final SongFacts? song = SongFacts.of(player);
    if (song == null) {
      _show(const NoLyrics());
      return;
    }
    if (!settle) {
      return _find(lookup, player.trackUri, song);
    }
    final Lyrics? kept = await widget.library.kept(player.trackUri);
    if (lookup != _lookup) {
      return;
    }
    if (kept != null) {
      setState(() => _show(kept));
      return;
    }
    _settleTimer = Timer(
      LyricsView.settleDelay,
      () => unawaited(_find(lookup, player.trackUri, song)),
    );
  }

  Future<void> _find(int lookup, String uri, SongFacts song) async {
    Lyrics? found;
    LyricsFailure? failure;
    try {
      found = await widget.library.load(uri, song);
    } on LyricsFailure catch (error) {
      failure = error;
    } on Object {
      failure = LyricsFailure.failed;
    }
    if (lookup == _lookup) {
      setState(() => _show(found, failure: failure));
    }
  }

  void _show(Lyrics? lyrics, {LyricsFailure? failure}) {
    _lyrics = lyrics;
    _failure = failure;
    _rows = null;
    _stopReading();
    _scroll.stop();
    _offset = _to = 0;
    _current = _lineNow();
  }

  int _lineNow() => switch (_lyrics) {
    final SyncedLyrics lyrics => lyrics.indexAt(widget.position.value),
    _ => -1,
  };

  void _positionChanged() {
    final int line = _lineNow();
    if (line != _current) {
      setState(() => _current = line);
      if (!_reading) {
        _scrollTo(_rows?.offsetOf(line));
      }
    }
  }

  void _scrollTo(double? offset) {
    if (offset == null || offset == _to) {
      return;
    }
    _from = _offset;
    _to = offset;
    if (MediaQuery.disableAnimationsOf(context)) {
      _jumpTo(offset);
    } else {
      unawaited(_scroll.forward(from: 0));
    }
  }

  void _jumpTo(double offset) {
    _scroll.stop();
    setState(() => _offset = _to = offset);
  }

  void _scrolled() {
    final double done = Curves.easeInOut.transform(_scroll.value);
    setState(() => _offset = _from + (_to - _from) * done);
  }

  void _stopReading() {
    _returnTimer?.cancel();
    _reading = false;
    _readLine = null;
  }

  void _return() {
    setState(_stopReading);
    _scrollTo(_rows?.offsetOf(_current));
  }

  void _startReading() {
    _reading = true;
    _returnTimer?.cancel();
    if (_lyrics is SyncedLyrics &&
        !MediaQuery.accessibleNavigationOf(context)) {
      _returnTimer = Timer(LyricsView.returnDelay, _return);
    }
  }

  bool _step(int direction) {
    final _Rows? rows = _rows;
    if (rows == null) {
      return false;
    }
    final double to = (_to + direction * RotorTheme.of(context).listRowHeight)
        .clamp(0, rows.maxOffset);
    if (to == _to) {
      if (_reading) {
        // Still turning, only at the end.
        _startReading();
      }
      return false;
    }
    _startReading();
    _readLine = null;
    _jumpTo(to);
    return true;
  }

  /// A screen reader's turn: to the next line with words, whatever its
  /// height.
  bool _adjust(int direction) {
    final int? line = _neighbor(direction);
    if (line == null) {
      return false;
    }
    _startReading();
    setState(() => _readLine = line);
    _scrollTo(_rows?.offsetOf(line));
    return true;
  }

  /// The line a screen reader's turn starts from: the last it read, the one
  /// in the middle after the wheel scrolled, the one being sung, or without
  /// times, the first, which is the value read before any turn.
  int get _lineRead {
    final _Rows? rows = _rows;
    return _readLine ??
        (_reading && rows != null
            ? rows.lineInView(_to)
            : _lyrics is SyncedLyrics
            ? _current
            : 0);
  }

  /// The next line with words in [direction], or null.
  int? _neighbor(int direction) {
    final List<LyricsLine> lines = _lines;
    for (
      int line = _lineRead + direction;
      line >= 0 && line < lines.length;
      line += direction
    ) {
      if (!lines[line].isBreak) {
        return line;
      }
    }
    return null;
  }

  void _select() {
    if (_failure != null && !_retried) {
      _retried = true;
      setState(() => unawaited(_load()));
    } else if (_reading && _lyrics is SyncedLyrics) {
      _return();
    } else {
      widget.onNextPage();
    }
  }

  /// The message shown instead of lines, or null when there are lines.
  String? get _message => switch ((_lyrics, _failure)) {
    (_, final LyricsFailure failure) =>
      '${failure.message}\n'
          '${_retried ? LyricsView.goOnMessage : LyricsView.retryMessage}',
    (null, _) => LyricsView.loadingMessage,
    (InstrumentalLyrics(), _) => LyricsView.instrumentalMessage,
    (NoLyrics(), _) =>
      widget.player.isEpisode
          ? LyricsView.episodeMessage
          : LyricsView.noLyricsMessage,
    (SyncedLyrics() || PlainLyrics(), _) => null,
  };

  WheelSemanticsValue _semanticsValue(String? message) {
    if (message != null) {
      return WheelSemanticsValue(message);
    }
    final List<LyricsLine> lines = _lines;
    String? wordsAt(int? line) => line == null ? null : lines[line].text;
    final int read = _lineRead;
    return WheelSemanticsValue(
      _lyrics is SyncedLyrics && !_reading
          ? LyricsView.followingValue
          : lines[math.max(0, read)].text,
      increased: wordsAt(_neighbor(1)),
      decreased: wordsAt(_neighbor(-1)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final String? message = _message;
    return WheelInput(
      onStep: _step,
      onAdjust: _adjust,
      onSelect: _select,
      onHold: widget.onHold,
      onPrevious: widget.onPrevious,
      onNext: widget.onNext,
      previousLabel: widget.previousLabel,
      nextLabel: widget.nextLabel,
      semanticsValue: _semanticsValue(message),
      child: ScreenPage(
        title: widget.player.trackName,
        child: message == null
            ? LayoutBuilder(builder: _buildLines)
            : _Message(message),
      ),
    );
  }

  Widget _buildLines(BuildContext context, BoxConstraints constraints) {
    final RotorTheme theme = RotorTheme.of(context);
    final _Rows? old = _rows;
    final _Rows rows = _Rows.layOut(
      _lines,
      old: old,
      theme: theme,
      size: constraints.biggest,
      boldText: MediaQuery.boldTextOf(context),
      locale: Localizations.maybeLocaleOf(context),
      direction: Directionality.of(context),
    );
    if (rows != old) {
      // New lines or a new size: go straight to the right place.
      _rows = rows;
      _scroll.stop();
      _offset = _to = _reading
          ? _to.clamp(0, rows.maxOffset)
          : rows.offsetOf(_current);
    }
    final List<LyricsLine> lines = rows.lines;
    return Stack(
      children: <Widget>[
        for (int i = 0; i <= lines.length; i++)
          if (rows.isVisible(i, _offset))
            Positioned(
              top: rows.tops[i] - _offset,
              left: 0,
              right: 0,
              height: rows.heightOf(i),
              child: i == lines.length
                  ? _LineRow(LyricsView.credit, theme.listDetailTextStyle)
                  : lines[i].isBreak
                  ? const SizedBox.shrink()
                  : i == _current
                  ? DecoratedBox(
                      key: LyricsView.currentLineKey,
                      decoration: BoxDecoration(
                        gradient: theme.selectionGradient,
                      ),
                      child: _LineRow(
                        lines[i].text,
                        theme.listSelectedTextStyle,
                      ),
                    )
                  : _LineRow(lines[i].text, theme.listTextStyle),
            ),
      ],
    );
  }
}

/// Where each line of the lyrics goes, with the credit as the last row.
///
/// A line's height fits it both highlighted and not, so nothing moves when
/// the highlight does.
class _Rows {
  _Rows._({
    required this.lines,
    required this.theme,
    required this.size,
    required this.boldText,
    required this.tops,
  });

  /// Lays [lines] out in [size], or returns [old] if nothing changed.
  factory _Rows.layOut(
    List<LyricsLine> lines, {
    required _Rows? old,
    required RotorTheme theme,
    required Size size,
    required bool boldText,
    required Locale? locale,
    required TextDirection direction,
  }) {
    if (old != null &&
        identical(old.lines, lines) &&
        old.theme == theme &&
        old.size == size &&
        old.boldText == boldText) {
      return old;
    }
    final TextPainter painter = TextPainter(
      textAlign: TextAlign.center,
      textDirection: direction,
      locale: locale,
    );
    double heightOf(String text, TextStyle style) {
      painter
        ..text = TextSpan(
          text: text,
          style: boldText ? style.copyWith(fontWeight: FontWeight.bold) : style,
        )
        ..layout(maxWidth: math.max(0, size.width - margin * 2));
      return painter.height;
    }

    final List<double> tops = <double>[0];
    for (final LyricsLine line in lines) {
      final double height = line.isBreak
          ? theme.listRowHeight / 2
          : math.max(
              theme.listRowHeight,
              math
                      .max(
                        heightOf(line.text, theme.listTextStyle),
                        heightOf(line.text, theme.listSelectedTextStyle),
                      )
                      .ceilToDouble() +
                  padding * 2,
            );
      tops.add(tops.last + height);
    }
    painter.dispose();
    tops.add(tops.last + theme.listRowHeight);
    return _Rows._(
      lines: lines,
      theme: theme,
      size: size,
      boldText: boldText,
      tops: tops,
    );
  }

  /// The gap between the screen's edges and the words.
  static const double margin = 10;

  /// The gap above and below the words of a line.
  static const double padding = 3;

  final List<LyricsLine> lines;
  final RotorTheme theme;
  final Size size;
  final bool boldText;

  /// The top of each row, and then the bottom of the last.
  final List<double> tops;

  double heightOf(int row) => tops[row + 1] - tops[row];

  /// How far the rows can scroll.
  double get maxOffset => math.max(0, tops.last - size.height);

  bool isVisible(int row, double offset) =>
      tops[row + 1] > offset && tops[row] < offset + size.height;

  /// The offset that shows [line] in the middle, or from its top when it's
  /// taller than the screen. A line of -1 shows the first.
  double offsetOf(int line) {
    final int row = math.max(0, line);
    final double above = math.max(0, size.height - heightOf(row)) / 2;
    return (tops[row] - above).clamp(0, maxOffset);
  }

  /// The line with words closest above the middle of the screen at
  /// [offset], or the first line.
  int lineInView(double offset) {
    final double middle = offset + size.height / 2;
    for (int line = lines.length - 1; line > 0; line--) {
      if (tops[line] <= middle && !lines[line].isBreak) {
        return line;
      }
    }
    return 0;
  }
}

class _LineRow extends StatelessWidget {
  const _LineRow(this.text, this.style);

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: _Rows.margin),
        child: Text(
          text,
          textAlign: TextAlign.center,
          // Laid out to fit the screen, like the list rows.
          textScaler: TextScaler.noScaling,
          style: style,
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Semantics(
          liveRegion: true,
          child: Text(
            message,
            textAlign: TextAlign.center,
            textScaler: TextScaler.noScaling,
            style: RotorTheme.of(context).listDetailTextStyle,
          ),
        ),
      ),
    );
  }
}
