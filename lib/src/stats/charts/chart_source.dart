import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:rotor/src/history/listening_history.dart';
import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/stats/charts/chart_data.dart';

/// One list a chart is drawn from, and how much of it the chart needs.
class ChartInput {
  /// The first page of [list], which is all a top list chart needs.
  ChartInput(this.list) : _needsMore = null;

  /// Pages of [list] until [needsMore] says there are enough, or the list
  /// ends. It's asked again after each page.
  ChartInput.until(this.list, {required bool Function() this._needsMore});

  final CachedList<Object?> list;
  final bool Function()? _needsMore;

  /// Whether the chart needs another page of [list].
  bool get needsMore =>
      !list.isComplete && (_needsMore?.call() ?? list.items.isEmpty);
}

/// A chart's data, worked out from one or more [CachedList]s once they've
/// loaded as much as the chart needs.
///
/// The lists come from the library cache, so a chart opened again, or
/// another chart on the same lists, shows at once. The source asks each
/// list for pages while its [ChartInput] needs more, and [build]s the data
/// when none does. A list that fails makes the chart fail with the list's
/// message. Built data is worked out again when a list changes.
///
/// A source [ChartSource.history] is drawn from the [ListeningHistory]
/// instead, and follows it the way Stats → History does.
class ChartSource extends ChangeNotifier
    implements ValueListenable<ChartState> {
  ChartSource(List<ChartInput> inputs, this.build)
    : _inputs = List<ChartInput>.unmodifiable(inputs),
      _history = null {
    for (final ChartInput input in _inputs) {
      input.list.addListener(_changed);
    }
    _retryFailed();
    _changed();
  }

  /// Asks each list that failed, with an error that trying again can fix,
  /// for its next page once, so opening a chart again retries. The list
  /// ignores the request within its retry gap.
  void _retryFailed() {
    for (final ChartInput input in _inputs) {
      final CachedList<Object?> list = input.list;
      if (list.error != null && !list.isLoading && !list.isErrorPermanent) {
        list.request(list.items.length + 1);
      }
    }
  }

  /// A source that only shows [message] as its error.
  ChartSource.failed(String message)
    : _inputs = const <ChartInput>[],
      _history = null,
      build = _never {
    _value = ChartState.failed(message);
  }

  /// A chart of the [history]'s plays, built by [build] with the plays and
  /// the history's current time, and built again whenever the history
  /// changes.
  ///
  /// The kept plays show at once, even while a refresh runs or after one
  /// failed. With none kept, it shows "Loading…" while the history reads
  /// its saved plays, refreshes or waits for the user, then the failed
  /// refresh's error, or the chart, which says when it's empty. It doesn't
  /// refresh a history that refreshed without error, since the app keeps
  /// it current; it does when the last refresh failed, at most once per
  /// [CachedList.defaultRetryGap], and when the history waits for a user
  /// that nothing is loading.
  ///
  /// At local midnight, the chart is worked out again, so its days move on
  /// while it is open. [timer] starts the timer that waits for midnight.
  ChartSource.history(
    ListeningHistory history,
    ChartData Function(List<HistoryPlay> plays, DateTime now) build, {
    Timer Function(Duration duration, void Function() callback) timer =
        Timer.new,
  }) : this._history(
         history,
         () => build(history.plays, history.clock()),
         timer,
       );

  ChartSource._history(
    ListeningHistory history,
    this.build,
    Timer Function(Duration duration, void Function() callback) timer,
  ) : _inputs = const <ChartInput>[],
      _history = history {
    _scheduleMidnight(history, timer);
    history.addListener(_changed);
    if (!history.isRefreshing) {
      final DateTime? failedAt = history.failedAt;
      final bool retry =
          history.error != null &&
          failedAt != null &&
          history.clock().difference(failedAt) >= CachedList.defaultRetryGap;
      final bool waiting = !history.hasUser && history.error == null;
      if (retry || waiting) {
        unawaited(history.refresh());
      } else if (!history.isLoaded) {
        unawaited(history.load());
      }
    }
    _changed();
  }

  static ChartData _never() => throw StateError('A failed chart has no data.');

  /// Shown for a loading error without a message of its own.
  static const String defaultErrorMessage = "Couldn't load this chart";

  final List<ChartInput> _inputs;
  final ListeningHistory? _history;
  Timer? _midnight;

  /// Works the chart out again a moment past the next local midnight, and
  /// then at each one after.
  void _scheduleMidnight(
    ListeningHistory history,
    Timer Function(Duration duration, void Function() callback) timer,
  ) {
    final DateTime now = history.clock().toLocal();
    final DateTime next = DateTime(now.year, now.month, now.day + 1);
    // A moment past midnight, so the new day has begun.
    _midnight = timer(next.difference(now) + const Duration(seconds: 1), () {
      _changed();
      _scheduleMidnight(history, timer);
    });
  }

  /// Works out the data from the loaded lists.
  final ChartData Function() build;

  ChartState _value = ChartState.loading;
  bool _updating = false;
  bool _again = false;
  bool _disposed = false;

  @override
  ChartState get value => _value;

  void _changed() {
    if (_disposed) {
      return;
    }
    // Asking a list for a page can notify at once; finish this update and
    // then go round again.
    if (_updating) {
      _again = true;
      return;
    }
    _updating = true;
    try {
      do {
        _again = false;
        _value = _update();
      } while (_again);
    } finally {
      _updating = false;
    }
    notifyListeners();
  }

  ChartState _update() {
    final ListeningHistory? history = _history;
    if (history != null) {
      return _historyState(history);
    }
    bool loading = false;
    for (final ChartInput input in _inputs) {
      final CachedList<Object?> list = input.list;
      final Object? error = list.error;
      if (error != null && !list.isLoading) {
        return ChartState.failed(
          libraryErrorMessage(error) ?? defaultErrorMessage,
        );
      }
      if (list.isLoading) {
        loading = true;
      } else if (input.needsMore) {
        loading = true;
        list.request(list.items.length + 1);
      }
    }
    return loading ? ChartState.loading : ChartState.ready(build());
  }

  ChartState _historyState(ListeningHistory history) {
    if (history.plays.isNotEmpty) {
      return ChartState.ready(build());
    }
    // Without the user, it waits for one, unless loading the user failed.
    final bool loading =
        !history.isLoaded ||
        history.isRefreshing ||
        (!history.hasUser && history.error == null);
    if (loading) {
      return ChartState.loading;
    }
    final Object? error = history.error;
    if (error != null) {
      return ChartState.failed(
        error is HistoryUserUnavailable
            ? HistoryUserUnavailable.message
            : libraryErrorMessage(error) ?? defaultErrorMessage,
      );
    }
    return ChartState.ready(build());
  }

  @override
  void dispose() {
    _disposed = true;
    _midnight?.cancel();
    _history?.removeListener(_changed);
    for (final ChartInput input in _inputs) {
      input.list.removeListener(_changed);
    }
    super.dispose();
  }
}
