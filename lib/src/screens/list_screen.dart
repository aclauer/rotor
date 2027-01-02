import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:rotor/src/art/list_art_panel.dart';
import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/click_wheel/wheel_acceleration.dart';
import 'package:rotor/src/device/device_layout.dart';
import 'package:rotor/src/feedback/wheel_feedback.dart';
import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/screens/hold_hint.dart';
import 'package:rotor/src/screens/screen_page.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/settings/hold_hint_place.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_retry.dart';
import 'package:rotor/src/theme/rotor_theme.dart';
import 'package:rotor/src/theme/text_direction.dart';

/// A list screen: the title bar, then one row per item, with the
/// highlighted row filled with the theme's selection gradient.
///
/// The wheel moves the highlight one row per step, clockwise down. A step
/// past the first or last row does nothing and returns false, so it doesn't
/// tick. The list jumps by whole rows to keep the highlight in view, and
/// shows only whole rows, however tall the screen is. The center button
/// opens the highlighted item's [ListItem.opens], or, on a row that
/// [ListItem.toggles] a setting, turns the setting the other way and plays
/// one tick. On a row that [ListItem.chooses] a setting's value, it makes
/// that value current and plays one tick. Holding the center button runs the
/// highlighted row's [ListItem.onHold], if it has one.
///
/// On a list longer than [WheelAccelerationConfig.minListScreens] screenfuls,
/// a fast spin moves several rows per step (see [WheelAcceleration]), still
/// with one tick per step. A step that would pass the first or last row
/// stops on it. On a list in alphabetical order ([ListRows.letters]), the
/// highlighted row's letter shows large in the middle of the screen while
/// the spin moves several rows per step, and fades out shortly after it
/// slows or stops ([LetterOverlay]).
///
/// The rows come from the spec's [ListSource], which the screen makes when
/// it opens and disposes when it closes. As the highlight moves, the screen
/// asks the source for the rows up to a screenful past it, so a source can
/// load pages as they're needed.
///
/// While rows load, a "Loading…" line follows the last row, or stands
/// alone in the first row's place until the first rows arrive. A turn
/// past the last loaded row asks the source for more and doesn't tick,
/// since the highlight didn't move; once the rows arrive, the next turn
/// moves on. If loading fails, the rows that loaded stay, followed by the
/// error message, and a turn past the last row tries again, once per error.
/// With no rows at all, the message is centered on the screen, as is the
/// list's [ListRows.emptyMessage] when it has no rows to show. If trying
/// again can help ([ListRows.canRetry]), [retryHint] shows below the
/// message, and the center button tries again, as often as it's pressed.
///
/// A route always shows the same spec. If the screen is given a new one,
/// such as on a hot reload, it starts over with a new source.
class ListScreen extends StatefulWidget {
  const ListScreen({
    required this.spec,
    this.artPanel,
    this.acceleration = const WheelAccelerationConfig(),
    super.key,
  });

  /// What the list shows.
  final ListSpec spec;

  /// Shown on the right of the rows when [DeviceLayout.showsArtPanel] is
  /// on, instead of the usual [ListArtPanel] for the highlighted row. With
  /// the setting off, the rows fill the width.
  final Widget? artPanel;

  /// How fast spins speed up the highlight on long lists.
  final WheelAccelerationConfig acceleration;

  /// The share of the screen's width the art panel takes.
  static const double artPanelFraction = 106 / 256;

  /// The key of the row list, for tests.
  static const Key rowsKey = Key('list-rows');

  /// Shown after the last row while more rows load, and on its own while
  /// the first rows load.
  static const String loadingMessage = 'Loading…';

  /// The key of the line after the last row that says more are loading or
  /// that loading failed, for tests.
  static const Key statusKey = Key('list-status');

  /// The key of the text below the rows ([ListRows.note]), for tests.
  static const Key noteKey = Key('list-note');

  /// Shown below the error of a list with no rows, when the center button
  /// tries again.
  static const String retryHint = 'Press the center button to try again.';

  /// The key of [retryHint], for tests.
  static const Key retryHintKey = Key('list-retry-hint');

  /// What a screen reader reads as the wheel's value while
  /// [RetryOffer.offersRetryOf]: the error, and how to try again.
  static WheelSemanticsValue retrySemantics(ListRows rows) {
    final String message = rows.errorMessage ?? ListRows.defaultErrorMessage;
    // A sentence end makes the screen reader pause before the hint.
    final String end = message.endsWith('.') ? '' : '.';
    return WheelSemanticsValue('$message$end $retryHint');
  }

  /// The key of the art panel's box, for tests.
  static const Key artPanelKey = Key('list-art-panel');

  /// How many whole rows of [rowHeight] fit in [height], keeping
  /// [bottomInset] clear below the last one. A list that reaches the
  /// bottom of the screen passes the screen's corner radius, so the rounded
  /// corners never cut into a highlighted last row. When the space left
  /// below the rows is already that large, the same rows fit as without it.
  static int rowsThatFit(
    double height,
    double rowHeight, {
    double bottomInset = 0,
  }) => math.max(0, ((height - bottomInset) / rowHeight).floor());

