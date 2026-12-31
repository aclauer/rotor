import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/up_next.dart';
import 'package:rotor/src/now_playing/up_next_jump.dart';
import 'package:rotor/src/playback/counted_playback.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_queue.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// What plays next, in the panel under the progress bar on Now Playing:
/// rows like every song list, from an [UpNextSource].
///
/// **No row is highlighted** until the wheel turns, so the center button can
/// go on to the next panel. Turning the wheel highlights the first row and
/// then moves the highlight, with a tick, and none at either end. It goes
/// [highlightDelay] after the last turn, and the list goes back to its top.
/// With a screen reader on, it stays, since reading a row aloud takes its
/// time.
///
/// **The center button** plays the highlighted song ([UpNextPanelState.select]),
/// and what follows it still does: see [UpNextJump]. Its row says so until it
/// starts, and the rows before it go as they're passed. Any other command,
/// switching the panel, leaving Now Playing or Rotor stops it on the way, and
/// choosing another row goes there instead.
///
/// Only whole rows show. While there are none, a message says why; next to
/// rows, an error takes the place of the last one. After a failure, the list
/// is read once more by itself, [retryDelay] later, and again whenever the
/// panel opens. It isn't read while another screen covers this one or the app
/// isn't in front.
class UpNextPanel extends StatefulWidget {
  const UpNextPanel({
    required this.queue,
    required this.playback,
    this.added,
    this.recentlyAdded,
    this.inContext,
    this.onError,
    this.onChanged,
    super.key,
  });

  final SpotifyQueue queue;
  final Playback playback;

  /// The URI of each song added to the queue through Rotor, as it's added.
  final Stream<String>? added;

  /// Answers the URIs of those added just before the panel opened.
  final Set<String> Function()? recentlyAdded;

  /// See [UpNextJump.inContext]. Null never knows a list.
  final Future<PlayRequest?> Function(List<SpotifyTrack?> path)? inContext;

  /// Hears about each failed request.
  final void Function(Object error)? onError;

  /// Called when what the wheel does or reads here may have changed.
  final VoidCallback? onChanged;

  /// How long after the last turn the highlight stays.
  static const Duration highlightDelay = Duration(seconds: 5);

  /// How long after a failure the list is read once more.
  static const Duration retryDelay = Duration(seconds: 20);

  @override
  State<UpNextPanel> createState() => UpNextPanelState();
}

/// The state of an [UpNextPanel]. Public so the screen can send it the wheel,
/// and tests can read what it shows.
class UpNextPanelState extends State<UpNextPanel> {
  late final UpNextSource _source = UpNextSource(
    queue: widget.queue,
    playback: widget.playback,
    added: widget.added,
    recentlyAdded: widget.recentlyAdded?.call() ?? const <String>{},
    onError: widget.onError,
  );
  late final AppLifecycleListener _lifecycle;

  // The highlighted row, or null.
  int? _selected;
  Timer? _highlightTimer;

  // The first row in view, and how many fit, from the last layout.
  int _first = 0;
  int _fits = 1;

  // The IDs of the rows shown, and the order they are in.
  List<int> _ids = const <int>[];
  int _order = 0;

  Timer? _retryTimer;
  bool _hasRetried = false;

  // Plays the chosen song, while that runs, and completes once the last one
  // has ended.
  UpNextJump? _jump;
  Future<void> _jumpEnd = Future<void>.value();

  bool _isCovered = false;
  bool _isAppHidden = false;

  List<ListItem> get _items => _source.value.items;

  /// The highlighted row, or null while none is.
  ListItem? get highlighted => switch (_selected) {
    final int index when index < _items.length => _items[index],
    _ => null,
  };

  /// Whether there are rows for the wheel to move through.
  bool get hasRows => _items.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _source
      ..addListener(_rowsChanged)
      ..request(1);
    _lifecycle = AppLifecycleListener(
      onHide: () => _setInFront(isAppHidden: true),
      onShow: () => _setInFront(isAppHidden: false),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A covered screen's tickers are off.
    _setInFront(isCovered: !TickerMode.valuesOf(context).enabled);
  }

  void _setInFront({bool? isCovered, bool? isAppHidden}) {
    _isCovered = isCovered ?? _isCovered;
    _isAppHidden = isAppHidden ?? _isAppHidden;
    _source.isInFront = !_isCovered && !_isAppHidden;
    if (!_source.isInFront) {
      _stopJump();
    }
  }

  @override
  void dispose() {
    _stopJump();
    _lifecycle.dispose();
    _highlightTimer?.cancel();
    _retryTimer?.cancel();
    _source
      ..removeListener(_rowsChanged)
      ..dispose();
    super.dispose();
  }

  void _rowsChanged() {
    setState(() {
      final int? selected = _selected;
      if (_source.order != _order) {
        // Another list.
        _selected = null;
        _first = 0;
      } else if (selected != null) {
        // The highlight stays on its song, and goes when that starts.
        final int moved = selected < _ids.length
            ? _source.rowIds.indexOf(_ids[selected])
            : -1;
        _selected = moved < 0 ? null : moved;
      }
      _order = _source.order;
      _ids = _source.rowIds;
      _keepInView();
    });
    _retryTimer?.cancel();
    if (_source.value.error == null) {
      _hasRetried = _hasRetried && _source.value.isLoading;
    } else if (!_hasRetried) {
      _retryTimer = Timer(UpNextPanel.retryDelay, () {
        _hasRetried = true;
        _source.request(_items.length + 1);
      });
    }
    widget.onChanged?.call();
  }

