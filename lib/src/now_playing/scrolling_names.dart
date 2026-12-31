import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/device/backlight.dart';

/// One of the lines of [ScrollingNames].
@immutable
class ScrollingName {
  const ScrollingName(
    this.text,
    this.style, {
    this.maxLines = 1,
    this.gapAbove = 0,
  });

  final String text;
  final TextStyle style;

  /// How many lines the name may wrap over before it counts as too long.
  final int maxLines;

  /// The space above the name.
  final double gapAbove;

  @override
  bool operator ==(Object other) =>
      other is ScrollingName &&
      other.text == text &&
      other.style == style &&
      other.maxLines == maxLines &&
      other.gapAbove == gapAbove;

  @override
  int get hashCode => Object.hash(text, style, maxLines, gapAbove);
}

/// Names under each other, where one that doesn't fit scrolls by, as on the
/// iPod.
///
/// A name that fits is plain text. One that doesn't is a single line ending
/// with an ellipsis. After [startDelay], it scrolls to the left at [speed],
/// once, until it's back where it started. Only one name moves at a time:
/// the next one that doesn't fit follows [betweenNames] later, and after the
/// last one, all rest for [rest] before the first starts again.
///
/// Nothing scrolls while another screen covers this one, the screen is
/// dimmed ([Backlight]) or the app is in the background; afterwards it starts
/// from the beginning. With Reduce Motion on, or animations off, nothing
/// ever does, and names keep their ellipsis. Between scrolls only a timer
/// waits, and when every name fits, not even that.
///
/// A screen reader always reads each name once and whole.
class ScrollingNames extends StatefulWidget {
  const ScrollingNames({
    required this.names,
    this.textAlign = TextAlign.start,
    super.key,
  });

  final List<ScrollingName> names;

  /// Where names that fit sit: [TextAlign.start] or [TextAlign.center].
  final TextAlign textAlign;

  static const Duration startDelay = Duration(seconds: 2);
  static const Duration betweenNames = Duration(milliseconds: 1500);
  static const Duration rest = Duration(seconds: 6);

  /// In points per second.
  static const double speed = 30;

  /// The space between the end of a scrolling name and its start coming
  /// round again.
  static const double loopGap = 32;

  /// How long a name [width] wide takes to scroll by.
  static Duration scrollTime(double width) => Duration(
    microseconds: ((width + loopGap) / speed * Duration.microsecondsPerSecond)
        .round(),
  );

  @override
  State<ScrollingNames> createState() => ScrollingNamesState();
}