  /// How long the letter stays after the last step that moved several
  /// rows, before it fades out.
  static const Duration letterHold = Duration(milliseconds: 600);

  /// How long the letter takes to fade out.
  static const Duration letterFade = Duration(milliseconds: 250);

  /// How many rows the screen assumes fit until its first layout.
  @visibleForTesting
  static const int guessedVisibleRows = 20;

  @override
  State<ListScreen> createState() => ListScreenState();
}

/// When a list with no rows offers to try again after an error, and what a
/// press shows.
///
/// While Spotify asks Rotor to wait, it offers it only once the wait is over.
/// A retry that the source ignores, as it failed moments ago, shows
/// "Loading…" for [briefly], so the press doesn't seem lost.
mixin RetryOffer<T extends StatefulWidget> on State<T> {
  /// How long "Loading…" shows.
  static const Duration briefly = Duration(milliseconds: 400);

  Timer? _brief;

  // The error whose wait runs or is over.
  Object? _waitingFor;
  Timer? _wait;

  /// Whether the center button tries [rows] again: they failed with no row
  /// to select, and trying again can help now.
  bool offersRetryOf(ListRows rows) {
    if (showsBriefLoading) {
      return false;
    }
    final Object? error = rows.error;
    if (!identical(error, _waitingFor)) {
      _wait?.cancel();
      _wait = null;
      _waitingFor = null;
    }
    if (error == null || rows.items.isNotEmpty) {
      return false;
    }
    if (!asksToWait(error)) {
      return rows.canRetry;
    }
    if (_waitingFor == null) {
      _waitingFor = error;
      _wait = Timer(
        CachedList.waitAfter(error),
        () => setState(() => _wait = null),
      );
    }
    return _wait == null;
  }

  /// Whether to show the list as loading.
  bool get showsBriefLoading => _brief != null;

  /// Asks [source] for [count] rows after its error, unless the last press
  /// is still being answered.
  void retry(ListSource source, int count) {
    if (showsBriefLoading) {
      return;
    }
    source.request(count);
    if (source.value.error != null) {
      setState(() {
        _brief = Timer(briefly, () => setState(() => _brief = null));
      });
    }
  }

  @override
  void dispose() {
    _brief?.cancel();
    _wait?.cancel();
    super.dispose();
  }
}

/// The state of a [ListScreen]. Public so tests can read the highlight.
class ListScreenState extends State<ListScreen> with RetryOffer<ListScreen> {
  late ListSource _source = widget.spec.createSource(context);
  final ScrollController _scroll = ScrollController();
  int _selected = 0;
  late WheelAcceleration _acceleration = WheelAcceleration(
    config: widget.acceleration,
  );

  // Rows that fit on the screen, from the last layout. Until then, a guess.
  int _visibleRows = ListScreen.guessedVisibleRows;

  // The row height of the last layout, or null before the first.
  double? _rowHeight;

  /// The index of the highlighted row.
  int get selectedIndex => _selected;

  // The failed rows a turn past the end last retried, so each error is
  // retried at most once.
  ListRows? _retried;

  // The order of the rows shown, from [ListRows.order].
  int _order = 0;

  // The letter of the highlighted row while a fast spin moves through an
  // alphabetical list, and whether it shows. It keeps following the
  // highlight while it fades.
  String? _letter;
  bool _showsLetter = false;
  Timer? _letterTimer;

  /// The letter showing in the middle of the screen, or null.
  @visibleForTesting
  String? get shownLetter => _showsLetter ? _letter : null;

  List<ListItem> get _items => _source.value.items;

  // Whether a "Loading…" or error line follows the last row.
  bool get _showsStatusRow {
    final ListRows rows = _source.value;
    return rows.items.isNotEmpty && (rows.error != null || rows.isLoading);
  }

  @override
  void initState() {
    super.initState();
    _order = _source.value.order;
    _source.addListener(_rowsChanged);
    _requestRows();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _placeHighlight();
  }

  // Whether the highlight was placed for the first rows.
  bool _placed = false;

