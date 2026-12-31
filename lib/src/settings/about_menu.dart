import 'dart:async';

import 'package:flutter/services.dart' show appFlavor;
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:rotor/src/library/library_cache.dart';
import 'package:rotor/src/library/spotify_menus.dart';
import 'package:rotor/src/menu/list_item.dart';
import 'package:rotor/src/screens/clock_screen.dart';
import 'package:rotor/src/screens/screen_route.dart';
import 'package:rotor/src/settings/device_back.dart';
import 'package:rotor/src/settings/rotor_settings.dart';

/// Settings → About: what the library holds, and about this Rotor.
///
/// The rows are Songs, Albums, Artists, Playlists and Podcasts, with their
/// counts from the cached library lists, then Capacity, Version and Serial.
/// The center button on Serial shows the back of the device
/// ([DeviceBackScreen]).
abstract final class AboutMenu {
  /// The screen's title.
  static const String title = 'About';

  /// A count that isn't known: logged out, or the list failed to load.
  static const String unknown = '—';

  /// A count that is loading.
  static const String loading = 'Loading…';

  /// The Capacity row's detail: Spotify's catalog has no size limit.
  static const String capacity = '∞';

  /// The rows' titles, in order.
  static const List<String> titles = <String>[
    'Songs',
    'Albums',
    'Artists',
    'Playlists',
    'Podcasts',
    'Capacity',
    'Version',
    'Serial',
  ];

  /// The settings being tried out, opened by holding the center button on
  /// Version. Only in Rotor Dev: null in Rotor.
  static ListSpec? get experiments => appFlavor == 'dev'
      ? const ListSpec(
          title: 'Experiments',
          items: <ListItem>[
            ListItem(title: 'Pause to Skip', toggles: BoolSetting.pausesToSkip),
          ],
        )
      : null;

  static void _openExperiments(BuildContext context) {
    final ListSpec? experiments = AboutMenu.experiments;
    if (experiments != null) {
      unawaited(Navigator.of(context).push(ScreenRoute<void>(experiments)));
    }
  }

  /// Reads the app's version. Tests replace it.
  @visibleForTesting
  static Future<String> Function() readVersion = _platformVersion;

  static Future<String> _platformVersion() async {
    final PackageInfo info = await PackageInfo.fromPlatform();
    return info.buildNumber.isEmpty
        ? info.version
        : '${info.version} (${info.buildNumber})';
  }

  /// The source of Settings → About.
  static ListSource about(BuildContext context) => AboutSource(
    spotify: SpotifyScope.maybeOf(context),
    settings: RotorSettings.maybeRead(context),
    locale: clockLocale(WidgetsBinding.instance.platformDispatcher.locale),
  );
}

/// The rows of Settings → About. They change as the library lists load and
/// once the version is read.
class AboutSource extends ChangeNotifier implements ListSource {
  AboutSource({
    required this._spotify,
    required this._settings,
    required String locale,
  }) : _numbers = NumberFormat.decimalPattern(locale) {
    final RotorSpotify? spotify = _spotify;
    if (spotify != null) {
      spotify.account.addListener(_accountChanged);
      _accountChanged();
    }
    unawaited(_loadVersion());
    _rebuild();
  }

  final RotorSpotify? _spotify;
  final RotorSettings? _settings;
  final NumberFormat _numbers;

  List<CachedList<Object?>> _lists = const <CachedList<Object?>>[];
  final Set<CachedList<Object?>> _failed = <CachedList<Object?>>{};
  String? _version;
  bool _versionFailed = false;
  bool _disposed = false;

  @override
  ListRows get value => _value;
  ListRows _value = const ListRows();

  @override
  void request(int count) {}

  // The lists, in the order of the rows. The cache keeps them for the
  // session, so these are the ones the menus show.
  List<CachedList<Object?>> _listsOf(RotorSpotify spotify) =>
      <CachedList<Object?>>[
        spotify.savedTracks,
        spotify.savedAlbums,
        spotify.followedArtists,
        spotify.playlists,
        spotify.savedShows,
      ];

  void _accountChanged() {
    for (final CachedList<Object?> list in _lists) {
      list.removeListener(_rebuild);
    }
    final RotorSpotify spotify = _spotify!;
    _failed.clear();
    _lists = spotify.account.isLoggedIn
        ? _listsOf(spotify)
        : const <CachedList<Object?>>[];
    for (final CachedList<Object?> list in _lists) {
      list.addListener(_rebuild);
    }
    unawaited(_warm(_lists));
    _rebuild();
  }

  // Loads the first page of each list not loaded yet, one at a time, for
  // its count.
  Future<void> _warm(List<CachedList<Object?>> lists) async {
    for (final CachedList<Object?> list in lists) {
      if (_disposed || !identical(lists, _lists)) {
        return;
      }
      if (!await list.warm()) {
        _failed.add(list);
        _rebuild();
      }
    }
  }

  Future<void> _loadVersion() async {
    try {
      _version = await AboutMenu.readVersion();
    } on Object {
      _versionFailed = true;
    }
    if (!_disposed) {
      _rebuild();
    }
  }

  String _count(int index) {
    if (index >= _lists.length) {
      return AboutMenu.unknown;
    }
    final CachedList<Object?> list = _lists[index];
    final int? total = list.total;
    if (total != null) {
      return _numbers.format(total);
    }
    if (list.error != null || (_failed.contains(list) && !list.isLoading)) {
      return AboutMenu.unknown;
    }
    return AboutMenu.loading;
  }

  void _rebuild() {
    if (_disposed) {
      return;
    }
    final String version =
        _version ?? (_versionFailed ? AboutMenu.unknown : AboutMenu.loading);
    final String serial = _settings?.ensureSerialNumber() ?? AboutMenu.unknown;
    _value = ListRows(
      items: <ListItem>[
        for (int i = 0; i < 5; i++)
          ListItem(title: AboutMenu.titles[i], detail: _count(i)),
        const ListItem(
          title: 'Capacity',
          detail: AboutMenu.capacity,
          spokenDetail: 'Unlimited',
        ),
        ListItem(
          title: 'Version',
          detail: version,
          onHold: AboutMenu.experiments == null
              ? null
              : AboutMenu._openExperiments,
        ),
        ListItem(
          title: 'Serial',
          detail: serial,
          onSelect: DeviceBackScreen.open,
          // It opens the back of the device, so it reads as a row that
          // opens a screen.
          showsChevron: true,
        ),
      ],
    );
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _spotify?.account.removeListener(_accountChanged);
    for (final CachedList<Object?> list in _lists) {
      list.removeListener(_rebuild);
    }
    super.dispose();
  }
}
