import 'package:flutter/foundation.dart';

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
class ChartSource extends ChangeNotifier
    implements ValueListenable<ChartState> {
  ChartSource(List<ChartInput> inputs, this.build)
    : _inputs = List<ChartInput>.unmodifiable(inputs) {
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
      build = _never {
    _value = ChartState.failed(message);
  }

  static ChartData _never() => throw StateError('A failed chart has no data.');

  /// Shown for a loading error without a message of its own.
  static const String defaultErrorMessage = "Couldn't load this chart";

  final List<ChartInput> _inputs;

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

  @override
  void dispose() {
    _disposed = true;
    for (final ChartInput input in _inputs) {
      input.list.removeListener(_changed);
    }
    super.dispose();
  }
}
