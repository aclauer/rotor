import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:rotor/src/click_wheel/click_wheel.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/navigation/wheel_router.dart';
import 'package:rotor/src/screens/list_screen.dart';
import 'package:rotor/src/theme/rotor_theme.dart';

/// The rows of a panel on Now Playing, and their highlight.
///
/// **No row is highlighted** until the wheel turns, so the center button can
/// go on to the next panel. Turning the wheel highlights the first row and
/// then moves the highlight, with a tick, and none at the end.
///
/// **A turn back past the first row, or MENU ([menu]), takes the highlight
/// away**, and the list goes back to its top. So does a rest of
/// [highlightDelay] after the last turn, except with a screen reader on, since
/// reading a row aloud takes its time.
///
/// **A press goes by what was highlighted when it began** ([pressed]), so the
/// highlight never goes while a finger is on the wheel. If its row goes
/// meanwhile, the press does nothing, and neither does one that begins within
/// [pressRest] after the highlight went by itself: it was meant for that.
///
/// Only whole rows show ([buildRows]).
mixin PanelRows<T extends StatefulWidget> on State<T> {
  /// How long after the last turn the highlight stays.
  static const Duration highlightDelay = Duration(seconds: 5);

  /// How long after the highlight went a new press does nothing.
  static const Duration pressRest = Duration(milliseconds: 500);

  /// The rows, from the top.
  List<ListItem> get items;

  /// What tells each of [items] apart, also after others came or went.
  List<Object> get rowIds;

  /// What a screen reader reads while no row is highlighted.
  String get summary;

  /// Whether the highlight stays for now, however long the wheel rests.
  bool get keepsHighlight => false;

  /// Called when what the wheel does or reads here may have changed.
  void highlightChanged();

  // The highlighted row, or null.
  int? _selected;
  Timer? _highlightTimer;

  // When the highlight last went by itself.
  DateTime? _wentAt;

  // The fingers on the wheel, and what the press under way is for.
  ValueListenable<bool>? _isTouched;
  ({Object? id, bool isLate})? _press;

  // The first row in view, and how many fit, from the last layout.
  int _first = 0;
  int _fits = 1;

  // The IDs of the rows when the highlight last moved, or they changed.
  List<Object> _ids = const <Object>[];

  Object? get _selectedId => switch (_selected) {
    final int index when index < items.length => rowIds[index],
    _ => null,
  };

  bool get _hasJustGone =>
      _wentAt != null && clock.now().difference(_wentAt!) < pressRest;

  /// What a press or a hold of the center button is for now: whether it's for
  /// this panel, and the index of its row, or null if that has gone.
  ({bool isMine, int? row}) get pressed {
    final ({Object? id, bool isLate}) press =
        _press ?? (id: _selectedId, isLate: _hasJustGone);
    final Object? id = press.id;
    if (id == null) {
      return (isMine: press.isLate, row: null);
    }
    final int row = rowIds.indexOf(id);
    return (isMine: true, row: row < 0 ? null : row);
  }

  /// The highlighted row, or null while none is.
  ListItem? get highlighted => switch (_selected) {
    final int index when index < items.length => items[index],
    _ => null,
  };

  /// Whether there are rows for the wheel to move through.
  bool get hasRows => items.isNotEmpty;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The router is fixed for the screen's life.
    _isTouched ??= WheelRouter.maybeOf(context)?.isTouched
      ?..addListener(_touchChanged);
  }

  @override
  void dispose() {
    _isTouched?.removeListener(_touchChanged);
    _highlightTimer?.cancel();
    super.dispose();
  }

  void _touchChanged() {
    if (_isTouched!.value) {
      // The newest touch is the press; one before it may only be resting.
      _press = (id: _selectedId, isLate: _hasJustGone);
      _highlightTimer?.cancel();
      return;
    }
    if (_selected != null) {
      restartHighlightTimer();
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

  /// Follows a change of [items]. The highlight stays on its row, and goes
  /// with it, or when they are [another] list. Call it in [setState].
  void rowsChanged({required bool another}) {
    final int? selected = _selected;
    if (another) {
      if (selected != null) {
        _loseHighlight();
      }
      _first = 0;
    } else if (selected != null) {
      final int moved = selected < _ids.length
          ? rowIds.indexOf(_ids[selected])
          : -1;
      if (moved < 0) {
        _loseHighlight();
      } else {
        _selected = moved;
      }
    }
    _ids = rowIds;
    _keepInView();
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
        : _first.clamp(0, math.max(0, items.length - _fits));
  }

  /// The user takes the highlight away.
  void _clearHighlight() {
    _highlightTimer?.cancel();
    setState(() {
      _selected = null;
      _keepInView();
    });
    highlightChanged();
  }

  /// Takes the highlight away for a press of MENU, and returns whether the
  /// press was for that: not while no row is highlighted.
  bool menu() {
    if (!pressed.isMine) {
      return false;
    }
    if (_selected != null) {
      _clearHighlight();
    }
    return true;
  }

  /// Highlights the first row, or the next in [direction], or takes the
  /// highlight away before the first, and returns whether that changed
  /// anything. Only while [hasRows].
  bool step(int direction) {
    final int? selected = _selected;
    final int next = selected == null ? 0 : selected + direction;
    if (direction < 0 && (selected ?? 0) == 0) {
      if (selected != null) {
        _clearHighlight();
      }
      return selected != null;
    }
    if (next >= items.length) {
      restartHighlightTimer();
      return false;
    }
    setState(() {
      _selected = next;
      _ids = rowIds;
      _keepInView();
    });
    restartHighlightTimer();
    highlightChanged();
    return true;
  }

  /// Lets the highlight go after a rest, unless it [keepsHighlight].
  void restartHighlightTimer() {
    _highlightTimer?.cancel();
    if (_selected == null ||
        keepsHighlight ||
        (_isTouched?.value ?? false) ||
        MediaQuery.accessibleNavigationOf(context)) {
      return;
    }
    _highlightTimer = Timer(highlightDelay, () {
      setState(() {
        _loseHighlight();
        _keepInView();
      });
      highlightChanged();
    });
  }

  /// What a screen reader reads as the wheel's value while [hasRows].
  WheelSemanticsValue get semanticsValue {
    String? spoken(int index) {
      if (index < 0 || index >= items.length) {
        return null;
      }
      final ListItem item = items[index];
      final String title = ListRow.spokenTitle(item);
      return item.detail == null ? title : '$title, ${item.detail}';
    }

    final int? selected = _selected;
    return selected == null
        ? WheelSemanticsValue(summary, increased: spoken(0))
        : WheelSemanticsValue(
            spoken(selected) ?? '',
            increased: spoken(selected + 1),
            decreased: selected == 0 ? summary : spoken(selected - 1),
          );
  }

  /// The rows in view, with [status] in the place of the last one if there is
  /// any.
  Widget buildRows(BuildContext context, {String? status}) {
    final RotorTheme theme = RotorTheme.of(context);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final int fits = math.max(
          1,
          ListScreen.rowsThatFit(constraints.maxHeight, theme.listRowHeight) -
              (status == null ? 0 : 1),
        );
        if (fits != _fits) {
          _fits = fits;
          _keepInView();
        }
        final int end = math.min(_first + fits, items.length);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (int i = _first; i < end; i++)
              SizedBox(
                height: theme.listRowHeight,
                child: ListRow(item: items[i], selected: i == _selected),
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