  /// Once the first rows are in, moves the highlight to the current choice
  /// of a choice list, so pressing the center button right away keeps it.
  /// Other lists start on [ListRows.start].
  void _placeHighlight() {
    if (_placed || _items.isEmpty) {
      return;
    }
    _placed = true;
    final RotorSettings? settings = RotorSettings.maybeRead(context);
    final int choice = _items.indexWhere(
      (ListItem item) => item.isCurrentChoice(settings),
    );
    final int index = choice < 0 ? _source.value.start : choice;
    if (index == 0) {
      return;
    }
    _selected = index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _reveal();
        _requestRows();
      }
    });
  }

  @override
  void didUpdateWidget(ListScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // New tuning, such as after a hot reload, takes effect at once.
    if (oldWidget.acceleration != widget.acceleration) {
      _acceleration = WheelAcceleration(config: widget.acceleration);
    }
    // A route keeps its spec, but a hot reload can pass a new one: start
    // over with a new source.
    if (!identical(oldWidget.spec, widget.spec)) {
      _source
        ..removeListener(_rowsChanged)
        ..dispose();
      _source = widget.spec.createSource(context)..addListener(_rowsChanged);
      _order = _source.value.order;
      _selected = 0;
      _placed = false;
      _retried = null;
      if (_scroll.hasClients) {
        _scroll.jumpTo(0);
      }
      _placeHighlight();
      _requestRows();
    }
  }

  @override
  void dispose() {
    _letterTimer?.cancel();
    _source
      ..removeListener(_rowsChanged)
      ..dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _rowsChanged() {
    final int order = _source.value.order;
    if (order != _order) {
      // The rows were put in a new order: start over, so the highlight
      // doesn't land on a different item.
      _order = order;
      _selected = _source.value.start;
      _retried = null;
      _acceleration.reset();
      _hideLetter();
      if (_scroll.hasClients) {
        _scroll.jumpTo(0);
      }
    }
    _placeHighlight();
    setState(() {
      _selected = math.max(0, math.min(_selected, _items.length - 1));
      // Rows that lost their letters have no letter to show.
      if (_source.value.letters == null) {
        _hideLetter();
      }
    });
    _requestRows();
    // A status line may have appeared below the highlighted last row: bring
    // it into view once it's laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _reveal();
      }
    });
  }

  /// Asks for a screenful past the highlight, and while the wheel turns
  /// fast, enough for a spin at the fastest level to keep going while the
  /// next rows load. Never after an error: only a turn past the last row or
  /// the center button retries, so a failing source isn't asked again and
  /// again with no input.
  void _requestRows() {
    if (_source.value.error == null) {
      // Based on the speed rather than the rows per step, so a list that is
      // still too short to accelerate loads ahead before it qualifies.
      final WheelAccelerationConfig config = widget.acceleration;
      final int spin = _acceleration.isFast
          ? config.levels.last.rowsPerStep * config.lookaheadSteps
          : 0;
      _source.request(_selected + _visibleRows + spin + 1);
    }
  }

  // Whether the list is long enough to accelerate.
  bool get _isLong {
    final WheelAccelerationConfig config = widget.acceleration;
    return _items.length > config.minRows &&
        _items.length > _visibleRows * config.minListScreens;
  }

  bool _step(int direction) {
    // Every step counts towards the wheel's speed, but only a long list
    // moves more than one row.
    final int rows = _acceleration.step(direction, enabled: _isLong);
    final bool moved = _move(direction, rows);
    _followLetter(fast: rows > 1);
    return moved;
  }

  /// Shows the highlighted row's letter while a step moves several rows
  /// through an alphabetical list, and keeps it on the highlighted row
  /// until it has faded.
  void _followLetter({required bool fast}) {
    final List<String>? letters = _source.value.letters;
    if (letters == null || _selected >= letters.length) {
      if (_showsLetter) {
        setState(_hideLetter);
      }
      return;
    }
    if (!fast && !_showsLetter) {
      return;
    }
    setState(() {
      _letter = letters[_selected];
      if (fast) {
        _showsLetter = true;
      }
    });
    if (fast) {
      _letterTimer?.cancel();
      _letterTimer = Timer(ListScreen.letterHold, () {
        _letterTimer = null;
        if (mounted) {
          setState(() => _showsLetter = false);
        }
      });
    }
  }

  void _hideLetter() {
    _letterTimer?.cancel();
    _letterTimer = null;
    _showsLetter = false;
  }

  // A screen reader's adjustment moves exactly one row, so the value it
  // announced next is right, and it never counts towards the wheel's speed.
  bool _adjust(int direction) {
    _acceleration.reset();
    setState(_hideLetter);
    return _move(direction, 1);
  }

  bool _move(int direction, int rows) {
    final int next = _selected + direction;
    if (next < 0) {
      return false;
    }
    if (next >= _items.length) {
      // Past the last loaded row: ask for more (or retry after an error).
      // The highlight didn't move, so no tick.
      // An error is retried once; a new error allows one more retry.
      final ListRows rows = _source.value;
      if (rows.isLoading ||
          (rows.error != null && !identical(rows, _retried))) {
        if (rows.error != null) {
          _retried = rows;
        }
        _source.request(_items.length + _visibleRows);
      }
      return false;
    }
    final int target = _selected + direction * rows;
    setState(() => _selected = target.clamp(0, _items.length - 1));
    _reveal();
    _requestRows();
    return true;
  }

  void _open() {
    if (offersRetryOf(_source.value)) {
      retry(_source, _visibleRows);
      return;
    }
    if (_selected >= _items.length) {
      return;
    }
    final ListItem item = _items[_selected];
    final BoolSetting? setting = item.toggles;
    if (setting != null) {
      final Future<bool> Function(BuildContext context)? before =
          item.beforeTurningOn;
      if (before != null &&
          !(RotorSettings.maybeRead(context)?[setting] ?? true)) {
        unawaited(_turnOn(setting, before));
      } else {
        _toggle(setting);
      }
      return;
    }
    final SettingChoice? choice = item.chooses;
    if (choice != null) {
      _choose(choice);
      return;
    }
    final void Function(BuildContext context)? onSelect = item.onSelect;
    if (onSelect != null) {
      onSelect(context);
      return;
    }
    final ScreenSpec? spec = item.opens;
    if (spec == null) {
      return;
    }
    unawaited(_push(spec));
  }

  // Opens [spec]. A screen that closes with a row's index highlights that
  // row, so the list shows where the user ended up.
  Future<void> _push(ScreenSpec spec) async {
    final int? row = await Navigator.of(context).push(ScreenRoute<int>(spec));
    if (row == null || !mounted || row < 0 || row >= _items.length) {
      return;
    }
    setState(() => _selected = row);
    _reveal();
    _requestRows();
  }

  /// Runs the highlighted row's [ListItem.onHold], and returns whether it
  /// has one, or ignores a hold ([ListItem.ignoresHold]). While the first
  /// rows load, a hold is ignored too: letting go would press whichever row
  /// came in meanwhile.
  bool _hold() {
    if (_selected >= _items.length) {
      return _source.value.isLoading;
    }
    final ListItem item = _items[_selected];
    final void Function(BuildContext context)? onHold = item.onHold;
    if (onHold == null) {
      return item.ignoresHold;
    }
    HoldHint.end(context, HoldHintPlace.lists);
    onHold(context);
    return true;
  }

  /// Turns [setting] on if [before] allows it and nothing else did.
  Future<void> _turnOn(
    BoolSetting setting,
    Future<bool> Function(BuildContext context) before,
  ) async {
    if (await before(context) &&
        mounted &&
        !(RotorSettings.maybeRead(context)?[setting] ?? true)) {
      _toggle(setting);
    }
  }

  /// Turns [setting] the other way, then plays one tick, which follows the
  /// new value: turning the click sound on plays a click.
  void _toggle(BoolSetting setting) {
    final RotorSettings? settings = RotorSettings.maybeRead(context);
    if (settings == null) {
      return;
    }
    settings.toggle(setting);
    final WheelFeedback? feedback = WheelFeedback.maybeOf(context);
    if (feedback != null) {
      unawaited(feedback.tick());
    }
  }

  /// Makes [choice] its setting's value, then plays one tick.
  void _choose(SettingChoice choice) {
    final RotorSettings? settings = RotorSettings.maybeRead(context);
    if (settings == null) {
      return;
    }
    choice.chooseIn(settings);
    final WheelFeedback? feedback = WheelFeedback.maybeOf(context);
    if (feedback != null) {
      unawaited(feedback.tick());
    }
  }

  /// After the row height changed from [previousRowHeight], scrolls so the
  /// row that was at the top is at the top again, whole, so no row is cut
  /// off at the top of the screen.
  void _keepTopRow(double previousRowHeight) {
    if (!_scroll.hasClients) {
      return;
    }
    final ScrollPosition position = _scroll.position;
    final double rowHeight = RotorTheme.of(context).listRowHeight;
    final int top = (position.pixels / previousRowHeight).round();
    final double offset = (top * rowHeight).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (offset != position.pixels) {
      _scroll.jumpTo(offset);
    }
  }

  /// Scrolls just far enough that the highlighted row is fully visible, and
  /// on the last row, the status line after it too.
  void _reveal() {
    if (!_scroll.hasClients) {
      return;
    }
    final ScrollPosition position = _scroll.position;
    final double rowHeight = RotorTheme.of(context).listRowHeight;
    final double top = _selected * rowHeight;
    final bool lastWithStatus =
        _showsStatusRow && _selected == _items.length - 1;
    final double bottom = top + rowHeight * (lastWithStatus ? 2 : 1);
    double offset = position.pixels;
    if (top < offset) {
      offset = top;
    } else if (bottom > offset + position.viewportDimension) {
      offset = bottom - position.viewportDimension;
    }
    offset = offset.clamp(position.minScrollExtent, position.maxScrollExtent);
    if (offset != position.pixels) {
      _scroll.jumpTo(offset);
    }
  }

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final DeviceLayout layout = DeviceLayout.of(context);
    final ListRows rows = showsBriefLoading && _source.value.error != null
        ? ListRows.loading
        : _source.value;
    final List<ListItem> items = rows.items;
    final Widget? art = layout.showsArtPanel
        ? widget.artPanel ??
              ListArtPanel(
                item: _selected < items.length ? items[_selected] : null,
                listArt: widget.spec.art,
              )
        : null;
    final RotorSettings? settings = RotorSettings.maybeOf(context);
    String spokenText(ListItem item) {
      final String title = ListRow.spokenTitle(item);
      final String? detail = item.detailFor(settings);
      if (detail == null) {
        return title;
      }
      if (item.chooses != null) {
        return '$title, Selected';
      }
      if (item.speaksDetail) {
        return '$title, ${item.spokenDetail ?? detail}';
      }
      return item.toggles != null || item.showsChoiceOf != null
          ? '$title, $detail'
          : title;
    }

    // A row that plays says so after its title.
    String spoken(ListItem item) {
      final String base = spokenText(item);
      return item.startsPlayback ? '$base, ${ListItem.playsHint}' : base;
    }

    return WheelInput(
      onStep: _step,
      onAdjust: _adjust,
      onSelect: _open,
      onHold: _hold,
      semanticsValue: _selected < items.length
          ? WheelSemanticsValue(
              spoken(items[_selected]),
              increased: _selected + 1 < items.length
                  ? spoken(items[_selected + 1])
                  : null,
              decreased: _selected > 0 ? spoken(items[_selected - 1]) : null,
            )
          : offersRetryOf(rows)
          ? ListScreen.retrySemantics(rows)
          : null,
      child: ScreenPage(
        title: widget.spec.title,
        longTitle: widget.spec.longTitle,
        holdHint: _selected < items.length && items[_selected].onHold != null
            ? HoldHintPlace.lists
            : null,
        holdHintFor: _selected,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final double rowHeight = theme.listRowHeight;
            final int fit = math.max(
              1,
              ListScreen.rowsThatFit(
                constraints.maxHeight,
                rowHeight,
                bottomInset: theme.screenRadius,
              ),
            );
            // Only read outside build, by the wheel and post-frame callbacks,
            // so changing it here doesn't need a rebuild.
            // Recorded on every layout: the first may fit exactly the
            // guessed number of rows.
            final double previousRowHeight = _rowHeight ?? rowHeight;
            _rowHeight = rowHeight;
            if (fit != _visibleRows || previousRowHeight != rowHeight) {
              _visibleRows = fit;
              // The screen or the rows changed size, such as with Large
              // Text: keep the same row at the top, now whole, keep the
              // highlight in view, and make sure a screenful is loaded.
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  _keepTopRow(previousRowHeight);
                  _reveal();
                  _requestRows();
                }
              });
            }
            final String? status = rows.error != null
                ? rows.errorMessage ?? ListRows.defaultErrorMessage
                : rows.isLoading
                ? ListScreen.loadingMessage
                : items.isEmpty && !rows.isLoading
                ? rows.emptyMessage
                : null;
            final Widget list;
            final Widget rowList;
            // An error or an empty list's message is centered; loading
            // shows in the first row's place, as it does below rows.
            if (items.isEmpty && status != null && !rows.isLoading) {
              rowList = Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: ListRow.padding,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        status,
                        key: ListScreen.statusKey,
                        textAlign: TextAlign.center,
                        textScaler: TextScaler.noScaling,
                        style: theme.listDetailTextStyle,
                      ),
                      if (offersRetryOf(rows))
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
              );
            } else {
              rowList = Align(
                alignment: Alignment.topCenter,
                // Only whole rows, like the hardware: the space left below
                // the last one stays empty.
                child: SizedBox(
                  height: fit * rowHeight,
                  child: ListView.builder(
                    key: ListScreen.rowsKey,
                    controller: _scroll,
                    // The wheel scrolls the list, not touches.
                    physics: const NeverScrollableScrollPhysics(),
                    padding: EdgeInsets.zero,
                    itemExtent: rowHeight,
                    itemCount: items.length + (status == null ? 0 : 1),
                    itemBuilder: (BuildContext context, int index) =>
                        index < items.length
                        ? ListRow(
                            item: items[index],
                            selected: index == _selected,
                          )
                        : _StatusRow(text: status!),
                  ),
                ),
              );
            }
            final int lines = items.length + (status == null ? 0 : 1);
            final String? note = lines < fit ? rows.note : null;
            if (note != null) {
              list = Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  rowList,
                  Positioned(
                    top: lines * rowHeight + ListRow.padding,
                    left: ListRow.padding,
                    right: ListRow.padding,
                    bottom: 0,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: math.max(
                          0,
                          (constraints.maxWidth -
                                  (art == null
                                      ? 0
                                      : constraints.maxWidth *
                                            ListScreen.artPanelFraction)) -
                              2 * ListRow.padding,
                        ),
                        child: Text(
                          note,
                          key: ListScreen.noteKey,
                          textScaler: TextScaler.noScaling,
                          style: theme.listDetailTextStyle,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            } else {
              list = rowList;
            }
            final Widget letter = LetterOverlay(
              letter: _letter,
              visible: _showsLetter,
            );
            if (art == null) {
              return Stack(
                fit: StackFit.expand,
                children: <Widget>[list, letter],
              );
            }
            // The letter sits over the rows, not the art panel.
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[list, letter],
                  ),
                ),
                SizedBox(
                  key: ListScreen.artPanelKey,
                  width: constraints.maxWidth * ListScreen.artPanelFraction,
                  child: art,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The letter of an alphabetical list, large in the middle of the rows,
/// while the wheel spins fast through it. It shows at once and fades out
/// over [ListScreen.letterFade]. Screen readers and touches ignore it.
class LetterOverlay extends StatelessWidget {
  const LetterOverlay({required this.letter, required this.visible, super.key});

  /// The letter, or null before the first one.
  final String? letter;

  /// Whether it shows. It fades out when this turns false.
  final bool visible;

  /// The key of the overlay's box, for tests.
  static const Key boxKey = Key('list-letter');

  /// The box's side, in list rows.
  static const double sizeInRows = 2.75;

  /// The box's color: dark and see-through, so the rows show behind it.
  static const Color boxColor = Color(0xC0202020);

  /// The letter's color.
  static const Color letterColor = Color(0xFFFFFFFF);

  @override
  Widget build(BuildContext context) {
    final String? letter = this.letter;
    if (letter == null) {
      return const SizedBox.shrink();
    }
    final RotorTheme theme = RotorTheme.of(context);
    final double side = theme.listRowHeight * sizeInRows;
    return Positioned.fill(
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: Center(
            child: AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: visible ? Duration.zero : ListScreen.letterFade,
              child: Container(
                key: boxKey,
                width: side,
                height: side,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: boxColor,
                  borderRadius: BorderRadius.circular(side * 0.18),
                ),
                child: Text(
                  letter,
                  maxLines: 1,
                  textScaler: TextScaler.noScaling,
                  style: theme.listSelectedTextStyle.copyWith(
                    color: letterColor,
                    fontSize: side * 0.62,
                    fontWeight: FontWeight.w700,
                    height: 1,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One row of a list: the title on the left, then the optional detail text
/// and the chevron, check mark or play marker on the right. The selected
/// row is filled with the theme's selection gradient.
class ListRow extends StatelessWidget {
  const ListRow({required this.item, required this.selected, super.key});

  final ListItem item;
  final bool selected;

  /// The gap between the row's edges and its text.
  static const double padding = 8;

  /// The width taken by the chevron at the end of a row, from its left gap
  /// to the row's right edge.
  static const double chevronWidth = 18;

  /// The key of a row's check mark, for tests.
  static const Key checkMarkKey = Key('list-row-check-mark');

  /// The key of a row's play marker, for tests.
  static const Key playMarkerKey = Key('list-row-play-marker');

  /// The key of a row's explicit badge, for tests.
  static const Key explicitBadgeKey = Key('list-row-explicit');

  /// The row's title as a screen reader hears it: with
  /// [ListItem.explicitLabel] after it on an explicit row.
  static String spokenTitle(ListItem item) =>
      item.explicit ? '${item.title}, ${ListItem.explicitLabel}' : item.title;

  /// The gap between the title and the detail text.
  static const double detailGap = 6;

  /// The gap between the title and the explicit badge at the Classic row
  /// height.
  static const double badgeGap = 4;

  /// The share of the row's width the detail text can always take. It gets
  /// wider only into space the title leaves free, and ends with an ellipsis
  /// past that, so the title always has room.
  static const double detailMaxFraction = 0.45;

  /// The share of the row's width a detail that gives way to the title
  /// ([ListItem.titleFirst]) can always take. A longer one shows only when
  /// the title leaves at least this much free.
  static const double detailMinFraction = 0.25;

  /// The smallest an [ListItem.shrinksToFit] row draws its text, as a share
  /// of its usual size. Text that needs to be smaller than that stays at its
  /// usual size and ends with an ellipsis.
  static const double minTextScale = 0.7;

  /// The width [text] takes when none of it is cut off, drawn as a [Text]
  /// with [style] at [context] draws it, in whole points.
  static double _textWidth(BuildContext context, String text, TextStyle style) {
    TextStyle drawn = DefaultTextStyle.of(context).style.merge(style);
    if (MediaQuery.boldTextOf(context)) {
      drawn = drawn.copyWith(fontWeight: FontWeight.bold);
    }
    final TextPainter painter = TextPainter(
      text: TextSpan(text: text, style: drawn),
      maxLines: 1,
      textDirection: Directionality.of(context),
      locale: Localizations.maybeLocaleOf(context),
    )..layout();
    final double width = painter.width.ceilToDouble();
    painter.dispose();
    return width;
  }

  /// How a row [rowWidth] wide shares its width between the title, with
  /// [badgeWidth] after it, and [detail]: the scale to draw both at, the
  /// detail text to draw, [shortDetail] when there is one and [detail]
  /// doesn't fit whole, or null for none ([ListItem.dropsDetail] and
  /// [ListItem.titleFirst]), and the widest it gets.
  ({double scale, String? detail, double detailWidth}) _fit(
    BuildContext context,
    String detail, {
    required String? shortDetail,
    required double rowWidth,
    required double badgeWidth,
    required double endWidth,
    required TextStyle titleStyle,
    required TextStyle detailStyle,
  }) {
    final double room = rowWidth - padding - badgeWidth - detailGap - endWidth;
    final double title = _textWidth(context, item.title, titleStyle);
    if (item.titleFirst) {
      final double least = rowWidth * detailMinFraction;
      final double free = room - title;
      return free < least && _textWidth(context, detail, detailStyle) > least
          ? (scale: 1, detail: null, detailWidth: 0)
          : (scale: 1, detail: detail, detailWidth: math.max(least, free));
    }
    double scale = 1;
    if (item.shrinksToFit) {
      final double needed = title + _textWidth(context, detail, detailStyle);
      if (needed > room && room >= needed * minTextScale) {
        scale = room / needed;
      }
    }
    final double detailWidth = math.max(
      rowWidth * detailMaxFraction,
      room - title * scale,
    );
    if (item.dropsDetail &&
        title +
                math.min(
                  _textWidth(context, detail, detailStyle),
                  detailWidth,
                ) >
            room) {
      return (scale: 1, detail: null, detailWidth: 0);
    }
    return (
      scale: scale,
      detail:
          shortDetail != null &&
              _textWidth(context, detail, detailStyle) * scale > detailWidth
          ? shortDetail
          : detail,
      detailWidth: detailWidth,
    );
  }

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final TextStyle titleStyle = selected
        ? theme.listSelectedTextStyle
        : theme.listTextStyle;
    final Color foreground = selected
        ? theme.selectionForegroundColor
        // A theme without a list text color still gets a dark chevron.
        : theme.listTextStyle.color ?? theme.statusIconColor;
    final TextStyle detailStyle = selected
        ? theme.listDetailTextStyle.copyWith(color: foreground)
        : theme.listDetailTextStyle;
    final RotorSettings? settings = RotorSettings.maybeOf(context);
    // The chosen row of a set of choices ends with a drawn check mark in the
    // row's text color, in the chevron's place. A choice row's detail is
    // that check, not text.
    final bool showsCheck = item.isCurrentChoice(settings);
    final String? detail = item.chooses == null
        ? item.detailFor(settings)
        : null;
    final double scale = theme.listRowHeight / RotorTheme.classic.listRowHeight;
    // What ends the row. The check mark and the play marker grow with the
    // row, so they fit at every text size.
    final double endWidth = showsCheck || item.startsPlayback
        ? chevronWidth * scale
        : item.showsChevron
        ? chevronWidth
        : padding;
    final double badgeWidth = item.explicit
        ? badgeGap * scale + ExplicitBadge.sideFor(scale)
        : 0;

    return Semantics(
      selected: selected,
      checked: showsCheck ? true : null,
      hint: item.startsPlayback ? ListItem.playsHint : null,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: selected ? theme.selectionGradient : null,
        ),
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            final ({double scale, String? detail, double detailWidth})? fit =
                detail == null
                ? null
                : _fit(
                    context,
                    detail,
                    shortDetail: item.shortDetailFor(settings),
                    rowWidth: constraints.maxWidth,
                    badgeWidth: badgeWidth,
                    endWidth: endWidth,
                    titleStyle: titleStyle,
                    detailStyle: detailStyle,
                  );
            // Rows have a fixed height, so the text doesn't grow with the
            // text size setting, like the title bar.
            final TextScaler textScaler = fit == null || fit.scale == 1
                ? TextScaler.noScaling
                : TextScaler.linear(fit.scale);
            return Row(
              children: <Widget>[
                const SizedBox(width: padding),
                Expanded(
                  child: Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          item.title,
                          semanticsLabel: switch (fit?.detail) {
                            // Left out for the eye, not for the ear.
                            null when detail != null =>
                              '${spokenTitle(item)}, '
                                  '${item.spokenDetail ?? detail}',
                            _ => item.explicit ? spokenTitle(item) : null,
                          },
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          textDirection: directionOf(item.title),
                          textScaler: textScaler,
                          style: titleStyle,
                        ),
                      ),
                      // After the title, which ellipsizes before it, so the
                      // badge always shows.
                      if (item.explicit)
                        Padding(
                          padding: EdgeInsets.only(left: badgeGap * scale),
                          child: ExplicitBadge(
                            key: ListRow.explicitBadgeKey,
                            color: selected
                                ? foreground
                                : detailStyle.color ?? foreground,
                            letterColor: selected
                                ? _firstColor(theme.selectionGradient) ??
                                      theme.screenBackground
                                : theme.screenBackground,
                            scale: scale,
                          ),
                        ),
                    ],
                  ),
                ),
                if (fit?.detail case final String shown)
                  Padding(
                    padding: const EdgeInsets.only(left: detailGap),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: fit!.detailWidth),
                      child: Text(
                        shown,
                        // Screen readers hear the full text whatever fits.
                        semanticsLabel:
                            item.spokenDetail ??
                            (shown == detail ? null : detail),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        textDirection: directionOf(shown),
                        textScaler: textScaler,
                        style: detailStyle,
                      ),
                    ),
                  ),
                if (showsCheck)
                  SizedBox(
                    width: endWidth,
                    height: theme.listRowHeight,
                    child: CustomPaint(
                      key: ListRow.checkMarkKey,
                      painter: CheckMarkPainter(
                        color: foreground,
                        scale: scale,
                      ),
                    ),
                  )
                else if (item.startsPlayback)
                  SizedBox(
                    width: endWidth,
                    height: theme.listRowHeight,
                    child: CustomPaint(
                      key: ListRow.playMarkerKey,
                      painter: PlayMarkerPainter(
                        color: foreground,
                        scale: scale,
                      ),
                    ),
                  )
                else if (item.showsChevron)
                  SizedBox(
                    width: endWidth,
                    height: theme.listRowHeight,
                    child: CustomPaint(
                      painter: ChevronPainter(color: foreground),
                    ),
                  )
                else
                  SizedBox(width: endWidth),
              ],
            );
          },
        ),
      ),
    );
  }
}

