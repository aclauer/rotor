import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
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
/// time, and a turn back past the first row takes it away.
///
/// **A press goes by what was highlighted when it began**, so the highlight
/// never goes while a finger is on the wheel. If its song starts meanwhile,
/// the press does nothing, and neither does one that begins within
/// [pressRest] after the highlight went by itself: it was meant for that.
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
/// panel opens. With no rows, and if it can help, [ListScreen.retryHint] shows
/// too, and the center button tries again ([tryAgain]). If that fails as well,
/// the center button goes on to the next panel, so an error never keeps the
/// panel open. The list isn't read while another screen covers this one or the
/// app isn't in front.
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
  static const Duration highlightDelay = Duration(seconds: 3);

  /// How long after the highlight went a new press does nothing.
  static const Duration pressRest = Duration(milliseconds: 500);

  /// How long after a failure the list is read once more.
  static const Duration retryDelay = Duration(seconds: 20);

  @override
  State<UpNextPanel> createState() => UpNextPanelState();
}

/// The state of an [UpNextPanel]. Public so the screen can send it the wheel,
/// and tests can read what it shows.
class UpNextPanelState extends State<UpNextPanel> with RetryOffer<UpNextPanel> {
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

  // When the highlight last went by itself.
  DateTime? _wentAt;

  // The fingers on the wheel, and what the press under way is for.
  ValueListenable<bool>? _isTouched;
  ({int? id, bool isLate})? _press;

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

  // Whether the user has tried again since the list last loaded.
  bool _hasTriedAgain = false;

  bool _isCovered = false;
  bool _isAppHidden = false;

  List<ListItem> get _items => _source.value.items;

  int? get _selectedId => switch (_selected) {
    final int index when index < _items.length => _source.rowIds[index],
    _ => null,
  };

  bool get _hasJustGone =>
      _wentAt != null &&
      clock.now().difference(_wentAt!) < UpNextPanel.pressRest;

  /// What a press or a hold of the center button is for now: whether it's for
  /// this panel, and the index of its row, or null if that has gone.
  ({bool isMine, int? row}) get _target {
    final ({int? id, bool isLate}) press =
        _press ?? (id: _selectedId, isLate: _hasJustGone);
    final int? id = press.id;
    if (id == null) {
      return (isMine: press.isLate, row: null);
    }
    final int row = _source.rowIds.indexOf(id);
    return (isMine: true, row: row < 0 ? null : row);
  }

  void _touchChanged() {
    if (_isTouched!.value) {
      // The newest touch is the press; one before it may only be resting.
      _press = (id: _selectedId, isLate: _hasJustGone);
      _highlightTimer?.cancel();
      return;
    }
    if (_selected != null) {
      _restartHighlightTimer();
    }
    // The wheel acts on a lift in the same event, before or after this.
    scheduleMicrotask(() {
      if (!(_isTouched?.value ?? false)) {
        _press = null;
      }
    });
  }

  /// The highlight goes by itself, not because the user took it away.
  void _loseHighlight() {
    _selected = null;
    _wentAt = clock.now();
  }

  /// The highlighted row, or null while none is.
  @visibleForTesting
  ListItem? get highlighted => switch (_selected) {
    final int index when index < _items.length => _items[index],
    _ => null,
  };

  /// Whether there are rows for the wheel to move through.
  bool get hasRows => _items.isNotEmpty;

  bool get _offersRetry => !_hasTriedAgain && offersRetryOf(_source.value);

  /// Reads the list again after an error, and returns whether it was offered.
  bool tryAgain() {
    if (!_offersRetry) {
      return false;
    }
    retry(_source, 1);
    // One moments after the failure is ignored, and offered again.
    _hasTriedAgain = _source.value.isLoading;
    return true;
  }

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
    // The router is fixed for the screen's life.
    _isTouched ??= WheelRouter.maybeOf(context)?.isTouched
      ?..addListener(_touchChanged);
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
    _isTouched?.removeListener(_touchChanged);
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
        if (selected != null) {
          _loseHighlight();
        }
        _first = 0;
      } else if (selected != null) {
        // The highlight stays on its song, and goes when that starts.
        final int moved = selected < _ids.length
            ? _source.rowIds.indexOf(_ids[selected])
            : -1;
        if (moved < 0) {
          _loseHighlight();
        } else {
          _selected = moved;
        }
      }
      _order = _source.order;
      _ids = _source.rowIds;
      _keepInView();
    });
    _retryTimer?.cancel();
    if (_source.value.error == null) {
      _hasTriedAgain = _hasTriedAgain && _source.value.isLoading;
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
    if (MediaQuery.accessibleNavigationOf(context) &&
        direction < 0 &&
        (selected ?? 0) == 0) {
      // The only way for a screen reader to take the highlight away.
      if (selected != null) {
        setState(() {
          _selected = null;
          _keepInView();
        });
        widget.onChanged?.call();
      }
      return selected != null;
    }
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
    if (_jump != null ||
        (_isTouched?.value ?? false) ||
        MediaQuery.accessibleNavigationOf(context)) {
      return;
    }
    _highlightTimer = Timer(UpNextPanel.highlightDelay, () {
      setState(() {
        _loseHighlight();
        _keepInView();
      });
      widget.onChanged?.call();
    });
  }

  /// Opens the options of the highlighted song. Returns null when the hold
  /// isn't for a row, and otherwise whether it did.
  bool? hold(BuildContext context) {
    final (:bool isMine, :int? row) = _target;
    if (!isMine) {
      return null;
    }
    final void Function(BuildContext context)? onHold = row == null
        ? null
        : _items[row].onHold;
    onHold?.call(context);
    return onHold != null;
  }

  /// Plays the highlighted song, or while another one is still starting, goes
  /// to this one instead. Returns false when the press isn't for a row.
  bool select() {
    final (:bool isMine, row: int? selected) = _target;
    final Playback playback = widget.playback;
    if (!isMine || playback is! CountedPlayback) {
      return false;
    }
    if (selected == null) {
      return true;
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

    final String all =
        'Up Next, ${_items.length} '
        '${_items.length == 1 ? 'song' : 'songs'}';
    final int? selected = _selected;
    return selected == null
        ? WheelSemanticsValue(all, increased: spoken(0))
        : WheelSemanticsValue(
            spoken(selected) ?? '',
            increased: spoken(selected + 1),
            decreased: selected == 0 ? all : spoken(selected - 1),
          );
  }

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final ListRows rows = _source.value;
    final String? status = showsBriefLoading
        ? ListScreen.loadingMessage
        : rows.error != null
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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  status ?? '',
                  textAlign: TextAlign.center,
                  textScaler: TextScaler.noScaling,
                  style: theme.listDetailTextStyle,
                ),
                if (_offersRetry)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      ListScreen.retryHint,
                      key: ListScreen.retryHintKey,
                      textAlign: TextAlign.center,
                      textScaler: TextScaler.noScaling,
                      style: theme.listDetailTextStyle,
                    ),
                  ),
              ],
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
