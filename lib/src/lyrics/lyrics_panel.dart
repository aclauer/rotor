import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/lyrics/lrclib.dart';
import 'package:rotor/src/lyrics/lyrics.dart';
import 'package:rotor/src/lyrics/lyrics_library.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The lyrics of the song playing, in the panel under the progress bar on
/// Now Playing.
///
/// **Synced lyrics follow the song.** The line sung at [position] has the
/// selection highlight and stays in the middle, with the lines before and
/// after it around it, and the lines glide along as it changes. The wheel
/// doesn't move them: it scrubs, and they follow that too.
///
/// **Lyrics without times** have nothing to follow. [unsyncedLabel] says so,
/// and the wheel scrolls them ([LyricsPanelState.scrolls]), unless they fit
/// whole.
///
/// While there are no lyrics to show, a message says why. After a failure,
/// they're looked up once more by themselves, [retryDelay] later, and again
/// whenever the panel opens.
///
/// **A new song** loads its own lyrics. One that isn't kept on the phone is
/// looked up only once it has played for [settleDelay], so skipping through
/// songs doesn't look each of them up. Nor does anything while another
/// screen covers this one: that waits until it's back in front.
class LyricsPanel extends StatefulWidget {
  const LyricsPanel({
    required this.player,
    required this.position,
    required this.library,
    this.onChanged,
    super.key,
  });

  /// What Spotify plays.
  final PlayerState player;

  /// The position shown, kept up to date while the song plays.
  final ValueListenable<Duration> position;

  final LyricsLibrary library;

  /// Called when what the wheel does or reads here may have changed.
  final VoidCallback? onChanged;

  /// How long a new song plays before its lyrics are looked up.
  static const Duration settleDelay = Duration(milliseconds: 700);

  /// How long after a failure the lyrics are looked up once more.
  static const Duration retryDelay = Duration(seconds: 20);

  /// How long the lines take to glide to the next one.
  static const Duration scrollDuration = Duration(milliseconds: 300);

  static const String loadingMessage = 'Loading lyrics…';
  static const String noLyricsMessage = 'No lyrics found';
  static const String instrumentalMessage = 'Instrumental';
  static const String episodeMessage = "Podcasts don't have lyrics";

  /// Above lyrics without times.
  static const String unsyncedLabel = 'Not synced';

  /// Under the last line.
  static const String credit = 'Lyrics from LRCLIB';

  /// The key of the highlighted line, for tests.
  static const Key currentLineKey = Key('lyrics-current-line');

  @override
  State<LyricsPanel> createState() => LyricsPanelState();
}