/// The state of [ScrollingNames]. Public so tests can read what scrolls.
class ScrollingNamesState extends State<ScrollingNames>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _scroll = AnimationController(vsync: this)
    ..addStatusListener(_scrollChanged);
  Timer? _wait;
  Backlight? _backlight;

  // Whether names may move now.
  bool _runs = false;

  // The width of each name that doesn't fit, by its place in the names.
  Map<int, double> _tooLong = const <int, double>{};
  int? _scrolling;

  // What [_tooLong] was measured for.
  Object? _measured;

  /// The name that moves now, or null.
  @visibleForTesting
  String? get scrolling => switch (_scrolling) {
    final int index => widget.names[index].text,
    null => null,
  };

  /// Whether a timer waits for the next scroll.
  @visibleForTesting
  bool get isWaiting => _wait != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Backlight? backlight = Backlight.maybeOf(context);
    if (!identical(backlight, _backlight)) {
      _backlight?.removeListener(_update);
      _backlight = backlight?..addListener(_update);
    }
    // Also called when one of these changes.
    _setRuns(
      visible: TickerMode.valuesOf(context).enabled,
      still:
          MediaQuery.maybeReduceMotionOf(context) == true ||
          MediaQuery.maybeDisableAnimationsOf(context) == true,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _update();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _backlight?.removeListener(_update);
    _wait?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  bool _visible = false;
  bool _still = false;

  void _update() => setState(() => _setRuns(visible: _visible, still: _still));

  void _setRuns({required bool visible, required bool still}) {
    _visible = visible;
    _still = still;
    final AppLifecycleState? app = WidgetsBinding.instance.lifecycleState;
    final bool runs =
        visible &&
        !still &&
        (_backlight?.isLit ?? true) &&
        // Flutter reports no state before the first change.
        (app == null ||
            app == AppLifecycleState.resumed ||
            app == AppLifecycleState.inactive);
    if (runs != _runs) {
      _runs = runs;
      _restart();
    }
  }

  /// Puts every name back at its start, and waits to scroll if any may.
  void _restart() {
    _wait?.cancel();
    _wait = null;
    _scroll.stop();
    _scrolling = null;
    if (_runs && _tooLong.isNotEmpty) {
      _scrollAfter(ScrollingNames.startDelay, _tooLong.keys.first);
    }
  }

  void _scrollAfter(Duration wait, int index) {
    _wait = Timer(wait, () {
      _wait = null;
      setState(() => _scrolling = index);
      _scroll.duration = ScrollingNames.scrollTime(_tooLong[index]!);
      unawaited(_scroll.forward(from: 0));
    });
  }

  void _scrollChanged(AnimationStatus status) {
    final int? done = _scrolling;
    if (status != AnimationStatus.completed || done == null) {
      return;
    }
    setState(() => _scrolling = null);
    final int? next = _tooLong.keys
        .where((int index) => index > done)
        .firstOrNull;
    _scrollAfter(
      next == null ? ScrollingNames.rest : ScrollingNames.betweenNames,
      next ?? _tooLong.keys.first,
    );
  }

  /// Finds the names that don't fit in [width], and starts over when the
  /// names or the room for them changed.
  void _measure(double width) {
    final TextStyle base = DefaultTextStyle.of(context).style;
    final bool bold = MediaQuery.maybeBoldTextOf(context) ?? false;
    final Object measured = (
      _Names(widget.names),
      width,
      base,
      bold,
      Localizations.maybeLocaleOf(context),
    );
    if (measured == _measured) {
      return;
    }
    _measured = measured;
    final Map<int, double> tooLong = <int, double>{};
    for (final (int index, ScrollingName name) in widget.names.indexed) {
      final TextPainter painter = TextPainter(
        text: TextSpan(
          text: name.text,
          style: base
              .merge(name.style)
              .copyWith(fontWeight: bold ? FontWeight.bold : null),
        ),
        maxLines: name.maxLines,
        textDirection: Directionality.of(context),
        locale: Localizations.maybeLocaleOf(context),
      )..layout(maxWidth: width);
      if (painter.didExceedMaxLines) {
        painter
          ..maxLines = 1
          ..layout();
        tooLong[index] = painter.width.ceilToDouble();
      }
      painter.dispose();
    }
    _tooLong = tooLong;
    _restart();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (BuildContext context, BoxConstraints constraints) {
      _measure(constraints.maxWidth);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (final (int index, ScrollingName name) in widget.names.indexed)
            Padding(
              padding: EdgeInsets.only(top: name.gapAbove),
              child: _line(index, name),
            ),
        ],
      );
    },
  );

  Widget _line(int index, ScrollingName name) {
    final double? width = _tooLong[index];
    if (index == _scrolling && width != null) {
      return _moving(name, width);
    }
    return Text(
      name.text,
      // Where it can scroll, a long name is one line, so the lines below it
      // stay where they are when it starts.
      maxLines: width == null || _still ? name.maxLines : 1,
      overflow: TextOverflow.ellipsis,
      textAlign: width == null ? widget.textAlign : TextAlign.start,
      // Laid out to fit the screen, like the list rows.
      textScaler: TextScaler.noScaling,
      style: name.style,
    );
  }

  Widget _moving(ScrollingName name, double width) {
    Widget text() => Text(
      name.text,
      maxLines: 1,
      softWrap: false,
      textScaler: TextScaler.noScaling,
      style: name.style,
    );
    return Semantics(
      label: name.text,
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: ClipRect(
            child: Stack(
              children: <Widget>[
                // Gives the line its height.
                Visibility.maintain(visible: false, child: text()),
                Positioned.fill(
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    maxWidth: double.infinity,
                    child: AnimatedBuilder(
                      animation: _scroll,
                      builder: (BuildContext context, Widget? names) =>
                          Transform.translate(
                            offset: Offset(
                              -_scroll.value * (width + ScrollingNames.loopGap),
                              0,
                            ),
                            child: names,
                          ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          SizedBox(width: width, child: text()),
                          const SizedBox(width: ScrollingNames.loopGap),
                          text(),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Names compared one by one.
@immutable
class _Names {
  const _Names(this.names);

  final List<ScrollingName> names;

  @override
  bool operator ==(Object other) =>
      other is _Names && listEquals(other.names, names);

  @override
  int get hashCode => Object.hashAll(names);
}
