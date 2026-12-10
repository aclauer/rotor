import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';

/// Settings → Speakers: the Spotify Connect devices, with a check on the
/// one playing now. Selecting another moves playback there.
abstract final class SpeakersMenu {
  /// The screen's title, and its row in Settings.
  static const String title = 'Speakers';

  /// Shown when Spotify lists no devices.
  static const String noSpeakersMessage =
      "No speakers found. Speakers that are asleep or closed don't appear.";

  /// The detail text of a device that playback can't be moved to.
  static const String unavailableDetail = 'Unavailable';

  /// Shown when Spotify answers that a device needs Premium.
  static const String premiumMessage =
      'Choosing a speaker needs Spotify Premium.';

  /// Shown when Spotify can't find the device.
  static const String notFoundMessage = "That speaker isn't available now.";

  /// The Speakers list, behind the login like the Spotify menus. A new
  /// list loads each time the screen opens.
  static ListSource speakers(BuildContext context) => SpotifyMenus.loginGate(
    context,
    (RotorSpotify spotify) =>
        SpeakersSource(spotify.devices, onError: spotify.loadFailed),
  );

  /// The message the list shows for [error].
  static String? errorMessage(Object error) => switch (error) {
    SpotifyPremiumRequired() => premiumMessage,
    SpotifyApiNotFound() => notFoundMessage,
    _ => libraryErrorMessage(error),
  };
}

/// A [ListSource] of the user's Spotify Connect devices.
///
/// It loads the devices when it's made. Selecting a device that can take
/// playback moves playback there, playing if something was playing, and
/// then moves the check to it. While a load or a move runs, the list shows
/// "Loading…" and other selections are ignored.
///
/// When loading or moving fails, the rows stay with the error below them,
/// and the screen's retry loads the devices again.
class SpeakersSource extends ChangeNotifier implements ListSource {
  SpeakersSource(this.devices, {this.onError}) {
    unawaited(_load());
  }

  final SpotifyDevices devices;

  /// Told about each failed request.
  final void Function(Object error)? onError;

  List<SpotifyDevice> _devices = const <SpotifyDevice>[];
  bool _loaded = false;
  bool _busy = false;
  Object? _error;
  bool _disposed = false;
  ListRows _value = ListRows.loading;

  @override
  ListRows get value => _value;

  /// The devices shown now.
  @visibleForTesting
  List<SpotifyDevice> get shown => _devices;

  @override
  void request(int count) {
    if (_error != null && !_busy) {
      unawaited(_load());
    }
  }

  Future<void> _load() => _run(() async {
    _devices = List<SpotifyDevice>.unmodifiable(await devices.devices());
    _loaded = true;
  });

  Future<void> _select(SpotifyDevice device) async {
    final String? id = device.id;
    if (_busy || id == null || !device.canTransfer || device.isActive) {
      return;
    }
    await _run(() async {
      final bool playing = await devices.isPlaying();
      await devices.transfer(id, play: playing);
      _devices = List<SpotifyDevice>.unmodifiable(
        _devices.map((SpotifyDevice d) => d.copyWith(isActive: d.id == id)),
      );
    });
  }

  /// Runs [task] as the one request in flight, then shows the result.
  Future<void> _run(Future<void> Function() task) async {
    _busy = true;
    _error = null;
    _update();
    try {
      await task();
    } on Object catch (error) {
      if (_disposed) {
        return;
      }
      _error = error;
      onError?.call(error);
    } finally {
      _busy = false;
      if (!_disposed) {
        _update();
      }
    }
  }

  void _update() {
    final Object? error = _error;
    final List<ListItem> items = <ListItem>[
      for (final SpotifyDevice device in _devices) _row(device),
    ];
    _value = ListRows(
      items: items,
      isLoading: error == null && (_busy || !_loaded),
      error: error,
      errorMessage: error == null ? null : SpeakersMenu.errorMessage(error),
      emptyMessage: SpeakersMenu.noSpeakersMessage,
    );
    notifyListeners();
  }

  ListItem _row(SpotifyDevice device) => ListItem(
    title: device.name,
    detail: device.canTransfer
        ? device.typeLabel
        : SpeakersMenu.unavailableDetail,
    checked: device.isActive,
    onSelect: device.canTransfer ? (_) => unawaited(_select(device)) : null,
  );

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
