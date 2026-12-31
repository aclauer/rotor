import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/spotify_account.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/settings/rotor_settings.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';

/// Shown when a playlist's songs can't be listed: Spotify only shares the
/// songs of playlists the user owns or collaborates on.
const String unreadablePlaylistMessage =
    "Spotify doesn't share this playlist's songs.";

/// The message a list shows for a loading [error], or null for the list
/// screen's default.
String? libraryErrorMessage(Object error) => switch (error) {
  SpotifyPlaylistNotReadable() => unreadablePlaylistMessage,
  SpotifyApiException(:final String message) => message,
  SpotifyAuthException(:final String message) => message,
  _ => null,
};

/// A [ListSource] showing a [CachedList], one row per item made by [row].
///
/// Without [sort], rows show as pages load, and the screen's requests load
/// more pages. With [sort], the source loads every page first and then
/// shows them all in the order [sort] gives; until then, the list is
/// loading.
///
/// With [letterOf] too, the order is alphabetical: the rows carry each
/// item's letter ([ListRows.letters]).
///
/// When [remapOn] notifies, every row is made again, for rows that depend
/// on something else, such as the user's ID.
class CachedListSource<T> extends ChangeNotifier implements ListSource {
  CachedListSource(
    this.list,
    this.row, {
    this.sort,
    this.letterOf,
    this.remapOn,
    this.emptyMessage,
  }) {
    list.addListener(_changed);
    remapOn?.addListener(_remap);
    _value = _rows();
  }

  /// Makes every row again when it notifies.
  final Listenable? remapOn;

  /// What the list says once it has loaded with no rows, or null to show
  /// nothing.
  final String? emptyMessage;

  /// Asks a [CachedList] for every page.
  static const int everything = 0x7fffffff;

  final CachedList<T> list;

  /// Makes the row for one item.
  final ListItem Function(T item) row;

  /// The indexes of the items in the order to show them, or null for
  /// Spotify's order. See [sortedBy].
  final List<int> Function(List<T> items)? sort;

  /// The letter an item is filed under, for a [sort] that is alphabetical.
  final String Function(T item)? letterOf;

  final List<ListItem> _mapped = <ListItem>[];
  List<ListItem> _view = const <ListItem>[];
  List<String>? _letters;
  late ListRows _value;

  // The [CachedList.generation] the rows were made from.
  int _generation = 0;

  @override
  ListRows get value => _value;

  @override
  void request(int count) {
    list.request(sort == null ? count : everything);
    if (list.error != null && !list.isLoading && !list.isErrorPermanent) {
      // The list ignored the retry, as it failed moments ago. The list
      // screen retries once per rows value, so a new value with the same
      // rows lets a later turn try again. Listeners hear about it, so a
      // source wrapping this one, such as a [LoginGateSource], passes it on.
      // The screen doesn't request while there's an error, so this doesn't
      // loop.
      _value = _rows();
      notifyListeners();
    }
  }

  void _changed() {
    _value = _rows();
    notifyListeners();
  }

  void _remap() {
    _mapped.clear();
    _view = const <ListItem>[];
    _letters = null;
    _changed();
  }

  ListRows _rows() {
    if (list.generation != _generation) {
      // The list was loaded again: its items aren't the ones mapped.
      _generation = list.generation;
      _mapped.clear();
      _view = const <ListItem>[];
      _letters = null;
    }
    final List<ListItem> items = sort == null ? _inOrder() : _sorted();
    final Object? error = list.error;
    if (error != null && !list.isLoading) {
      return ListRows(
        items: items,
        error: error,
        errorMessage: libraryErrorMessage(error),
        canRetry: !list.isErrorPermanent,
        letters: _lettersFor(items),
      );
    }
    // A refresh loads in the background: the rows loaded before stay, and
    // only a list with more pages to come, or with no rows to show, says
    // it's loading.
    return ListRows(
      items: items,
      isLoading:
          (list.isLoading && (!list.isRefreshing || items.isEmpty)) ||
          !list.isComplete,
      emptyMessage: emptyMessage,
      letters: _lettersFor(items),
    );
  }

  List<String>? _lettersFor(List<ListItem> items) {
    final List<String>? letters = _letters;
    return letters != null && letters.length == items.length ? letters : null;
  }

  List<ListItem> _inOrder() {
    final List<T> items = list.items;
    if (items.length != _mapped.length) {
      // Lists only grow, so only the new items need rows.
      for (int i = _mapped.length; i < items.length; i++) {
        _mapped.add(row(items[i]));
      }
      _view = List<ListItem>.unmodifiable(_mapped);
    }
    return _view;
  }

  List<ListItem> _sorted() {
    if (!list.isComplete) {
      return const <ListItem>[];
    }
    if (_view.isEmpty && list.items.isNotEmpty) {
      final List<T> items = list.items;
      final List<int> order = sort!(items);
      _view = List<ListItem>.unmodifiable(order.map((int i) => row(items[i])));
      final String Function(T item)? letter = letterOf;
      _letters = letter == null
          ? null
          : List<String>.unmodifiable(order.map((int i) => letter(items[i])));
    }
    return _view;
  }

  @override
  void dispose() {
    list.removeListener(_changed);
    remapOn?.removeListener(_remap);
    super.dispose();
  }
}

/// A [CachedListSource.sort] that orders items by [compare]. Items that
/// compare equal keep Spotify's order.
List<int> Function(List<T> items) sortedBy<T>(int Function(T a, T b) compare) =>
    (List<T> items) =>
        List<int>.generate(items.length, (int i) => i)..sort((int a, int b) {
          final int byItem = compare(items[a], items[b]);
          return byItem != 0 ? byItem : a.compareTo(b);
        });

