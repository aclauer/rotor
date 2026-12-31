import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/device/backlight.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/screens/hold_hint.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/screens/screen_page.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/search/search_cache.dart';
import 'package:rotor/src/search/search_source.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// Music → Search: a text field typed with the phone keyboard, above the
/// first few results of each kind (songs, albums, artists, playlists) and a
/// row for all of a kind with more ([SearchResultsSource]).
///
/// - **Typing** searches once the text stops changing for [debounce], with
///   at least [minQueryLength] characters. Until then, "Loading…" shows
///   below the rows, as while the search loads. The keyboard's Search key
///   searches at once and hides the keyboard.
/// - **The wheel** moves the highlight over the rows even while the field
///   has focus. A turn hides the keyboard, so the wheel, which the keyboard
///   covers, is free again; tapping the field brings it back. The center
///   button plays or opens the highlighted row, and holding it opens a
///   result's options, as in every list. It does nothing while typed text
///   waits to be searched, nor for [replacedPause] after other results took
///   the place of the last ones, so it never plays a song the user hadn't
///   seen there.
/// - **MENU** (and the back gesture) first hides the keyboard while it's
///   up, then goes back.
/// - **The keyboard** never covers the rows: only the rows above it show.
/// - **Logged out**, the field is hidden and the screen offers the login,
///   as the rest of Music does.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  /// The title bar's text.
  static const String title = 'Search';

  /// How long typing must pause before searching.
  static const Duration debounce = Duration(milliseconds: 350);

  /// How long the center button does nothing after new results replaced the
  /// rows: about as long as it takes to see that they changed.
  static const Duration replacedPause = Duration(milliseconds: 400);

  /// The fewest characters searched for.
  static const int minQueryLength = 2;

  /// Shown in the empty field.
  static const String placeholder = 'Search';

  /// Shown when a search found nothing.
  static const String noResultsMessage = 'No results';

  /// The key of the text field's box, for tests.
  static const Key fieldKey = Key('search-field');

  /// The key of the row list, for tests.
  static const Key rowsKey = Key('search-rows');

  /// The key of the line after the rows, for tests.
  static const Key statusKey = Key('search-status');

  /// Opens the search screen on the navigator above [context]. Music →
  /// Search's `onSelect`.
  static void open(BuildContext context) =>
      unawaited(Navigator.of(context).push(SearchRoute()));

  @override
  State<SearchScreen> createState() => SearchScreenState();
}

/// The route to the [SearchScreen], with the same slide as every screen.
class SearchRoute extends PageRouteBuilder<void> {
  SearchRoute()
    : super(
        settings: const RouteSettings(name: SearchScreen.title),
        transitionDuration: ScreenRoute.duration,
        reverseTransitionDuration: ScreenRoute.duration,
        pageBuilder: (
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
        ) => const SearchScreen(),
        transitionsBuilder: ScreenRoute.slide,
      );
}

