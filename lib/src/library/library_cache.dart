import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_library.dart';

/// One library list, loaded a page at a time and kept for the app session,
/// so going back to it doesn't load it again.
///
/// [request] loads pages until the list has at least the rows asked for.
/// A list made with a `first` page Rotor already has, such as an album's
/// tracks sent with the saved albums, starts with it and loads only the
/// pages after it. Several screens can show the same list, such as Liked
/// Songs and Songs.
///
/// After a failure, it ignores requests for [retryGap], so a list that fails
/// fast, such as on a phone that is offline, doesn't send Spotify a request
/// for every wheel step past its end. After Spotify says the quota is used
/// up ([SpotifyQuotaExceeded]), it waits [quotaRetryGap] instead.
///
/// [refresh] loads it again from the start, after it changed in Spotify.
/// [confirm] does too, and keeps a change Spotify confirmed in the list
/// until Spotify's own answer shows it, or for [confirmedFor] at most.
class CachedList<T> extends ChangeNotifier {
  CachedList(
    this._loadFirst, {
    this.onError,
    this.retryGap = defaultRetryGap,
    this.quotaRetryGap = defaultQuotaRetryGap,
    this.idOf,
    SpotifyPage<T>? first,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    if (first != null) {
      _items.addAll(first.items);
      _last = first;
      _pageCount = 1;
      _skipped = first.skipped;
    }
  }

  /// How long requests are ignored after a failure, by default.
  static const Duration defaultRetryGap = Duration(seconds: 2);

  /// How long requests are ignored after [SpotifyQuotaExceeded], by
  /// default.
  static const Duration defaultQuotaRetryGap = Duration(seconds: 60);

  final Future<SpotifyPage<T>> Function() _loadFirst;

  /// What tells an item from the others, such as its Spotify URI, for a
  /// list that takes [confirm].
  final Object Function(T item)? idOf;

  /// How long a change from [confirm] counts at most. After that, Spotify's
  /// own list does, whatever it says.
  static const Duration confirmedFor = Duration(minutes: 3);

  // Changes Spotify confirmed that its own list may not show yet, by ID.
  final Map<Object, _ConfirmedChange<T>> _confirmed =
      <Object, _ConfirmedChange<T>>{};

  // The items Spotify listed since the last first page, by ID, while there
  // are changes.
  final Set<Object> _listed = <Object>{};

  // Whether a change that may have corrected the pages loading now is over,
  // so the list is out of date again once they're in.
  bool _outdated = false;

  /// How long requests are ignored after a failure.
  final Duration retryGap;

  /// How long requests are ignored after [SpotifyQuotaExceeded]: a quota
  /// isn't back in a moment, so trying every few seconds only uses it up.
  final Duration quotaRetryGap;

  final DateTime Function() _clock;
  DateTime? _failedAt;

  /// Called with each loading error, such as a login that ended.
  final void Function(Object error)? onError;

  final List<T> _items = <T>[];
  SpotifyPage<T>? _last;
  bool _started = false;
  bool _loading = false;
  int _wanted = 0;
  bool _cancelled = false;
  Object? _error;

  // Whether the items are out of date, so the next load starts over.
  bool _stale = false;

  // How many items a load after [refresh] gets at least, so a screen that
  // showed them keeps as many rows.
  int _refreshTarget = 0;

  // Counts loads, so a load that [refresh] replaced drops what it gets.
  int _loadId = 0;

  int _generation = 0;

  /// The items loaded so far, in Spotify's order.
  List<T> get items => UnmodifiableListView<T>(_items);

  /// Changes each time [refresh] replaces the items or [confirm] changes
  /// them. Until then, items are
  /// only ever added at the end, so a view of them only needs the new ones;
  /// after a change, it has to be made again.
  int get generation => _generation;

  /// Whether [request] was ever called.
  bool get isStarted => _started;

  /// Whether [refresh] made the items out of date and the next load starts
  /// over.
  bool get isStale => _stale;

  /// Whether a page is loading.
  bool get isLoading => _loading;

  /// Whether [refresh] is loading the list again in the background, while
  /// the items loaded before stay.
  bool get isRefreshing => _loading && _stale;

  /// Whether every page is loaded.
  bool get isComplete => _last != null && !_last!.hasNext;

  /// How many items the list has, or null before a page is loaded.
  ///
  /// Once every page is loaded, it's the items loaded. Before that, it's
  /// Spotify's count less the entries skipped so far, such as local files,
  /// so it only moves down as pages load and lands on the loaded count.
  /// Entries skipped on pages not loaded yet still count until they load.
  int? get total {
    final SpotifyPage<T>? last = _last;
    if (last == null) {
      return null;
    }
    if (isComplete) {
      return _items.length;
    }
    final int left = last.total - _skipped;
    return left < _items.length ? _items.length : left;
  }

  /// How many entries Spotify says the list has, skipped ones included, or
  /// null before a page is loaded.
  int? get listedTotal => _last?.total;

  // Entries Spotify listed that the pages loaded so far skipped.
  int _skipped = 0;

  /// Why loading stopped, or null.
  Object? get error => _error;

  /// Whether [error] can't go away by trying again: a playlist Spotify
  /// won't share, or something Spotify can't find.
  bool get isErrorPermanent => _cancelled || isPermanent(_error);

  /// Whether [error] can't go away by trying again.
  static bool isPermanent(Object? error) =>
      error is SpotifyPlaylistNotReadable || error is SpotifyApiNotFound;

  /// Loads pages until there are at least [count] items or no more pages.
  /// While loading, a larger [count] extends what is loaded. After an error,
  /// tries again unless the error [isErrorPermanent] or it failed less than
  /// [retryGapAfter] it ago.
  ///
  /// Loading stops early, before the next page, when nobody listens any
  /// more, such as when the user leaves Songs while it loads every page, or
  /// after [cancel]. A later request picks up where it stopped.
  ///
  /// With [maxPages], the load this starts stops after that many pages,
  /// even short of [count], so a caller that only wants a glimpse of a list
  /// whose pages may be mostly skipped sends a bounded number of requests.
  /// A request without it, made while such a load runs, lifts the limit.
  void request(int count, {int? maxPages}) {
    _started = true;
    if (_cancelled) {
      return;
    }
    if (_loading) {
      if (count > _wanted) {
        _wanted = count;
      }
      if (maxPages == null) {
        _pageLimit = null;
      }
      return;
    }
    _dropOldChanges();
    _pageLimit = maxPages;
    _wanted = _stale ? math.max(count, _refreshTarget) : count;
    if (!_stale && (isComplete || isErrorPermanent || _items.length >= count)) {
      return;
    }
    final DateTime? failedAt = _failedAt;
    final Object? error = _error;
    if (error != null &&
        failedAt != null &&
        _clock().difference(failedAt) < retryGapAfter(error)) {
      return;
    }
    _current = _load();
  }

  // How many pages the running load may still load, or null for no limit.
  int? _pageLimit;

  /// How many pages are loaded, counting a first page the list started
  /// with.
  int get pageCount => _pageCount;
  int _pageCount = 0;

  // The load running or last run, for [warm] to wait for.
  Future<void>? _current;

  /// Loads the first page ahead of time, so the list opens at once later,
  /// unless it was already asked for or has items. Completes when the page
  /// has loaded or failed, with whether it ended without a failure.
  ///
  /// It doesn't count as a request: [isStarted] stays false, and a failure
  /// is dropped after [onError] hears about it, so a screen opened later
  /// loads the list as usual instead of showing an error it didn't cause.
  /// A [request] made while it loads takes over, as for any load.
  ///
  /// While another load runs, such as a screen's, it waits for that load
  /// instead, so a caller warming several lists sends one request at a time.
  Future<bool> warm() async {
    if (_cancelled) {
      return false;
    }
    if (_loading) {
      await _current;
      return !_cancelled && _error == null;
    }
    if (_started || _last != null) {
      return true;
    }
    _wanted = 1;
    _pageLimit = null;
    await (_current = _load());
    return !_cancelled && _last != null;
  }

  /// Loads pages as [request] does until there are at least [count] items
  /// or no more pages, and completes then, for a caller that needs the
  /// items rather than a screen that shows them. Pages already loaded
  /// aren't asked for again, and a load already running is waited for.
  ///
  /// Throws the list's error when loading fails, or when it can't try
  /// again yet (see [retryGapAfter]) or at all ([isErrorPermanent]).
  Future<void> loadAtLeast(int count) async {
    while (_stale || (_items.length < count && !isComplete)) {
      final Future<void>? running = _loading ? _current : null;
      request(count);
      if (!_loading) {
        // The request was ignored: the list failed, or was cancelled.
        throw _error ?? const SpotifyNotLoggedIn();
      }
      await (running ?? _current);
      final Object? error = _error;
      if (error != null && !_loading) {
        throw error;
      }
    }
  }

  /// How long requests are ignored after [error]: [retryGap], or
  /// [quotaRetryGap] after [SpotifyQuotaExceeded], or longer when Spotify
  /// asked to wait longer.
  Duration retryGapAfter(Object error) =>
      waitAfter(error, retryGap: retryGap, quotaRetryGap: quotaRetryGap);

  /// The wait [retryGapAfter] describes, for any list that loads from
  /// Spotify.
  static Duration waitAfter(
    Object error, {
    Duration retryGap = defaultRetryGap,
    Duration quotaRetryGap = defaultQuotaRetryGap,
  }) {
    final (Duration gap, Duration? retryAfter) = switch (error) {
      SpotifyQuotaExceeded(:final Duration? retryAfter) => (
        quotaRetryGap,
        retryAfter,
      ),
      SpotifyRateLimited(:final Duration? retryAfter) => (retryGap, retryAfter),
      _ => (retryGap, null),
    };
    return retryAfter != null && retryAfter > gap ? retryAfter : gap;
  }

  /// Stops loading for good: a page on its way is dropped, and no more are
  /// asked for. For a list the cache has forgotten, such as after a logout,
  /// so it never loads with the next login. A screen still showing it gets
  /// a [SpotifyNotLoggedIn] error instead of "Loading…" or an earlier error,
  /// unless it already shows one about the login.
  void cancel() {
    if (_cancelled) {
      return;
    }
    _cancelled = true;
    _loading = false;
    // A list that failed as the login ended keeps its own message. Any other
    // error is out of date: trying again can't help any more.
    if (_error is! SpotifyAuthException || _error is SpotifyAuthFailed) {
      _error = const SpotifyNotLoggedIn();
    }
    notifyListeners();
  }

  /// Loads the list again from the start, for when it changed in Spotify,
  /// such as after a song was added to the library. A load already running
  /// is dropped. The items loaded so far stay until the new ones are in,
  /// as many as before or as many as asked for since, and then replace
  /// them at once, so a screen showing the list keeps its rows meanwhile.
  /// A list that no screen shows loads again when it's next asked for. A
  /// list that never loaded has nothing to refresh.
  void refresh() {
    if (_cancelled || (_last == null && !_loading && _items.isEmpty)) {
      return;
    }
    _stale = true;
    _refreshTarget = _items.length;
    _loadId++;
    _loading = false;
    _error = null;
    _failedAt = null;
    if (hasListeners) {
      _wanted = math.max(_wanted, _refreshTarget);
      _pageLimit = null;
      _current = _load();
    }
  }

  /// Whether the item with [id] is in the list, as last confirmed, or null
  /// once Spotify's own list agreed, after [confirmedFor], or without a
  /// confirmed change.
  bool? confirmed(Object id) {
    _dropOldChanges();
    return _confirmed[id]?.present;
  }

  /// Records that the item with [id] was added to the list, or removed from
  /// it, unless [present] is true, and loads the list again ([refresh]).
  ///
  /// The loaded items change at once. Spotify may go on answering with the
  /// list from before for a while, so what loads is corrected too, until
  /// Spotify's own list agrees, or for [confirmedFor] at most: the item may
  /// have changed again elsewhere. Meanwhile the list counts as out of date
  /// each time a screen opens it. An added [item] shows first until Spotify
  /// lists it; without one, it shows only then.
  ///
  /// It does nothing on a list that was cancelled, such as by a new login.
  void confirm(Object id, {required bool present, T? item}) {
    final Object Function(T item)? idOf = this.idOf;
    if (_cancelled || idOf == null) {
      return;
    }
    final int index = present
        ? -1
        : _items.indexWhere((T other) => idOf(other) == id);
    _confirmed.remove(id);
    _confirmed[id] = _ConfirmedChange<T>(
      present: present,
      item: item,
      until: _clock().add(confirmedFor),
      next: index >= 0 && index + 1 < _items.length
          ? idOf(_items[index + 1])
          : null,
    );
    if (_last != null) {
      if (index >= 0) {
        _items.removeAt(index);
      }
      if (_putFirst(_items) || index >= 0) {
        _generation++;
      }
    }
    refresh();
  }

  /// Forgets the changes older than [confirmedFor]. The items may still be
  /// corrected by them, so the list is out of date then.
  void _dropOldChanges() {
    final int before = _confirmed.length;
    final DateTime now = _clock();
    _confirmed.removeWhere(
      (Object id, _ConfirmedChange<T> change) => !now.isBefore(change.until),
    );
    if (_confirmed.length != before) {
      _markStale();
      if (_loading) {
        _outdated = true;
      }
    }
  }

  void _markStale() {
    if (_last != null && !_stale) {
      _stale = true;
      _refreshTarget = _items.length;
    }
  }

  /// A screen that opens a list with changes Spotify's list didn't show yet
  /// asks Spotify again.
  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners && _confirmed.isNotEmpty && !_loading) {
      _markStale();
    }
    super.addListener(listener);
  }

  /// Puts the confirmed new items missing from [items] first, and returns
  /// whether there were any.
  bool _putFirst(List<T> items) {
    bool changed = false;
    for (final MapEntry<Object, _ConfirmedChange<T>> entry
        in _confirmed.entries) {
      final T? item = entry.value.item;
      if (entry.value.present &&
          item != null &&
          !items.any((T other) => idOf!(other) == entry.key)) {
        items.insert(0, item);
        changed = true;
      }
    }
    return changed;
  }

  /// Adds [page]'s items to [loaded], corrected by the changes confirmed,
  /// and forgets the changes Spotify's list now shows. [first] is whether
  /// it's the list's first page.
  void _addPage(List<T> loaded, SpotifyPage<T> page, {required bool first}) {
    if (first) {
      _dropOldChanges();
      _outdated = false;
      _listed.clear();
    }
    if (_confirmed.isEmpty) {
      loaded.addAll(page.items);
      return;
    }
    for (final T item in page.items) {
      final Object id = idOf!(item);
      _listed.add(id);
      final bool? present = _confirmed[id]?.present;
      if (present == false) {
        continue;
      }
      if (present ?? false) {
        // Spotify's own item, in its own place, replaces the one put first.
        _confirmed.remove(id);
        final int before = loaded.length;
        loaded.removeWhere((T other) => idOf!(other) == id);
        if (loaded.length != before) {
          _generation++;
        }
      }
      loaded.add(item);
    }
    if (first) {
      _putFirst(loaded);
    }
    // A removed item is gone once Spotify listed the one after it, or the
    // whole list, without it.
    _confirmed.removeWhere(
      (Object id, _ConfirmedChange<T> change) =>
          !change.present &&
          !_listed.contains(id) &&
          (!page.hasNext || _listed.contains(change.next)),
    );
  }

  /// Whether [cancel] was called.
  bool get isCancelled => _cancelled;

  /// Whether anything listens to the list, such as a screen showing it.
  bool get isShown => hasListeners;

  Future<void> _load() async {
    final int id = ++_loadId;
    // After [refresh], the pages load into a new list, which replaces the
    // old items once it's done.
    final bool fresh = _stale;
    final List<T> loaded = fresh ? <T>[] : _items;
    int pages = fresh ? 0 : _pageCount;
    int skipped = fresh ? 0 : _skipped;
    SpotifyPage<T>? last = fresh ? null : _last;
    bool current() => !_cancelled && id == _loadId;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      while (true) {
        final SpotifyPage<T> page = last == null
            ? await _loadFirst()
            : await last.next();
        if (!current()) {
          return;
        }
        _addPage(loaded, page, first: last == null);
        last = page;
        pages++;
        skipped += page.skipped;
        if (!fresh) {
          _last = page;
          _pageCount = pages;
          _skipped = skipped;
        }
        final int? limit = _pageLimit;
        if (limit != null) {
          _pageLimit = limit - 1;
        }
        if (!page.hasNext ||
            loaded.length >= _wanted ||
            (limit != null && limit <= 1)) {
          break;
        }
        if (!fresh) {
          // Show each page as it arrives.
          notifyListeners();
        }
        if (!hasListeners) {
          // Nobody shows the list any more: stop before the next page,
          // until it's asked for again.
          _wanted = loaded.length;
          break;
        }
      }
      if (fresh) {
        _items
          ..clear()
          ..addAll(loaded);
        _last = last;
        _pageCount = pages;
        _skipped = skipped;
        _stale = _outdated;
        _refreshTarget = _items.length;
        _generation++;
      }
    } on Object catch (error) {
      if (current()) {
        // A failed [warm] that nobody asked for leaves no error behind.
        if (_started) {
          _error = error;
          _failedAt = _clock();
        }
        onError?.call(error);
      }
    } finally {
      if (current()) {
        _loading = false;
      }
    }
    if (current()) {
      notifyListeners();
    }
  }
}