Color? _firstColor(Gradient gradient) =>
    gradient.colors.isEmpty ? null : gradient.colors.first;

/// The mark of an explicit song, after its title: a small rounded square
/// in [color] with an "E" cut out in [letterColor], 11 pt on a side at the
/// Classic row height, grown by [scale] for taller rows, so it stays
/// legible with Large Text. Screen readers hear the row's
/// [ListItem.explicitLabel] instead.
class ExplicitBadge extends StatelessWidget {
  const ExplicitBadge({
    required this.color,
    required this.letterColor,
    this.scale = 1,
    super.key,
  });

  /// The side of the badge at the Classic row height.
  static const double size = 11;

  /// The side of the badge at [scale], in whole points.
  static double sideFor(double scale) => (size * scale).roundToDouble();

  final Color color;
  final Color letterColor;

  /// How much larger than at the Classic row height to draw it.
  final double scale;

  @override
  Widget build(BuildContext context) {
    final double side = sideFor(scale);
    return ExcludeSemantics(
      child: Container(
        width: side,
        height: side,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2 * scale),
        ),
        child: Text(
          'E',
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          // The list's font, so the letter matches the titles.
          style: RotorTheme.of(context).listTextStyle.copyWith(
            fontSize: side * 0.78,
            height: 1,
            fontWeight: FontWeight.w700,
            color: letterColor,
            letterSpacing: 0,
          ),
        ),
      ),
    );
  }
}