  /// Scrolls just far enough that the highlighted row is in view, or without
  /// one, to the top.
  void _keepInView() {
    final int selected = _selected ?? 0;
    _first = selected < _first
        ? selected
        : math.max(_first, selected - _fits + 1);
    _first = _selected == null
        ? 0
        : _first.clamp(0, math.max(0, _items.length - _fits));
  }

  /// Highlights the first row, or the next in [direction], and returns
  /// whether the highlight moved. Only while [hasRows].
  bool step(int direction) {
    final int? selected = _selected;
    final int next = selected == null ? 0 : selected + direction;
    _restartHighlightTimer();
    if (next == selected || next < 0 || next >= _items.length) {
      return false;
    }
    setState(() {
      _selected = next;
      _keepInView();
    });
    widget.onChanged?.call();
    return true;
  }

  /// Lets the highlight go after a rest, but not while its song starts.
  void _restartHighlightTimer() {
    _highlightTimer?.cancel();
    if (_jump != null || MediaQuery.accessibleNavigationOf(context)) {
      return;
    }
    _highlightTimer = Timer(UpNextPanel.highlightDelay, () {
      setState(() {
        _selected = null;
        _keepInView();
      });
      widget.onChanged?.call();
    });
  }

  /// Plays the highlighted song, or while another one is still starting, goes
  /// to this one instead. Returns false when no row is highlighted.
  bool select() {
    final int? selected = _selected;
    final Playback playback = widget.playback;
    if (selected == null ||
        selected >= _items.length ||
        playback is! CountedPlayback) {
      return false;
    }
    _source.starting = _source.rowIds[selected];
    // One that was stopped can't be sent elsewhere: another takes over.
    if (!(_jump?.isWanted ?? false)) {
      _stopJump();
      final UpNextJump jump = UpNextJump(
        playback: playback,
        source: _source,
        mayGoOn: () => mounted && _source.isInFront,
        inContext: widget.inContext ?? (_) async => null,
        pausesFirst:
            RotorSettings.maybeRead(context)?[BoolSetting.pausesToSkip] ??
            false,
      );
      _jump = jump;
      _jumpEnd = _run(jump, after: _jumpEnd);
    }
    _restartHighlightTimer();
    return true;
  }

  Future<void> _run(UpNextJump jump, {required Future<void> after}) async {
    // One at a time: a stopped one may still wait for its last skip.
    await after;
    await jump.run();
    // Another may have taken over, whose song is starting now.
    if (_jump != null && !identical(_jump, jump)) {
      return;
    }
    _jump = null;
    _source.starting = null;
    if (mounted) {
      _restartHighlightTimer();
    }
  }

  void _stopJump() {
    _jump?.stop();
    _jump = null;
  }

  /// What a screen reader reads as the wheel's value while [hasRows].
  WheelSemanticsValue get semanticsValue {
    String? spoken(int index) {
      if (index < 0 || index >= _items.length) {
        return null;
      }
      final ListItem item = _items[index];
      final String title = ListRow.spokenTitle(item);
      return item.detail == null ? title : '$title, ${item.detail}';
    }

    final int? selected = _selected;
    return selected == null
        ? WheelSemanticsValue(
            'Up Next, ${_items.length} '
            '${_items.length == 1 ? 'song' : 'songs'}',
            increased: spoken(0),
            decreased: spoken(0),
          )
        : WheelSemanticsValue(
            spoken(selected) ?? '',
            increased: spoken(selected + 1),
            decreased: spoken(selected - 1),
          );
  }

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final ListRows rows = _source.value;
    final String? status = rows.error != null
        ? rows.errorMessage ?? ListRows.defaultErrorMessage
        : rows.isLoading
        ? ListScreen.loadingMessage
        : rows.items.isEmpty
        ? rows.emptyMessage
        : null;
    if (rows.items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Semantics(
            liveRegion: true,
            child: Text(
              status ?? '',
              textAlign: TextAlign.center,
              textScaler: TextScaler.noScaling,
              style: theme.listDetailTextStyle,
            ),
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // An error takes the last row's place, whatever row that is.
        final int fits = math.max(
          1,
          ListScreen.rowsThatFit(constraints.maxHeight, theme.listRowHeight) -
              (status == null ? 0 : 1),
        );
        if (fits != _fits) {
          _fits = fits;
          _keepInView();
        }
        final int end = math.min(_first + fits, rows.items.length);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (int i = _first; i < end; i++)
              SizedBox(
                height: theme.listRowHeight,
                child: ListRow(item: rows.items[i], selected: i == _selected),
              ),
            if (status != null)
              SizedBox(
                height: theme.listRowHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: ListRow.padding,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: TextScaler.noScaling,
                      style: theme.listDetailTextStyle,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