/// The state of a [SearchScreen]. Public so tests can read it.
class SearchScreenState extends State<SearchScreen>
    with RetryOffer<SearchScreen> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode(debugLabel: 'Search field');
  final ValueNotifier<String> _query = ValueNotifier<String>('');
  final GlobalKey<EditableTextState> _editable = GlobalKey<EditableTextState>();
  final GlobalKey _rowsBox = GlobalKey();
  final ScrollController _scroll = ScrollController();

  late final RotorSpotify? _spotify = SpotifyScope.maybeOf(context);
  late final ListSource _source = SpotifyMenus.loginGate(
    context,
    (RotorSpotify spotify) =>
        SearchResultsSource(spotify: spotify, query: _query),
  );

  Timer? _debounce;

  // Whether typed text waits out the debounce to be searched.
  bool _waiting = false;

  void _setWaiting(bool waiting) {
    if (waiting != _waiting && mounted) {
      setState(() => _waiting = waiting);
    }
  }

  // Runs for [SearchScreen.replacedPause] after new results showed.
  Timer? _replaced;

  // Whether the results of a new query haven't shown yet.
  bool _awaitsResults = false;

  /// Starts [_replaced] once a new query's results show.
  void _checkReplaced() {
    if (_awaitsResults && _items.isNotEmpty) {
      _awaitsResults = false;
      _replaced?.cancel();
      _replaced = Timer(SearchScreen.replacedPause, () => _replaced = null);
    }
  }

  // Whether the rows may have changed under the user's thumb.
  bool get _ignoresCenter => _waiting || _replaced != null;

  int _selected = 0;
  ListRows? _retried;
  int _visibleRows = 20;

  // How much of the rows' box the keyboard covers.
  double _covered = 0;

  /// The index of the highlighted row.
  int get selectedIndex => _selected;

  /// What is searched for: the field's text once typing paused, or empty
  /// when it's shorter than [SearchScreen.minQueryLength].
  String get query => _query.value;

  /// Whether the field has focus, so the keyboard is up unless a hardware
  /// keyboard is used.
  bool get isFieldFocused => _focus.hasFocus;

  bool get _loggedIn => _spotify?.account.isLoggedIn ?? false;

  // Whether the screen opened with the last search, rather than empty.
  bool _restored = false;

  @override
  void initState() {
    super.initState();
    // Opening Search again while the app runs shows the last search, from
    // the cache, with the keyboard down so the results are in view. Text
    // too short to search opens empty, with the keyboard, as usual.
    final String last = _loggedIn ? _spotify?.searches?.lastText ?? '' : '';
    if (_queryFor(last).isNotEmpty) {
      _restored = true;
      _text.text = last;
      _handledText = last;
      _query.value = _queryFor(last);
    }
    _source.addListener(_rowsChanged);
    _query.addListener(_queryChanged);
    _focus.addListener(_focusChanged);
    _spotify?.account.addListener(_accountChanged);
    _text.addListener(_fieldChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _replaced?.cancel();
    _spotify?.account.removeListener(_accountChanged);
    _source
      ..removeListener(_rowsChanged)
      ..dispose();
    _query.dispose();
    _focus.dispose();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _accountChanged() => setState(() {});

  void _focusChanged() => setState(() {});

  void _rowsChanged() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      // A screen opened from here started loading one of the lists while
      // it was built: update after the frame.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _rowsChanged();
        }
      });
      return;
    }
    _checkReplaced();
    setState(() {
      _selected = math.max(0, math.min(_selected, _items.length - 1));
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _reveal();
      }
    });
  }

  void _queryChanged() {
    // Results from the cache show already.
    _awaitsResults = true;
    _checkReplaced();
    setState(() {
      _selected = 0;
      _retried = null;
    });
    if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
  }

  List<ListItem> get _items => _source.value.items;

  // The text last searched for or debounced, so selection changes and the
  // end of an input method's composition that didn't change it are ignored.
  String? _handledText;

  /// What [text] searches for: empty when it's too short.
  static String _queryFor(String text) {
    final String query = SearchCache.normalize(text);
    return query.characters.length < SearchScreen.minQueryLength ? '' : query;
  }

  void _fieldChanged() {
    // Typing is input, so the screen stays lit.
    Backlight.maybeOf(context)?.wake();
    final TextEditingValue value = _text.value;
    if (value.composing.isValid) {
      // An input method, such as for Chinese or Japanese, is still
      // composing: wait until the text is committed.
      _debounce?.cancel();
      _debounce = null;
      _handledText = null;
      _setWaiting(false);
      return;
    }
    if (value.text == _handledText) {
      return;
    }
    _handledText = value.text;
    _debounce?.cancel();
    _debounce = null;
    final String query = _queryFor(value.text);
    if (query.isEmpty) {
      _setWaiting(false);
      _search('', value.text);
      return;
    }
    _setWaiting(query != _query.value);
    _debounce = Timer(SearchScreen.debounce, () {
      _setWaiting(false);
      _search(query, value.text);
    });
  }

  /// Searches for [query], typed as [text], and keeps [text] for the next
  /// time Search opens, once it actually searches: text still being
  /// composed or not searched yet isn't kept. Text too short to search
  /// keeps nothing.
  void _search(String query, String text) {
    _query.value = query;
    _spotify?.searches?.lastText = query.isEmpty ? '' : text;
  }

  void _submitted(String text) {
    _debounce?.cancel();
    _debounce = null;
    _setWaiting(false);
    _handledText = text;
    final String query = _queryFor(text);
    if (query.isNotEmpty && query == _query.value) {
      // The same search again, such as after an error: retry, subject to
      // the retry gap, as a turn past the last row does.
      _source.request(_visibleRows);
    } else {
      _search(query, text);
    }
    _focus.unfocus();
  }

  void _tapField() {
    if (_focus.hasFocus) {
      // Focused with the keyboard hidden, such as after Android's back
      // gesture: show it again.
      _editable.currentState?.requestKeyboard();
    } else {
      _focus.requestFocus();
    }
  }

  bool _step(int direction) {
    // Turning the wheel moves from the field to the rows.
    if (_focus.hasFocus) {
      _focus.unfocus();
    }
    final int next = _selected + direction;
    if (next < 0) {
      return false;
    }
    final ListRows rows = _source.value;
    if (next >= rows.items.length) {
      // Past the last row: retry after an error, once per error, unless
      // new text waits to be searched.
      if (!_waiting && rows.error != null && !identical(rows, _retried)) {
        _retried = rows;
        _source.request(rows.items.length + _visibleRows);
      }
      return false;
    }
    setState(() => _selected = next);
    _reveal();
    return true;
  }

  // Whether the center button tries the search again: it failed with no
  // rows, and no new text waits to be searched.
  bool get _retriesOnSelect =>
      !_waiting && !showsBriefLoading && offersRetryOf(_source.value);

  void _open() {
    if (_retriesOnSelect) {
      _focus.unfocus();
      retry(_source, _visibleRows);
      return;
    }
    if (_selected >= _items.length || _ignoresCenter) {
      return;
    }
    final ListItem item = _items[_selected];
    _focus.unfocus();
    final void Function(BuildContext context)? onSelect = item.onSelect;
    if (onSelect != null) {
      onSelect(context);
      return;
    }
    final ScreenSpec? spec = item.opens;
    if (spec != null) {
      unawaited(Navigator.of(context).push(ScreenRoute<void>(spec)));
    }
  }

  bool _hold() {
    final void Function(BuildContext context)? onHold =
        _selected < _items.length && !_ignoresCenter
        ? _items[_selected].onHold
        : null;
    if (onHold == null) {
      return false;
    }
    _focus.unfocus();
    RotorSettings.maybeRead(context)?.endHoldHints(HoldHintPlace.lists);
    onHold(context);
    return true;
  }

  void _reveal() {
    if (!_scroll.hasClients) {
      return;
    }
    final ScrollPosition position = _scroll.position;
    final double rowHeight = RotorTheme.of(context).listRowHeight;
    final double top = _selected * rowHeight;
    final bool lastWithStatus =
        _status != null && _selected == _items.length - 1;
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

  /// Measures how much of the rows' box the keyboard covers. The device
  /// layout doesn't move for the keyboard, so on most phones it covers the
  /// wheel and, at most, the bottom of the screen.
  void _measureKeyboard() {
    if (!mounted) {
      return;
    }
    final RenderObject? box = _rowsBox.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) {
      return;
    }
    final double inset = MediaQuery.viewInsetsOf(context).bottom;
    double covered = 0;
    if (inset > 0) {
      final double keyboardTop = MediaQuery.sizeOf(context).height - inset;
      final double bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
      covered = (bottom - keyboardTop).clamp(0, box.size.height);
    }
    if (covered != _covered) {
      setState(() => _covered = covered);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _reveal();
        }
      });
    }
  }

  /// What a screen reader reads for a row: its title and its detail, such as
  /// a song's artist or how many results there are.
  static String _spoken(ListItem item) {
    final String title = ListRow.spokenTitle(item);
    final String? detail = item.detail;
    final String text = detail == null ? title : '$title, $detail';
    return item.startsPlayback ? '$text, ${ListItem.playsHint}' : text;
  }

  // The line after the rows, or null.
  String? get _status {
    final ListRows rows = _source.value;
    // Text waiting to be searched replaces the last search's error.
    if (_waiting || (showsBriefLoading && rows.error != null)) {
      return ListScreen.loadingMessage;
    }
    if (rows.error != null) {
      return rows.errorMessage ?? ListRows.defaultErrorMessage;
    }
    if (rows.isLoading) {
      return ListScreen.loadingMessage;
    }
    if (_loggedIn && _query.value.isNotEmpty && rows.items.isEmpty) {
      return SearchScreen.noResultsMessage;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final ListRows rows = _source.value;
    final List<ListItem> items = rows.items;
    final String? status = _status;
    final bool keyboardUp =
        _focus.hasFocus && MediaQuery.viewInsetsOf(context).bottom > 0;
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureKeyboard());

    return PopScope<Object?>(
      // MENU and the back gesture hide the keyboard before going back.
      canPop: !keyboardUp,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) {
          _focus.unfocus();
          return;
        }
        // Leaving drops a search that hasn't started, so it neither runs
        // nor comes back next time.
        _debounce?.cancel();
        _debounce = null;
      },
      child: WheelInput(
        onStep: _step,
        onSelect: _open,
        onHold: _hold,
        semanticsValue: _selected < items.length
            ? WheelSemanticsValue(
                _spoken(items[_selected]),
                increased: _selected + 1 < items.length
                    ? _spoken(items[_selected + 1])
                    : null,
                decreased: _selected > 0 ? _spoken(items[_selected - 1]) : null,
              )
            : _retriesOnSelect
            ? ListScreen.retrySemantics(rows)
            : null,
        child: ScreenPage(
          title: SearchScreen.title,
          // Not while typing: the keyboard covers the wheel.
          holdHint:
              !_focus.hasFocus &&
                  _selected < items.length &&
                  items[_selected].onHold != null
              ? HoldHintPlace.lists
              : null,
          holdHintFor: _selected,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (_loggedIn)
                _SearchField(
                  autofocus: !_restored,
                  editableKey: _editable,
                  controller: _text,
                  focusNode: _focus,
                  onTap: _tapField,
                  onSubmitted: _submitted,
                ),
              Expanded(
                child: LayoutBuilder(
                  key: _rowsBox,
                  builder: (BuildContext context, BoxConstraints constraints) {
                    final double rowHeight = theme.listRowHeight;
                    final double shown = math.max(
                      0,
                      constraints.maxHeight - _covered,
                    );
                    // Only whole rows, above the keyboard, or clear of the
                    // screen's corners when nothing covers the bottom.
                    final int fit = ListScreen.rowsThatFit(
                      shown,
                      rowHeight,
                      bottomInset: _covered > 0 ? 0 : theme.screenRadius,
                    );
                    _visibleRows = math.max(1, fit);
                    return Align(
                      alignment: Alignment.topCenter,
                      child: SizedBox(
                        height: fit * rowHeight,
                        child: ListView.builder(
                          key: SearchScreen.rowsKey,
                          controller: _scroll,
                          physics: const NeverScrollableScrollPhysics(),
                          padding: EdgeInsets.zero,
                          itemExtent: rowHeight,
                          itemCount:
                              items.length +
                              (status == null ? 0 : 1) +
                              (_retriesOnSelect ? 1 : 0),
                          itemBuilder: (BuildContext context, int index) =>
                              index < items.length
                              ? ListRow(
                                  item: items[index],
                                  selected: index == _selected,
                                )
                              : index == items.length
                              ? _StatusLine(
                                  textKey: SearchScreen.statusKey,
                                  text: status!,
                                )
                              : const _StatusLine(
                                  textKey: ListScreen.retryHintKey,
                                  text: ListScreen.retryHint,
                                ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The search field: a rounded box with a magnifier, the text, and the
/// placeholder while it's empty.
class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.autofocus,
    required this.editableKey,
    required this.controller,
    required this.focusNode,
    required this.onTap,
    required this.onSubmitted,
  });

  final bool autofocus;
  final GlobalKey<EditableTextState> editableKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final VoidCallback onTap;
  final ValueChanged<String> onSubmitted;

  // The space around the field.
  static const EdgeInsets _margin = EdgeInsets.fromLTRB(6, 4, 6, 4);

  @override
  Widget build(BuildContext context) {
    final RotorTheme theme = RotorTheme.of(context);
    final Color textColor = theme.listTextStyle.color ?? theme.statusIconColor;
    final Color hintColor = theme.listDetailTextStyle.color ?? textColor;
    final double height = theme.listRowHeight;
    final Gradient selection = theme.selectionGradient;
    final Color selectionColor =
        (selection is LinearGradient ? selection.colors.first : hintColor)
            .withValues(alpha: 0.35);

    return Padding(
      padding: _margin,
      // One node for screen readers: the tap, the label and the field.
      child: MergeSemantics(
        child: GestureDetector(
          key: SearchScreen.fieldKey,
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            height: height,
            decoration: BoxDecoration(
              color: theme.screenBackground,
              border: Border.all(color: hintColor),
              borderRadius: BorderRadius.circular(height / 2),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 10,
                  height: 10,
                  child: CustomPaint(painter: _MagnifierPainter(hintColor)),
                ),
                const SizedBox(width: 5),
                Expanded(
                  // One labeled text field for screen readers: the
                  // placeholder disappears once there's text.
                  child: Semantics(
                    label: SearchScreen.placeholder,
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: <Widget>[
                        ListenableBuilder(
                          listenable: controller,
                          builder: (BuildContext context, Widget? child) =>
                              controller.text.isEmpty
                              ? child!
                              : const SizedBox.shrink(),
                          child: ExcludeSemantics(
                            child: Text(
                              SearchScreen.placeholder,
                              maxLines: 1,
                              textScaler: TextScaler.noScaling,
                              style: theme.listTextStyle.copyWith(
                                color: hintColor,
                              ),
                            ),
                          ),
                        ),
                        EditableText(
                          key: editableKey,
                          controller: controller,
                          focusNode: focusNode,
                          autofocus: autofocus,
                          style: theme.listTextStyle,
                          cursorColor: textColor,
                          backgroundCursorColor: hintColor,
                          selectionColor: selectionColor,
                          cursorWidth: 1.5,
                          maxLines: 1,
                          textScaler: TextScaler.noScaling,
                          keyboardType: TextInputType.text,
                          textInputAction: TextInputAction.search,
                          autocorrect: false,
                          enableSuggestions: false,
                          onSubmitted: onSubmitted,
                        ),
                      ],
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

/// A small magnifying glass: a ring with a handle to the lower right.
class _MagnifierPainter extends CustomPainter {
  const _MagnifierPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final double radius = size.width * 0.32;
    final Offset center = Offset(radius + 1, radius + 1);
    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    canvas
      ..drawCircle(center, radius, paint)
      ..drawLine(
        center + Offset(radius, radius) * 0.72,
        Offset(size.width - 0.7, size.height - 0.7),
        paint,
      );
  }

  @override
  bool shouldRepaint(_MagnifierPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// A line after the rows: "Loading…", an error, how to try again, or
/// "No results". It can't be highlighted.
class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.text, required this.textKey});

  final Key textKey;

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
          key: textKey,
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
