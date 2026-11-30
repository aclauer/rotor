import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_library.dart';

/// One library list, loaded a page at a time and kept for the app session,
/// so going back to it doesn't load it again.
///
/// [request] loads pages until the list has at least the rows asked for.
/// Several screens can show the same list, such as Liked Songs and Songs.
///
/// After a failure, it ignores requests for [retryGap], so a list that fails
/// fast, such as on a phone that is offline, doesn't send Spotify a request
/// for every wheel step past its end.
class CachedList<T> extends ChangeNotifier {
  CachedList(
    this._loadFirst, {
    this.onError,
    this.retryGap = defaultRetryGap,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// How long requests are ignored after a failure, by default.
  static const Duration defaultRetryGap = Duration(seconds: 2);

  final Future<SpotifyPage<T>> Function() _loadFirst;

  /// How long requests are ignored after a failure.
  final Duration retryGap;

  final DateTime Function() _clock;
  DateTime? _failedAt;

  /// Called with each loading error, such as a login that ended.
  final void Function(Object error)? onError;

  final List<T> _items = <T>[];
  SpotifyPage<T>? _last;
  bool _started = false;
  bool _loading = false;
  int _wanted = 0;
  Object? _error;

  /// The items loaded so far, in Spotify's order.
  List<T> get items => UnmodifiableListView<T>(_items);

  /// Whether [request] was ever called.
  bool get isStarted => _started;

  /// Whether a page is loading.
  bool get isLoading => _loading;

  /// Whether every page is loaded.
  bool get isComplete => _last != null && !_last!.hasNext;

  /// Why loading stopped, or null.
  Object? get error => _error;

  /// Whether [error] can't go away by trying again: a playlist Spotify
  /// won't share, or something Spotify can't find.
  bool get isErrorPermanent => isPermanent(_error);

  /// Whether [error] can't go away by trying again.
  static bool isPermanent(Object? error) =>
      error is SpotifyPlaylistNotReadable || error is SpotifyApiNotFound;

  /// Loads pages until there are at least [count] items or no more pages.
  /// While loading, a larger [count] extends what is loaded. After an error,
  /// tries again unless the error [isErrorPermanent] or it failed less than
  /// [retryGap] ago.
  void request(int count) {
    _started = true;
    if (count > _wanted) {
      _wanted = count;
    }
    if (_loading || isComplete || isErrorPermanent || _items.length >= count) {
      return;
    }
    final DateTime? failedAt = _failedAt;
    if (_error != null &&
        failedAt != null &&
        _clock().difference(failedAt) < retryGap) {
      return;
    }
    _load();
  }

  Future<void> _load() async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      while (true) {
        final SpotifyPage<T>? last = _last;
        final SpotifyPage<T> page = last == null
            ? await _loadFirst()
            : await last.next();
        _items.addAll(page.items);
        _last = page;
        if (!page.hasNext || _items.length >= _wanted) {
          break;
        }
        // Show each page as it arrives.
        notifyListeners();
      }
    } on Object catch (error) {
      _error = error;
      _failedAt = _clock();
      onError?.call(error);
    } finally {
      _loading = false;
    }
    notifyListeners();
  }
}

/// The library lists loaded in this app session, by key.
///
/// [clear] forgets them all, for when the login changes.
class LibraryCache {
  LibraryCache({
    this.retryGap = CachedList.defaultRetryGap,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// How long each list ignores requests after a failure.
  final Duration retryGap;

  final DateTime Function() _clock;

  final Map<String, CachedList<Object?>> _lists =
      <String, CachedList<Object?>>{};

  /// The list for [key], made with [load] the first time it's asked for.
  CachedList<T> list<T>(
    String key,
    Future<SpotifyPage<T>> Function() load, {
    void Function(Object error)? onError,
  }) {
    final CachedList<Object?>? cached = _lists[key];
    if (cached is CachedList<T>) {
      return cached;
    }
    final CachedList<T> list = CachedList<T>(
      load,
      onError: onError,
      retryGap: retryGap,
      clock: _clock,
    );
    _lists[key] = list;
    return list;
  }

  /// How many lists are kept, for tests.
  int get length => _lists.length;

  /// Forgets every list. Screens still showing one keep it until they
  /// close.
  void clear() => _lists.clear();
}