/// A [ListSource] for a list the user sorts in Settings → Sorting: the
/// source [build] makes for the list's current order.
///
/// When the order changes, the source is made again for the new order and
/// asked for as many rows as the old one, so an open list shows the new
/// order without reopening, from its first row ([ListRows.order]
/// changes). Without [settings], the list keeps its default
/// order.
class SettingSortedSource extends ChangeNotifier implements ListSource {
  SettingSortedSource({required this.list, required this.build, this.settings})
    : _sort = settings?.sortOf(list) ?? list.defaultSort {
    _inner = build(_sort)..addListener(_innerChanged);
    _value = _inner.value;
    settings?.addListener(_settingsChanged);
  }

  /// Which list this is.
  final SortedList list;

  /// Makes the source for one order.
  final ListSource Function(LibrarySort sort) build;

  /// Where the order is read from.
  final RotorSettings? settings;

  LibrarySort _sort;
  late ListSource _inner;
  late ListRows _value;
  int _requested = 0;
  int _order = 0;

  /// The order the rows are in.
  LibrarySort get sort => _sort;

  @override
  ListRows get value => _value;

  @override
  void request(int count) {
    _requested = math.max(_requested, count);
    _inner.request(count);
  }

  void _innerChanged() {
    _value = _inner.value.inOrder(_order);
    notifyListeners();
  }

  void _settingsChanged() {
    final LibrarySort sort = settings!.sortOf(list);
    if (sort == _sort) {
      return;
    }
    _sort = sort;
    _order++;
    _inner
      ..removeListener(_innerChanged)
      ..dispose();
    _inner = build(sort)..addListener(_innerChanged);
    _value = _inner.value.inOrder(_order);
    if (_requested > 0) {
      _inner.request(_requested);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    settings?.removeListener(_settingsChanged);
    _inner
      ..removeListener(_innerChanged)
      ..dispose();
    super.dispose();
  }
}

/// A [ListSource] that only shows [message], for a list that can't be
/// loaded and won't load by trying again.
class MessageListSource implements ListSource {
  MessageListSource(Object error, String message)
    : value = ListRows(error: error, errorMessage: message, canRetry: false);

  @override
  final ListRows value;

  @override
  void request(int count) {}

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}

  @override
  void dispose() {}
}

/// A [ListSource] whose rows depend on the Spotify login: [loggedOut]'s
/// rows while logged out, and [loggedIn]'s source while logged in.
///
/// The logged-in source is made when the login starts and disposed when it
/// ends, so a new login never shows the last one's rows. While logged out,
/// the [SpotifyAccount.error] of a failed login shows below the rows, and
/// "Loading…" while a login runs.
class LoginGateSource extends ChangeNotifier implements ListSource {
  LoginGateSource({
    required this.account,
    required this.loggedIn,
    required this.loggedOut,
  }) {
    account.addListener(_accountChanged);
    _accountChanged();
  }

  final SpotifyAccount account;

  /// Makes the source shown while logged in.
  final ListSource Function() loggedIn;

  /// The rows shown while logged out.
  final List<ListItem> Function() loggedOut;

  ListSource? _inner;
  int? _innerSession;
  int _requested = 0;
  late ListRows _value;

  @override
  ListRows get value => _value;

  @override
  void request(int count) {
    _requested = count;
    _inner?.request(count);
  }

  void _accountChanged() {
    final bool showInner = account.isLoggedIn;
    if (!showInner || _innerSession != account.session) {
      _disposeInner();
    }
    if (showInner && _inner == null) {
      final ListSource inner = loggedIn();
      _inner = inner;
      _innerSession = account.session;
      inner.addListener(_innerChanged);
      if (_requested > 0) {
        inner.request(_requested);
      }
    }
    _update();
  }

  void _innerChanged() => _update();

  void _update() {
    final ListSource? inner = _inner;
    if (inner != null) {
      _value = inner.value;
    } else if (account.state == SpotifyLoginState.checking) {
      _value = ListRows.loading;
    } else {
      final String? error = account.isBusy ? null : account.error;
      _value = ListRows(
        items: loggedOut(),
        isLoading: account.isBusy,
        error: error,
        errorMessage: error,
      );
    }
    notifyListeners();
  }

  void _disposeInner() {
    final ListSource? inner = _inner;
    if (inner != null) {
      inner
        ..removeListener(_innerChanged)
        ..dispose();
      _inner = null;
      _innerSession = null;
    }
  }

  @override
  void dispose() {
    account.removeListener(_accountChanged);
    _disposeInner();
    super.dispose();
  }
}

/// A [ListSource] whose rows are made from the [account] by [rows], again
/// on every change. A request loads a missing profile.
class AccountListSource extends ChangeNotifier implements ListSource {
  AccountListSource({required this.account, required this.rows})
    : _value = rows(account) {
    account.addListener(_changed);
  }

  final SpotifyAccount account;

  /// The rows for the account as it is now.
  final ListRows Function(SpotifyAccount account) rows;

  ListRows _value;

  @override
  ListRows get value => _value;

  @override
  void request(int count) {
    if (account.isLoggedIn && account.profile == null) {
      unawaited(account.loadProfile());
    }
  }

  void _changed() {
    _value = rows(account);
    notifyListeners();
  }

  @override
  void dispose() {
    account.removeListener(_changed);
    super.dispose();
  }
}
