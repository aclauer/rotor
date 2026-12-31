import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/library_sources.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/spotify/spotify_api_exception.dart';
import 'package:rotor/src/spotify/spotify_devices.dart';

/// Settings → Speakers: the Spotify Connect devices, with a check on the
/// one playing now. Selecting another moves playback there.
///
/// With no device playing, a [noneTitle] row comes first, checked, so the
/// list opens with the highlight on it, as a choice list opens on its
/// choice, and a press right away moves nothing.
abstract final class SpeakersMenu {
  /// The screen's title, and its row in Settings.
  static const String title = 'Speakers';

  /// The first row while no device plays: checked then, and selecting it
  /// does nothing.
  static const String noneTitle = 'None';

  /// Shown when Spotify lists no devices.
  static const String noSpeakersMessage =
      "No speakers found. Speakers that are asleep or closed don't appear.";

  /// The detail text of a device that playback can't be moved to.
  static const String unavailableDetail = 'Unavailable';

  /// Shown when Spotify answers that a device needs Premium.
  static const String premiumMessage =
      'Choosing a speaker needs Spotify Premium.';

  /// Shown where Spotify Connect devices aren't set up.
  static const String unavailableMessage = "Speakers aren't available.";

  /// Shown when Spotify can't find the device.
  static const String notFoundMessage = "That speaker isn't available now.";

  /// How long after a move the list keeps the check on the device playback
  /// moved to, since Spotify reports the new active device late.
  static const Duration transferGrace = Duration(seconds: 10);

  static final Expando<RecentTransfer> _recent = Expando<RecentTransfer>();

  /// The Speakers list, behind the login like the Spotify menus. A new
  /// list loads each time the screen opens.
  static ListSource speakers(BuildContext context) => SpotifyMenus.loginGate(
    context,
    (RotorSpotify spotify) => switch (spotify.devices) {
      final SpotifyDevices devices => SpeakersSource(
        devices,
        onError: spotify.loadFailed,
        recent: _recent[spotify] ??= RecentTransfer(clock: spotify.clock),
        clock: spotify.clock,
      ),
      null => MessageListSource(
        StateError(unavailableMessage),
        unavailableMessage,
      ),
    },
  );

  /// The message the list shows for [error].
  static String? errorMessage(Object error) => switch (error) {
    SpotifyPremiumRequired() => premiumMessage,
    SpotifyApiNotFound() => notFoundMessage,
    _ => libraryErrorMessage(error),
  };
}

/// The device playback last moved to, and when, shared by every Speakers
/// list of one Spotify login.
class RecentTransfer {
  RecentTransfer({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  String? _deviceId;
  DateTime? _at;

  /// Records a move to [deviceId] now.
  void record(String deviceId) {
    _deviceId = deviceId;
    _at = _clock();
  }

  /// The device playback moved to within [SpeakersMenu.transferGrace], or
  /// null.
  String? get deviceId {
    final DateTime? at = _at;
    if (at == null || _clock().difference(at) >= SpeakersMenu.transferGrace) {
      return null;
    }
    return _deviceId;
  }
}

/// A [ListSource] of the user's Spotify Connect devices.
///
/// It loads the devices when it's made. Selecting a device that can take
/// playback moves playback there, playing if something was playing, and
/// then moves the check to it. While a load or a move runs, the list shows
/// "Loading…" and other selections are ignored.
///
/// For a short while after a move, a load keeps the check on the device
/// playback moved to, if it's listed, since Spotify reports the new active
/// device late.
///
/// When a load finds devices but none active, the list starts with a
/// checked [SpeakersMenu.noneTitle] row, so the highlight opens on a row
/// that moves nothing. Once shown, the row stays for the life of the list,
/// unchecked after a move, so the rows below it don't shift under the
/// highlight.
///
/// When loading or moving fails, the rows stay with the error below them,
/// and the screen's retry loads the devices again, but not until
/// [CachedList.waitAfter] the failure, as for other lists.
class SpeakersSource extends ChangeNotifier implements ListSource {
  SpeakersSource(
    this.devices, {
    this.onError,
    RecentTransfer? recent,
    DateTime Function()? clock,
  }) : recent = recent ?? RecentTransfer(),
       _clock = clock ?? DateTime.now {
    unawaited(_load());
  }

  final SpotifyDevices devices;

  /// The last move, shared with the lists opened after this one.
  final RecentTransfer recent;

  /// Told about each failed request.
  final void Function(Object error)? onError;

  List<SpotifyDevice> _devices = const <SpotifyDevice>[];
  bool _offersNone = false;
  bool _loaded = false;
  bool _busy = false;
  Object? _error;
  DateTime? _failedAt;
  final DateTime Function() _clock;
  bool _disposed = false;
  ListRows _value = ListRows.loading;

  @override
  ListRows get value => _value;

  /// The devices shown now.
  @visibleForTesting
  List<SpotifyDevice> get shown => _devices;

  @override
  void request(int count) {
    final Object? error = _error;
    final DateTime? failedAt = _failedAt;
    if (error == null || failedAt == null || _busy) {
      return;
    }
    if (_clock().difference(failedAt) >= CachedList.waitAfter(error)) {
      unawaited(_load());
    } else {
      // Ignored for now: a new value lets a later turn try again.
      _update();
    }
  }

  Future<void> _load() => _run(() async {
    _devices = _withActive(await devices.devices(), recent.deviceId);
    _offersNone =
        _offersNone ||
        (_devices.isNotEmpty && !_devices.any((SpotifyDevice d) => d.isActive));
    _loaded = true;
  });

  /// [list] with the check on [activeId], when that device is listed.
  static List<SpotifyDevice> _withActive(
    List<SpotifyDevice> list,
    String? activeId,
  ) {
    if (activeId == null || !list.any((SpotifyDevice d) => d.id == activeId)) {
      return List<SpotifyDevice>.unmodifiable(list);
    }
    return List<SpotifyDevice>.unmodifiable(
      list.map((SpotifyDevice d) => d.copyWith(isActive: d.id == activeId)),
    );
  }

  Future<void> _select(SpotifyDevice device) async {
    final String? id = device.id;
    if (_busy || id == null || !device.canTransfer || device.isActive) {
      return;
    }
    await _run(() async {
      final bool playing = await devices.isPlaying();
      await devices.transfer(id, play: playing);
      recent.record(id);
      _devices = _withActive(_devices, id);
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
      // Reported even after the screen closed, so a login that ended is
      // still noticed.
      onError?.call(error);
      if (!_disposed) {
        _error = error;
        _failedAt = _clock();
      }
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
      if (_offersNone)
        ListItem(
          title: SpeakersMenu.noneTitle,
          checked: !_devices.any((SpotifyDevice d) => d.isActive),
        ),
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