/// The line after the last row that says more rows are loading, or that
/// loading failed. It can't be highlighted.
class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: ListRow.padding),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          key: ListScreen.statusKey,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          textScaler: TextScaler.noScaling,
          style: theme.listDetailTextStyle,
        ),
      ),
    );
  }
}

/// Paints a row's chevron: an open, right-pointing arrowhead 4 pt wide and
/// 8 pt tall, with its point 7 pt from the right edge, vertically centered.
class ChevronPainter extends CustomPainter {
  const ChevronPainter({required this.color});

  /// How far the tip is from the right edge.
  static const double tipInset = 7;

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final double tip = size.width - tipInset;
    final double middle = size.height / 2;
    final Path path = Path()
      ..moveTo(tip - 4, middle - 4)
      ..lineTo(tip, middle)
      ..lineTo(tip - 4, middle + 4);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(ChevronPainter oldDelegate) => oldDelegate.color != color;
}

/// Paints the play marker of a row that starts playback: a filled,
/// right-pointing triangle 6 pt wide and 8 pt tall at the Classic row
/// height, grown by [scale] for taller rows, vertically centered, with its
/// tip 7 pt from the right edge, where the chevron's tip is, so markers
/// and chevrons line up at every text size. Drawn in a box
/// [ListRow.chevronWidth] times [scale] wide, it fits at every scale.
class PlayMarkerPainter extends CustomPainter {
  const PlayMarkerPainter({required this.color, this.scale = 1});