/// The state of a [LyricsPanel]. Public so the screen can send it the wheel,
/// and tests can read what it shows.
class LyricsPanelState extends State<LyricsPanel>
    with SingleTickerProviderStateMixin {
  // What was found, or why not. Both null while loading.
  Lyrics? _lyrics;
  LyricsFailure? _failure;

  // Counts lookups, so the answer to an old one is ignored.
  int _lookup = 0;
  Timer? _timer;

  // Whether this screen is in front, and whether a lookup waits for that.
  bool _isInFront = true;
  bool _isWaiting = false;

  // The line being sung, or -1.
  int _current = -1;

  // The line without a time that a screen reader's last turn went to.
  int? _readLine;

  // How far down the lines are scrolled, and the scroll under way.
  final ValueNotifier<double> _offset = ValueNotifier<double>(0);
  double _from = 0;
  double _to = 0;
  late final AnimationController _scroll = AnimationController(
    vsync: this,
    duration: LyricsPanel.scrollDuration,
  )..addListener(_scrolled);

  _Rows? _rows;

  // The rows as last measured for [leastHeight].
  _Rows? _measured;

  /// The index of the line being sung, or -1.
  @visibleForTesting
  int get currentLine => _current;

  /// How far down the lines are scrolled.
  @visibleForTesting
  double get offset => _offset.value;

  /// Whether the wheel scrolls the lines: they have no times, and don't all
  /// fit.
  bool get scrolls => _lyrics is PlainLyrics && (_rows?.maxOffset ?? 0) > 0;

  /// Whether the lines shown move along with [player]'s song. Not while the
  /// panel still has the song before.
  bool follows(PlayerState player) =>
      _lyrics is SyncedLyrics && widget.player.trackUri == player.trackUri;

  /// How high the panel must be, [width] wide, to show any line of [player]'s
  /// song whole and clear of the fading edges while it's sung. 0 without
  /// lines that follow the song.
  double leastHeight(BuildContext context, PlayerState player, double width) {
    if (!follows(player) || _lines.isEmpty) {
      return 0;
    }
    final _Rows rows = _measured = _layOut(
      context,
      Size(width, _rows?.size.height ?? 0),
      _measured ?? _rows,
    );
    return rows.tallest + _Fade.height * 2;
  }

  _Rows _layOut(BuildContext context, Size size, _Rows? old) => _Rows.layOut(
    _lines,
    old: old,
    theme: RotorTheme.of(context),
    size: size,
    boldText: MediaQuery.boldTextOf(context),
    locale: Localizations.maybeLocaleOf(context),
    direction: Directionality.of(context),
    centers: _lyrics is SyncedLyrics,
  );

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
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A covered screen's tickers are off.
    _isInFront = TickerMode.valuesOf(context).enabled;
    if (_isInFront && _isWaiting) {
      _isWaiting = false;
      unawaited(_load());
    }
  }

  @override
  void didUpdateWidget(LyricsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.position != widget.position) {
      oldWidget.position.removeListener(_positionChanged);
      widget.position.addListener(_positionChanged);
    }
    if (oldWidget.player.trackUri != widget.player.trackUri ||
        oldWidget.library != widget.library) {
      unawaited(_load(settle: true));
      // The screen has just read the lines before, and hears of the change
      // once the frame is done, since it can't build again during it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.onChanged?.call();
        }
      });
    }
  }

  @override
  void dispose() {
    _lookup++;
    widget.position.removeListener(_positionChanged);
    _timer?.cancel();
    _scroll.dispose();
    _offset.dispose();
    super.dispose();
  }

  /// Starts showing the song playing. Called while building or before a
  /// rebuild, so only what comes after a wait calls [setState].
  Future<void> _load({bool settle = false}) async {
    final int lookup = ++_lookup;
    _timer?.cancel();
    _isWaiting = false;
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
      _found(kept);
      return;
    }
    _timer = Timer(
      LyricsPanel.settleDelay,
      () => unawaited(_find(lookup, player.trackUri, song)),
    );
  }

  Future<void> _find(
    int lookup,
    String uri,
    SongFacts song, {
    bool isRetry = false,
  }) async {
    if (!_isInFront) {
      _isWaiting = true;
      return;
    }
    Lyrics? found;
    LyricsFailure? failure;
    try {
      found = await widget.library.load(uri, song);
    } on LyricsFailure catch (error) {
      failure = error;
    } on Object {
      failure = LyricsFailure.failed;
    }
    if (lookup != _lookup) {
      return;
    }
    _found(found, failure: failure);
    if (failure != null && !isRetry) {
      _timer = Timer(
        LyricsPanel.retryDelay,
        () => unawaited(_find(lookup, uri, song, isRetry: true)),
      );
    }
  }

  void _found(Lyrics? lyrics, {LyricsFailure? failure}) {
    setState(() => _show(lyrics, failure: failure));
    widget.onChanged?.call();
  }

  void _show(Lyrics? lyrics, {LyricsFailure? failure}) {
    _lyrics = lyrics;
    _failure = failure;
    _rows = _measured = null;
    _readLine = null;
    _scroll.stop();
    _from = _to = _offset.value = 0;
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
      _scrollTo(_rows?.offsetOf(line));
    }
  }

  void _scrollTo(double? offset) {
    if (offset == null || offset == _to) {
      return;
    }
    _from = _offset.value;
    _to = offset;
    // iOS reports Reduce Motion on its own, apart from animations off.
    if (MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context)) {
      _jumpTo(offset);
    } else {
      unawaited(_scroll.forward(from: 0));
    }
  }

  void _jumpTo(double offset) {
    _scroll.stop();
    setState(() => _from = _to = _offset.value = offset);
  }

  void _scrolled() {
    final double done = Curves.easeInOut.transform(_scroll.value);
    // Moves the lines without a rebuild, which would lay out and paint the
    // whole screen.
    _offset.value = _from + (_to - _from) * done;
  }

  /// Scrolls the lines by a row's height, and returns whether they moved.
  /// Only for when [scrolls].
  bool step(int direction) {
    final _Rows? rows = _rows;
    if (rows == null) {
      return false;
    }
    final double to = (_to + direction * RotorTheme.of(context).listRowHeight)
        .clamp(0, rows.maxOffset);
    if (to == _to) {
      return false;
    }
    _readLine = null;
    _jumpTo(to);
    widget.onChanged?.call();
    return true;
  }

  /// Moves a screen reader to the next line with words, whatever its height.
  /// Only for when [scrolls].
  bool adjust(int direction) {
    final int? line = _neighbor(direction);
    if (line == null) {
      return false;
    }
    setState(() => _readLine = line);
    _scrollTo(_rows?.offsetOf(line));
    widget.onChanged?.call();
    return true;
  }

  /// What a screen reader reads as the wheel's value while [scrolls].
  WheelSemanticsValue get semanticsValue {
    String? wordsAt(int? line) => line == null ? null : _lines[line].text;
    return WheelSemanticsValue(
      wordsAt(_lineRead) ?? '',
      increased: wordsAt(_neighbor(1)),
      decreased: wordsAt(_neighbor(-1)),
    );
  }

  /// The line a screen reader's turn starts from: the last it read, the one
  /// in the middle after the wheel scrolled, or the first.
  int get _lineRead => _readLine ?? (_to > 0 ? _rows?.lineInView(_to) ?? 0 : 0);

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

  /// The message shown instead of lines, or null when there are lines.
  String? get _message => switch ((_lyrics, _failure)) {
    (_, final LyricsFailure failure) => failure.message,
    (null, _) => LyricsPanel.loadingMessage,
    (InstrumentalLyrics(), _) => LyricsPanel.instrumentalMessage,
    (NoLyrics(), _) =>
      widget.player.isEpisode
          ? LyricsPanel.episodeMessage
          : LyricsPanel.noLyricsMessage,
    (SyncedLyrics() || PlainLyrics(), _) => null,
  };

  @override
  Widget build(BuildContext context) {
    final String? message = _message;
    if (message != null) {
      return _Message(message);
    }
    final Widget lines = ClipRect(child: LayoutBuilder(builder: _buildLines));
    if (_lyrics is SyncedLyrics) {
      return lines;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(
            LyricsPanel.unsyncedLabel,
            textAlign: TextAlign.center,
            textScaler: TextScaler.noScaling,
            style: RotorTheme.of(context).progressTimeTextStyle,
          ),
        ),
        Expanded(child: lines),
      ],
    );
  }

  Widget _buildLines(BuildContext context, BoxConstraints constraints) {
    final RotorTheme theme = RotorTheme.of(context);
    final _Rows? old = _rows;
    final _Rows rows = _layOut(context, constraints.biggest, old ?? _measured);
    if (rows != old) {
      // New lines or a new size: go straight to the right place.
      _rows = rows;
      _scroll.stop();
      _from = _to = _offset.value = _lyrics is SyncedLyrics
          ? rows.offsetOf(_current)
          : _to.clamp(0, rows.maxOffset);
      final VoidCallback? onChanged = widget.onChanged;
      if (onChanged != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            onChanged();
          }
        });
      }
    }
    final List<LyricsLine> lines = rows.lines;
    // The rows in view anywhere on the way of a glide.
    final double top = math.min(_from, _to);
    final double bottom = math.max(_from, _to);
    final List<int> shown = <int>[
      for (int i = 0; i <= lines.length; i++)
        if (rows.isBetween(i, top, bottom)) i,
    ];
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Flow(
          delegate: _GlideDelegate(rows, shown, _offset),
          children: <Widget>[
            for (final int i in shown)
              if (i == lines.length)
                _LineRow(LyricsPanel.credit, theme.listDetailTextStyle)
              else if (lines[i].isBreak)
                const SizedBox.shrink()
              else if (i == _current)
                DecoratedBox(
                  key: LyricsPanel.currentLineKey,
                  decoration: BoxDecoration(gradient: theme.selectionGradient),
                  child: _LineRow(lines[i].text, theme.listSelectedTextStyle),
                )
              else
                _LineRow(lines[i].text, theme.listTextStyle),
          ],
        ),
        // An edge with nothing past it stays clear.
        if (bottom > 0) _Fade(isTop: true, color: theme.screenBackground),
        if (top < rows.maxOffset)
          _Fade(isTop: false, color: theme.screenBackground),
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
    required this.centers,
    required this.tops,
  });

  /// Lays [lines] out in [size], or returns [old] if nothing changed. Only a
  /// new width measures them again.
  factory _Rows.layOut(
    List<LyricsLine> lines, {
    required _Rows? old,
    required RotorTheme theme,
    required Size size,
    required bool boldText,
    required Locale? locale,
    required TextDirection direction,
    required bool centers,
  }) {
    if (old != null &&
        identical(old.lines, lines) &&
        old.theme == theme &&
        old.size.width == size.width &&
        old.boldText == boldText &&
        old.centers == centers) {
      return old.size == size
          ? old
          : _Rows._(
              lines: lines,
              theme: theme,
              size: size,
              boldText: boldText,
              centers: centers,
              tops: old.tops,
            );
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
      centers: centers,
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

  /// Whether any line can be in the middle, also the first and the last.
  final bool centers;

  /// The top of each row, and then the bottom of the last.
  final List<double> tops;

  double heightOf(int row) => tops[row + 1] - tops[row];

  /// The height of the tallest line.
  late final double tallest = <double>[
    for (int line = 0; line < lines.length; line++) heightOf(line),
  ].fold(0, math.max);

  /// How far the rows can scroll.
  double get maxOffset => math.max(0, tops.last - size.height);

  /// Whether [row] is in view at some offset from [first] to [last].
  bool isBetween(int row, double first, double last) =>
      tops[row + 1] > first && tops[row] < last + size.height;

  /// The offset that shows [line] in the middle, or from its top when it's
  /// taller than the screen. A line of -1 shows the first.
  double offsetOf(int line) {
    final int row = math.max(0, line);
    final double above = math.max(0, size.height - heightOf(row)) / 2;
    final double offset = tops[row] - above;
    return centers ? offset : offset.clamp(0, maxOffset);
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

/// Puts the rows [shown] of [rows] where they go when scrolled to [offset],
/// again on each change, without a rebuild or a layout.
class _GlideDelegate extends FlowDelegate {
  _GlideDelegate(this.rows, this.shown, this.offset) : super(repaint: offset);

  final _Rows rows;
  final List<int> shown;
  final ValueListenable<double> offset;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      BoxConstraints.tightFor(
        width: constraints.maxWidth,
        height: rows.heightOf(shown[i]),
      );

  @override
  void paintChildren(FlowPaintingContext context) {
    for (int i = 0; i < context.childCount; i++) {
      context.paintChild(
        i,
        transform: Matrix4.translationValues(
          0,
          rows.tops[shown[i]] - offset.value,
          0,
        ),
      );
    }
  }

  @override
  bool shouldRelayout(_GlideDelegate oldDelegate) =>
      rows != oldDelegate.rows || !listEquals(shown, oldDelegate.shown);

  @override
  bool shouldRepaint(_GlideDelegate oldDelegate) =>
      rows != oldDelegate.rows ||
      offset != oldDelegate.offset ||
      !listEquals(shown, oldDelegate.shown);
}

/// Lets the lines fade out at the edge of the panel instead of being cut.
class _Fade extends StatelessWidget {
  const _Fade({required this.isTop, required this.color});

  final bool isTop;
  final Color color;

  static const double height = 12;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      top: isTop ? 0 : null,
      bottom: isTop ? null : 0,
      height: height,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: isTop ? Alignment.topCenter : Alignment.bottomCenter,
              end: isTop ? Alignment.bottomCenter : Alignment.topCenter,
              colors: <Color>[color, color.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    );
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
