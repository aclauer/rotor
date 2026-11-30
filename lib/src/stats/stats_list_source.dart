import 'package:flutter/foundation.dart';

import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_auth.dart';
import 'package:rotor/src/spotify/spotify_library.dart';

/// A [ListSource] that loads a Spotify list a page at a time, as far as the
/// list screen asks, and turns each item into a row with [toItem].
///
/// It follows the `ListSource` rules: a failed page keeps the rows before
/// it, and the next [request] for more rows tries again. The error message
/// comes from the Spotify exception. A login that ended calls [onLoginLost],
/// so the menus can switch to logged out.
class SpotifyPageListSource<T> extends ChangeNotifier implements ListSource {
  SpotifyPageListSource({
    required this._first,
    required this._toItem,
    this.onLoginLost,
  });

  final Future<SpotifyPage<T>> Function() _first;
  final ListItem Function(T item) _toItem;

  /// Called when loading failed because the app isn't logged in any more.
  final VoidCallback? onLoginLost;

  ListRows _value = ListRows.loading;
  SpotifyPage<T>? _last;
  bool _loading = false;
  bool _disposed = false;

  @override
  ListRows get value => _value;

  @override
  void request(int count) {
    if (_disposed || _loading) {
      return;
    }
    final SpotifyPage<T>? last = _last;
    if (last == null) {
      _load(_first);
    } else if (_value.items.length < count && last.hasNext) {
      _load(last.next);
    }
  }

  Future<void> _load(Future<SpotifyPage<T>> Function() load) async {
    _loading = true;
    if (_value.error != null || !_value.isLoading) {
      _set(ListRows(items: _value.items, isLoading: true));
    }
    try {
      final SpotifyPage<T> page = await load();
      if (_disposed) {
        return;
      }
      _last = page;
      _loading = false;
      _set(
        ListRows(
          items: <ListItem>[..._value.items, ...page.items.map(_toItem)],
          isLoading: page.hasNext,
        ),
      );
    } on Exception catch (error) {
      if (_disposed) {
        return;
      }
      _loading = false;
      final String? message = switch (error) {
        SpotifyApiException(:final String message) => message,
        SpotifyAuthException(:final String message) => message,
        _ => null,
      };
      _set(ListRows(items: _value.items, error: error, errorMessage: message));
      if (error is SpotifyNotLoggedIn || error is SpotifySessionExpired) {
        onLoginLost?.call();
      }
    }
  }

  void _set(ListRows rows) {
    _value = rows;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// A short time since [time] for a list row: "Now" under a minute, then
/// "5m ago", "2h ago", "3d ago" and "2w ago".
String timeAgo(DateTime time, DateTime now) {
  final Duration age = now.difference(time);
  if (age.inMinutes < 1) {
    return 'Now';
  }
  if (age.inHours < 1) {
    return '${age.inMinutes}m ago';
  }
  if (age.inDays < 1) {
    return '${age.inHours}h ago';
  }
  if (age.inDays < 7) {
    return '${age.inDays}d ago';
  }
  return '${age.inDays ~/ 7}w ago';
}