  final Color color;

  /// How much larger than at the Classic row height to draw it.
  final double scale;

  /// The triangle's path in a box of [size], at [scale].
  static Path pathFor(Size size, double scale) {
    final double right = size.width - ChevronPainter.tipInset;
    final double middle = size.height / 2;
    return Path()
      ..moveTo(right - 6 * scale, middle - 4 * scale)
      ..lineTo(right, middle)
      ..lineTo(right - 6 * scale, middle + 4 * scale)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      pathFor(size, scale),
      Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(PlayMarkerPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.scale != scale;
}

/// Paints a row's check mark: a short stroke down to the right, then a
/// long one up to the right, 9 pt wide and 7 pt tall at the Classic row
/// height, grown by [scale] for taller rows, ending 6 pt from the right
/// edge and vertically centered. Drawn in a box [ListRow.chevronWidth]
/// times [scale] wide, it fits at every scale.
class CheckMarkPainter extends CustomPainter {
  const CheckMarkPainter({required this.color, this.scale = 1});

  final Color color;

  /// How much larger than at the Classic row height to draw it.
  final double scale;

  /// The width of the stroke.
  double get strokeWidth => 2 * scale;

  /// The check's path in a box of [size], at [scale].
  static Path pathFor(Size size, double scale) {
    final double right = size.width - 6 * scale;
    final double middle = size.height / 2;
    return Path()
      ..moveTo(right - 9 * scale, middle + 0.5 * scale)
      ..lineTo(right - 5.5 * scale, middle + 3.5 * scale)
      ..lineTo(right, middle - 3.5 * scale);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      pathFor(size, scale),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(CheckMarkPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.scale != scale;
}
