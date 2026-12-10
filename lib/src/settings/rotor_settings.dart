import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:rotor/src/settings/settings_store.dart';

/// An on/off setting.
enum BoolSetting {
  /// A haptic tick on each wheel step that moves.
  haptics(key: 'haptics', defaultValue: true),

  /// A click sound on each wheel step that moves.
  clickSound(key: 'click_sound', defaultValue: true),

  /// Keeping Rotor running in the background while Spotify plays, so the
  /// Live Activity stays current. Its play/pause and next buttons need it:
  /// with it off they're hidden, and a tap on the activity opens Rotor. See
  /// `BackgroundKeepalive`.
  keepalive(key: 'background_keepalive', defaultValue: true),

  /// Bigger text on the screen: list rows and the title bar, and the
  /// theme's Now Playing text. See `RotorTheme.largeText`.
  largeText(key: 'large_text', defaultValue: false);

  const BoolSetting({required this.key, required this.defaultValue});

  /// The key the value is saved under.
  final String key;

  /// The value until the user changes it.
  final bool defaultValue;

  /// Every setting's key, for opening the store.
  static Set<String> get keys => <String>{
    for (final BoolSetting setting in values) setting.key,
  };
}

/// A way to order a library list.
enum LibrarySort {
  /// By name, A to Z.
  title(value: 'title', label: 'Title'),

  /// By when the item was saved to the library, newest first.
  dateAdded(value: 'date_added', label: 'Date Added'),

  /// By release date, newest first.
  releaseDate(value: 'release_date', label: 'Release Date'),

  /// By artist, A to Z.
  artist(value: 'artist', label: 'Artist'),

  /// By publisher, A to Z.
  publisher(value: 'publisher', label: 'Publisher');

  const LibrarySort({required this.value, required this.label});

  /// What's saved for this order.
  final String value;

  /// The name shown in Settings → Sorting.
  final String label;
}

/// A setting with one of a set of values, which a row can show as its
/// detail text, such as Settings → Sorting → Songs showing "Title".
abstract interface class ShownSetting {
  /// The current value's name, as shown in the row.
  String labelIn(RotorSettings settings);
}

/// One value of a setting with a set of choices. A choice list has one row
/// per value; the current one shows a check mark, and the center button
/// makes the highlighted one current.
abstract interface class SettingChoice {
  /// Whether this is the setting's current value.
  bool isChosenIn(RotorSettings settings);

  /// Makes this the setting's current value.
  void chooseIn(RotorSettings settings);
}

/// A library list whose order the user chooses in Settings → Sorting.
enum SortedList implements ShownSetting {
  /// Music → Songs.
  songs(
    key: 'sort_songs',
    title: 'Songs',
    options: <LibrarySort>[
      LibrarySort.title,
      LibrarySort.dateAdded,
      LibrarySort.releaseDate,
      LibrarySort.artist,
    ],
    defaultSort: LibrarySort.title,
  ),

  /// Music → Albums.
  albums(
    key: 'sort_albums',
    title: 'Albums',
    options: <LibrarySort>[
      LibrarySort.title,
      LibrarySort.dateAdded,
      LibrarySort.releaseDate,
      LibrarySort.artist,
    ],
    defaultSort: LibrarySort.dateAdded,
  ),

  /// Podcasts.
  podcasts(
    key: 'sort_podcasts',
    title: 'Podcasts',
    options: <LibrarySort>[
      LibrarySort.title,
      LibrarySort.dateAdded,
      LibrarySort.publisher,
    ],
    defaultSort: LibrarySort.dateAdded,
  );

  const SortedList({
    required this.key,
    required this.title,
    required this.options,
    required this.defaultSort,
  });

  /// The key the order is saved under.
  final String key;

  /// The list's name, as in its row in Settings → Sorting.
  final String title;

  /// The orders the list can be shown in, in the order they're offered.
  final List<LibrarySort> options;

  /// The order until the user changes it.
  final LibrarySort defaultSort;

  /// Every list's key, for opening the store.
  static Set<String> get keys => <String>{
    for (final SortedList list in values) list.key,
  };

  @override
  String labelIn(RotorSettings settings) => settings.sortOf(this).label;
}

/// One choice in Settings → Sorting: showing [list] in [sort] order.
@immutable
class SortChoice implements SettingChoice {
  const SortChoice(this.list, this.sort);

  final SortedList list;
  final LibrarySort sort;

  @override
  bool isChosenIn(RotorSettings settings) => settings.sortOf(list) == sort;

  @override
  void chooseIn(RotorSettings settings) => settings.setSort(list, sort);

  @override
  bool operator ==(Object other) =>
      other is SortChoice && other.list == list && other.sort == sort;

  @override
  int get hashCode => Object.hash(list, sort);
}

/// How fast podcast episodes play, chosen in Settings → Podcasts → Speed.
/// It applies to episodes only: songs always play at their own speed.
enum PodcastSpeed implements SettingChoice {
  half(0.5, '0.5×'),
  slow(0.8, '0.8×'),
  normal(1, '1×'),
  brisk(1.2, '1.2×'),
  fast(1.5, '1.5×'),
  twice(2, '2×');

  const PodcastSpeed(this.value, this.label);

