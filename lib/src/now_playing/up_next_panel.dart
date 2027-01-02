import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/now_playing/panel_rows.dart';
import 'package:rotor/src/now_playing/up_next.dart';
import 'package:rotor/src/now_playing/up_next_jump.dart';
import 'package:rotor/src/playback/counted_playback.dart';
import 'package:rotor/src/playback/playback.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/spotify/spotify_models.dart';
import 'package:rotor/src/spotify/spotify_queue.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// What plays next, in the panel under the progress bar on Now Playing:
/// rows like every song list, from an [UpNextSource].
///
/// The highlight, and which row a press is for, are as [PanelRows] says.
///
/// **The center button** plays the highlighted song ([UpNextPanelState.select]),
/// and what follows it still does: see [UpNextJump]. Its row says so until it
/// starts, and then it goes, with the rows before it. Any other command,
/// switching the panel, leaving Now Playing or Rotor ends that, and choosing
/// another row starts that one instead.
///
/// Only whole rows show. While there are none, a message says why; next to
/// rows, an error takes the place of the last one. After a failure, the list
/// is read once more by itself, [retryDelay] later, and again whenever the
/// panel opens. The center button doesn't try again, so an error never stands
/// between it and the next panel. The list isn't read while another screen
/// covers this one or the app isn't in front.
class UpNextPanel extends StatefulWidget {
  const UpNextPanel({
    required this.queue,
    required this.playback,
    this.added,
    this.recentlyAdded,
    required this.plan,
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

  /// See [UpNextJump.plan].
  final UpNextPlan Function(List<SpotifyTrack?> entries, int index) plan;

  /// Hears about each failed request.
  final void Function(Object error)? onError;

  /// Called when what the wheel does or reads here may have changed.
  final VoidCallback? onChanged;

  /// How long after the last turn the highlight stays.
  static const Duration highlightDelay = PanelRows.highlightDelay;

  /// How long after the highlight went a new press does nothing.
  static const Duration pressRest = PanelRows.pressRest;

  /// How long after a failure the list is read once more.
  static const Duration retryDelay = Duration(seconds: 20);

  @override
  State<UpNextPanel> createState() => UpNextPanelState();
}

/// The state of an [UpNextPanel]. Public so the screen can send it the wheel,
/// and tests can read what it shows.
class UpNextPanelState extends State<UpNextPanel> with PanelRows<UpNextPanel> {
  late final UpNextSource _source = UpNextSource(
    queue: widget.queue,
    playback: widget.playback,
    added: widget.added,
    recentlyAdded: widget.recentlyAdded?.call() ?? const <String>{},
    onError: widget.onError,
    onLost: () {
      if (widget.playback case final CountedPlayback playback) {
        playback.report(const SongsNotKept());
      }
    },
  );
  late final AppLifecycleListener _lifecycle;

  // The order the rows shown are in.
  int _order = 0;

  Timer? _retryTimer;
  bool _hasRetried = false;

  // Plays the chosen song, while that runs, and completes once the last one
  // has ended.
  UpNextJump? _jump;
  Future<void> _jumpEnd = Future<void>.value();

  bool _isCovered = false;
  bool _isAppHidden = false;

  @override
  List<ListItem> get items => _source.value.items;

  @override
  List<Object> get rowIds => _source.rowIds;

  /// Whether the rows are still on their way.
  bool get isLoading => items.isEmpty && _source.value.isLoading;

  @override
  String get summary =>
      'Up Next, ${items.length} ${items.length == 1 ? 'song' : 'songs'}';

  // The highlight stays while its song starts.
  @override
  bool get keepsHighlight => _jump != null;

  @override
  void highlightChanged() => widget.onChanged?.call();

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
    _retryTimer?.cancel();
    _source
      ..removeListener(_rowsChanged)
      ..dispose();
    super.dispose();
  }

  void _rowsChanged() {
    setState(() {
      // The highlight goes when its song starts.
      rowsChanged(another: _source.order != _order);
      _order = _source.order;
    });
    _retryTimer?.cancel();
    if (_source.value.error == null) {
      _hasRetried = _hasRetried && _source.value.isLoading;
    } else if (!_hasRetried) {
      _retryTimer = Timer(UpNextPanel.retryDelay, () {
        _hasRetried = true;
        _source.request(items.length + 1);
      });
    }
    widget.onChanged?.call();
  }

  /// Opens the options of the highlighted song. Returns null when the hold
  /// isn't for a row, and otherwise whether it did.
  bool? hold(BuildContext context) {
    final (:bool isMine, :int? row) = pressed;
    if (!isMine) {
      return null;
    }
    final void Function(BuildContext context)? onHold = row == null
        ? null
        : items[row].onHold;
    onHold?.call(context);
    return onHold != null;
  }

  /// Plays the highlighted song, or while another one is still starting, goes
  /// to this one instead. Returns false when the press isn't for a row.
  bool select() {
    final (:bool isMine, row: int? selected) = pressed;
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
        plan: widget.plan,
      );
      _jump = jump;
      _jumpEnd = _run(jump, after: _jumpEnd);
    }
    restartHighlightTimer();
    return true;
  }

  Future<void> _run(UpNextJump jump, {required Future<void> after}) async {
    // One at a time: a stopped one may still wait for its last command.
    await after;
    await jump.run();
    // Another may have taken over, whose song is starting now.
    if (_jump != null && !identical(_jump, jump)) {
      return;
    }
    _jump = null;
    _source.starting = null;
    if (mounted) {
      restartHighlightTimer();
    }
  }

  void _stopJump() {
    _jump?.stop();
    _jump = null;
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
    // An error takes the last row's place, whatever row that is.
    return buildRows(context, status: status);
  }
}