/// A change to a [CachedList] that Spotify confirmed.
class _ConfirmedChange<T> {
  const _ConfirmedChange({
    required this.present,
    required this.until,
    this.item,
    this.next,
  });

  /// Whether the item was added, not removed.
  final bool present;

  /// The item, if known.
  final T? item;

  /// Until when the change counts over Spotify's list.
  final DateTime until;

  /// The ID of the item that came right after a removed one, or null when
  /// it wasn't known.
  final Object? next;
}

/// The library lists loaded in this app session, by key.
///
/// [clear] forgets them all, for when the login changes.
///
/// A key with a colon, such as `album:<id>`, names a detail list: the songs
/// of one album or playlist, an artist's albums, and so on. Those add up in
/// a long session, so the cache keeps only the [maxDetailLists] used most
/// recently, and forgets older ones that no screen shows and that aren't
/// loading. The main library lists, such as `playlists`, are always kept.
class LibraryCache {
  LibraryCache({
    this.retryGap = CachedList.defaultRetryGap,
    this.quotaRetryGap = CachedList.defaultQuotaRetryGap,
    this.maxDetailLists = defaultMaxDetailLists,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// How many detail lists are kept, by default.
  static const int defaultMaxDetailLists = 50;

  /// How long each list ignores requests after a failure.
  final Duration retryGap;

  /// How long each list ignores requests after [SpotifyQuotaExceeded].
  final Duration quotaRetryGap;

  /// How many detail lists are kept, besides the ones a screen shows.
  final int maxDetailLists;

  final DateTime Function() _clock;

  // In order of use, least recent first.
  final Map<String, CachedList<Object?>> _lists =
      <String, CachedList<Object?>>{};

  /// Whether [key] names a detail list, which may be forgotten.
  static bool isDetailKey(String key) => key.contains(':');

  /// The list for [key], made with [load] the first time it's asked for.
  /// A new list starts with [first], if given, and loads only the pages
  /// after it; a kept list ignores it.
  CachedList<T> list<T>(
    String key,
    Future<SpotifyPage<T>> Function() load, {
    void Function(Object error)? onError,
    SpotifyPage<T>? first,
    Object Function(T item)? idOf,
  }) {
    final CachedList<Object?>? cached = _lists.remove(key);
    if (cached is CachedList<T>) {
      // Now the most recently used.
      _lists[key] = cached;
      return cached;
    }
    final CachedList<T> list = CachedList<T>(
      load,
      onError: onError,
      retryGap: retryGap,
      quotaRetryGap: quotaRetryGap,
      first: first,
      idOf: idOf,
      clock: _clock,
    );
    _lists[key] = list;
    if (isDetailKey(key)) {
      _forgetOldDetails();
    }
    return list;
  }

  /// Forgets the least recently used detail lists that no screen shows,
  /// until at most [maxDetailLists] are kept. The newest is never forgotten,
  /// as it's about to be shown. Nor is a list still loading: it stays, so
  /// [clear] still cancels it and opening it again doesn't load it twice,
  /// and it goes on a later call once its page is in.
  void _forgetOldDetails() {
    final List<String> details = _lists.keys.where(isDetailKey).toList();
    int excess = details.length - maxDetailLists;
    for (final String key in details.take(details.length - 1)) {
      if (excess <= 0) {
        break;
      }
      final CachedList<Object?> list = _lists[key]!;
      if (!list.isShown && !list.isLoading) {
        _lists.remove(key);
        excess--;
      }
    }
  }

  /// The list for [key] if it's kept, or null, without making one.
  CachedList<T>? peek<T>(String key) => switch (_lists[key]) {
    final CachedList<T> list => list,
    _ => null,
  };

  /// Refreshes the list for [key], if it's kept, after it changed in
  /// Spotify. See [CachedList.refresh].
  void refresh(String key) => _lists[key]?.refresh();

  /// Whether the list for [key] is kept, for tests.
  @visibleForTesting
  bool contains(String key) => _lists.containsKey(key);

  // Lists made by [uncached], so [clear] stops them too. Weak, so a list is
  // freed once its screen closes.
  final List<WeakReference<CachedList<Object?>>> _uncached =
      <WeakReference<CachedList<Object?>>>[];

  /// A new list made with [load], like [list] but not kept: each call loads
  /// again, for a list that must always be current, such as Recently
  /// Played. [clear] still stops it.
  CachedList<T> uncached<T>(
    Future<SpotifyPage<T>> Function() load, {
    void Function(Object error)? onError,
  }) {
    final CachedList<T> list = CachedList<T>(
      load,
      onError: onError,
      retryGap: retryGap,
      quotaRetryGap: quotaRetryGap,
      clock: _clock,
    );
    _uncached
      ..removeWhere(
        (WeakReference<CachedList<Object?>> ref) => ref.target == null,
      )
      ..add(WeakReference<CachedList<Object?>>(list));
    return list;
  }

  /// How many lists are kept, for tests.
  int get length => _lists.length;

  /// Forgets every list and stops their loading, including [uncached]
  /// ones. Screens still showing one keep what it loaded until they close.
  void clear() {
    for (final CachedList<Object?> list in _lists.values) {
      list.cancel();
    }
    _lists.clear();
    for (final WeakReference<CachedList<Object?>> ref in _uncached) {
      ref.target?.cancel();
    }
    _uncached.clear();
  }
}