  /// The playback rate, where 1 is normal speed.
  final double value;

  /// The name shown in the menu.
  final String label;

  /// The key the speed is saved under.
  static const String key = 'podcast_speed';

  /// What's saved for this speed: its rate, such as `1.5`.
  String get saved => value.toString();

  /// The speed until the user changes it.
  static const PodcastSpeed defaultSpeed = normal;

  /// The setting itself, for a row that shows the current speed.
  static const ShownSetting setting = _PodcastSpeedSetting();

  @override
  bool isChosenIn(RotorSettings settings) => settings.podcastSpeed == this;

  @override
  void chooseIn(RotorSettings settings) => settings.setPodcastSpeed(this);
}

final class _PodcastSpeedSetting implements ShownSetting {
  const _PodcastSpeedSetting();

  @override
  String labelIn(RotorSettings settings) => settings.podcastSpeed.label;
}

/// The user's settings.
///
/// Reads come from the [SettingsStore], or a setting's default when nothing
/// was saved. Changes notify listeners at once and save in the background.
class RotorSettings extends ChangeNotifier {
  RotorSettings(this._store);

  /// Settings kept in memory only, all at their defaults.
  RotorSettings.inMemory() : this(MemorySettingsStore());

  final SettingsStore _store;

  /// Every setting's key, for opening the store.
  static Set<String> get keys => <String>{
    ...BoolSetting.keys,
    ...SortedList.keys,
    PodcastSpeed.key,
  };

  // Values changed this launch, so a read never waits on a save.
  final Map<BoolSetting, bool> _changed = <BoolSetting, bool>{};
  final Map<SortedList, LibrarySort> _changedSorts =
      <SortedList, LibrarySort>{};
  PodcastSpeed? _changedSpeed;

  /// The settings from the closest [RotorSettingsScope] above [context], or
  /// null. Rebuilds [context] when a setting changes.
  static RotorSettings? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<RotorSettingsScope>()
      ?.notifier;

  /// Like [maybeOf], without rebuilding [context] on changes. For event
  /// handlers.
  static RotorSettings? maybeRead(BuildContext context) =>
      context.getInheritedWidgetOfExactType<RotorSettingsScope>()?.notifier;

  /// Whether [setting] is on.
  bool operator [](BoolSetting setting) =>
      _changed[setting] ?? _store.getBool(setting.key) ?? setting.defaultValue;

  /// Turns [setting] on or off.
  void set(BoolSetting setting, bool value) {
    if (this[setting] == value) {
      return;
    }
    _changed[setting] = value;
    unawaited(_save(setting.key, () => _store.setBool(setting.key, value)));
    notifyListeners();
  }

  /// Turns [setting] off if it's on, and on if it's off.
  void toggle(BoolSetting setting) => set(setting, !this[setting]);

  /// The order [list] is shown in. A saved order the list doesn't offer
  /// reads as its default.
  LibrarySort sortOf(SortedList list) {
    final LibrarySort? changed = _changedSorts[list];
    if (changed != null) {
      return changed;
    }
    final String? saved = _store.getString(list.key);
    for (final LibrarySort sort in list.options) {
      if (sort.value == saved) {
        return sort;
      }
    }
    return list.defaultSort;
  }

  /// Shows [list] in [sort] order, which must be one of its options.
  void setSort(SortedList list, LibrarySort sort) {
    assert(list.options.contains(sort), '${list.title} has no $sort order.');
    if (sortOf(list) == sort) {
      return;
    }
    _changedSorts[list] = sort;
    unawaited(_save(list.key, () => _store.setString(list.key, sort.value)));
    notifyListeners();
  }

  /// Whether [choice] is its setting's current value.
  bool isChosen(SettingChoice choice) => choice.isChosenIn(this);

  /// How fast podcast episodes play. A saved speed that isn't offered
  /// reads as the default.
  PodcastSpeed get podcastSpeed {
    final PodcastSpeed? changed = _changedSpeed;
    if (changed != null) {
      return changed;
    }
    final String? saved = _store.getString(PodcastSpeed.key);
    for (final PodcastSpeed speed in PodcastSpeed.values) {
      if (speed.saved == saved) {
        return speed;
      }
    }
    return PodcastSpeed.defaultSpeed;
  }

  /// Plays podcast episodes at [speed].
  void setPodcastSpeed(PodcastSpeed speed) {
    if (podcastSpeed == speed) {
      return;
    }
    _changedSpeed = speed;
    unawaited(
      _save(
        PodcastSpeed.key,
        () => _store.setString(PodcastSpeed.key, speed.saved),
      ),
    );
    notifyListeners();
  }

  Future<void> _save(String key, Future<void> Function() write) async {
    try {
      await write();
    } on Object catch (error, stack) {
      // The setting still changes for this launch; it just isn't kept.
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'rotor settings',
          context: ErrorDescription('while saving $key'),
        ),
      );
    }
  }
}

/// Provides [RotorSettings] to the widgets below it, and rebuilds those that
/// read them with [RotorSettings.maybeOf] when a setting changes.
class RotorSettingsScope extends InheritedNotifier<RotorSettings> {
  const RotorSettingsScope({
    required RotorSettings settings,
    required super.child,
    super.key,
  }) : super(notifier: settings);
}
